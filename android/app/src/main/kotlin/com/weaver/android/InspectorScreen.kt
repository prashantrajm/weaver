package com.weaver.android

import androidx.activity.compose.BackHandler
import androidx.compose.material3.adaptive.layout.ListDetailPaneScaffold
import androidx.compose.material3.adaptive.layout.ListDetailPaneScaffoldRole
import androidx.compose.material3.adaptive.navigation.rememberListDetailPaneScaffoldNavigator
import kotlinx.coroutines.launch
import androidx.core.graphics.drawable.toBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.weaver.data.SocketMessage
import com.weaver.model.ConnectionLabel
import com.weaver.traffic.BodyPreview
import com.weaver.traffic.ExchangeRow
import com.weaver.traffic.FailureDetail
import com.weaver.traffic.Filter
import com.weaver.traffic.GroupBy
import com.weaver.traffic.TrafficQuery
import com.weaver.traffic.TrafficRow

@OptIn(androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi::class)
@Composable
internal fun InspectorScreen(
    state: TrafficState,
    update: (TrafficQuery) -> Unit,
    select: (TrafficRow?) -> Unit,
    clear: () -> Unit,
    retry: () -> Unit,
    phase: Phase,
    dropped: Long,
    start: () -> Unit,
    stop: () -> Unit,
    review: Boolean,
    reviewed: () -> Unit,
    decrypt: Boolean = false,
    loadBody: suspend (Long, Boolean) -> ByteArray? = { _, _ -> null },
    loadMessages: suspend (Long) -> List<SocketMessage> = { emptyList() },
    inspecting: Boolean = false,
    managed: Boolean = false,
    onWizard: () -> Unit = {},
    onApps: () -> Unit = {},
    onSettings: () -> Unit = {},
    onSetup: () -> Unit,
) {
    val navigator = rememberListDetailPaneScaffoldNavigator<Long>()
    LaunchedEffect(state.selected?.id) {
        val id = state.selected?.id
        if (id != null && navigator.currentDestination?.pane != ListDetailPaneScaffoldRole.Detail) {
            navigator.navigateTo(ListDetailPaneScaffoldRole.Detail, id)
        } else if (id == null && navigator.currentDestination?.pane == ListDetailPaneScaffoldRole.Detail) {
            navigator.navigateBack()
        }
    }
    val scroll = rememberLazyListState()
    val query = state.query
    LaunchedEffect(query) { scroll.scrollToItem(0) }
    BackHandler(enabled = state.selected != null) { select(null) }
    var disclosure by rememberSaveable { mutableStateOf(false) }
    var clearing by rememberSaveable { mutableStateOf(false) }
    val active = phase == Phase.RUNNING || phase == Phase.STARTING || phase == Phase.STOPPING
    LaunchedEffect(review) {
        if (review) {
            if (!active) {
                clearing = false
                disclosure = true
            }
            reviewed()
        }
    }
    if (disclosure || clearing) {
        val dismiss = { disclosure = false; clearing = false }
        AlertDialog(
            onDismissRequest = dismiss,
            title = { Text(stringResource(if (clearing) R.string.clear_title else R.string.consent_title)) },
            text = {
                Text(stringResource(when {
                    clearing -> R.string.clear_body
                    decrypt -> R.string.consent_body_decrypt
                    else -> R.string.consent_body
                }),
                    Modifier.verticalScroll(rememberScrollState()))
            },
            confirmButton = {
                TextButton(onClick = {
                    if (clearing) clear() else start()
                    dismiss()
                }) { Text(stringResource(if (clearing) R.string.clear else R.string.agree)) }
            },
            dismissButton = { TextButton(onClick = dismiss) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
    Surface {
        Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            val content = Modifier.fillMaxSize()
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.traffic), style = MaterialTheme.typography.headlineMedium)
                    Text(stringResource(phase.title()), style = MaterialTheme.typography.labelLarge,
                        color = if (phase == Phase.ERROR || phase == Phase.STALLED) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
                }
                var more by remember { mutableStateOf(false) }
                Box {
                    TextButton(onClick = { more = true }) { Text("More") }
                    DropdownMenu(expanded = more, onDismissRequest = { more = false }) {
                        DropdownMenuItem(text = { Text("Apps") }, onClick = { more = false; onApps() })
                        DropdownMenuItem(text = { Text("Settings") }, onClick = { more = false; onSettings() })
                    }
                }
                if (!active) TextButton(onClick = onSetup) { Text(stringResource(R.string.setup)) }
                Button(
                    enabled = phase != Phase.STOPPING,
                    onClick = { if (active) stop() else disclosure = true },
                ) { Text(if (active && managed) "VPN settings" else stringResource(if (active) R.string.stop else R.string.start)) }
            }
            if (phase == Phase.RUNNING && decrypt && !inspecting) {
                Text("Metadata only. Stop capture and check the certificate in Setup.",
                    Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.error)
            }
            if (phase == Phase.RUNNING) state.firstFlow?.let {
                Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
            }
            if (dropped > 0) Text(stringResource(R.string.dropped, dropped), color = MaterialTheme.colorScheme.error)
            HorizontalDivider()
            ListDetailPaneScaffold(
                directive = navigator.scaffoldDirective,
                value = navigator.scaffoldValue,
                detailPane = {
                    if (state.selected == null) Box(content, contentAlignment = Alignment.Center) {
                        Text("Select a connection")
                    } else androidx.compose.runtime.key(state.selected.id) {
                        ConnectionDetail(state.selected, state.exchanges, loadBody, loadMessages, content) { select(null) }
                    }
                },
                listPane = {
                    LazyColumn(state = scroll, modifier = content, contentPadding = PaddingValues(vertical = 12.dp)) {
                        if (state.loading || state.storageError || !state.hasRecords) {
                            item {
                                Column(
                                    Modifier.fillMaxWidth().padding(32.dp),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    when {
                                        state.loading -> CircularProgressIndicator()
                                        state.storageError -> {
                                            Text(stringResource(R.string.storage_error))
                                            Button(onClick = retry) { Text(stringResource(R.string.retry)) }
                                        }
                                        else -> {
                                            Text(stringResource(if (active) R.string.waiting else R.string.no_records), style = MaterialTheme.typography.titleMedium)
                                            Text(stringResource(if (active) R.string.waiting_info else R.string.capture_info))
                                            if (!active) Button(onWizard) { Text("Set up your first capture") }
                                        }
                                    }
                                }
                            }
                            return@LazyColumn
                        }
                        item {
                            if (active) Text(
                                stringResource(R.string.live_window, LIVE_LIMIT),
                                modifier = Modifier.padding(horizontal = 20.dp),
                                style = MaterialTheme.typography.bodySmall,
                            )
                            OutlinedTextField(
                                value = query.search,
                                onValueChange = { update(query.copy(search = it)) },
                                label = { Text(stringResource(R.string.search)) },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                            )
                            Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp),
                                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                GroupBy.entries.forEach { group ->
                                    FilterChip(query.groupBy == group, { update(query.copy(groupBy = group)) }, {
                                        Text(stringResource(if (group == GroupBy.APP) R.string.by_app else R.string.by_domain))
                                    })
                                }
                                VerticalDivider(Modifier.height(32.dp).align(Alignment.CenterVertically))
                                Filter.entries.forEach { filter ->
                                    FilterChip(query.filter == filter, { update(query.copy(filter = filter)) }, {
                                        Text(filter.title())
                                    })
                                }
                            }
                        }
                        if (state.groups.isEmpty()) {
                            item {
                                Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                    Text(stringResource(R.string.no_results))
                                    TextButton(onClick = { update(TrafficQuery(groupBy = query.groupBy)) }) {
                                        Text(stringResource(R.string.clear_filters))
                                    }
                                }
                            }
                        }
                        state.groups.forEach { group ->
                            item {
                                Surface(color = MaterialTheme.colorScheme.surfaceContainer) {
                                    Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp),
                                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                        if (query.groupBy == GroupBy.APP) AppIcon(group.title)
                                        Text(group.title, style = MaterialTheme.typography.titleSmall)
                                    }
                                }
                            }
                            items(group.rows, key = { it.id }) { row ->
                                ListItem(
                                    content = { Text(if (query.groupBy == GroupBy.APP) row.domain else row.app) },
                                    supportingContent = {
                                        Text(row.summary ?: row.protocol, maxLines = 2)
                                        if (row.dnsHint) Text(stringResource(R.string.dns_match, row.remote))
                                    },
                                    trailingContent = { Text(row.label.title(), Modifier.widthIn(max = 128.dp), maxLines = 3, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
                                    modifier = Modifier.clickable { select(row) },
                                )
                                HorizontalDivider()
                            }
                        }
                        if (!active) item {
                            TextButton(onClick = { clearing = true }, modifier = Modifier.padding(horizontal = 12.dp)) {
                                Text(stringResource(R.string.clear_history))
                            }
                        }
                    }
                },
            )
        }
    }
}

@Composable
internal fun AppIcon(packageName: String) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val icon by produceState<android.graphics.Bitmap?>(null, packageName) {
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching { context.packageManager.getApplicationIcon(packageName).toBitmap(80, 80) }.getOrNull()
        }
    }
    icon?.let { androidx.compose.foundation.Image(it.asImageBitmap(), null, Modifier.size(28.dp)) }
}

internal fun Phase.title() = when (this) {
    Phase.IDLE -> R.string.idle
    Phase.RUNNING -> R.string.capturing
    Phase.STARTING -> R.string.starting
    Phase.STOPPING -> R.string.stopping
    Phase.REVOKED -> R.string.revoked
    Phase.DENIED -> R.string.denied
    Phase.STALLED -> R.string.vpn_stalled
    Phase.ERROR -> R.string.vpn_error
}

@Composable
private fun ConnectionDetail(
    row: TrafficRow,
    exchanges: List<ExchangeRow>,
    loadBody: suspend (Long, Boolean) -> ByteArray?,
    loadMessages: suspend (Long) -> List<SocketMessage>,
    modifier: Modifier,
    back: () -> Unit,
) {
    Column(modifier.verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        TextButton(onClick = back) { Text(stringResource(R.string.back)) }
        SelectionContainer {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(row.domain, style = MaterialTheme.typography.headlineMedium)
                Text(row.label.title(), color = MaterialTheme.colorScheme.primary)
                row.label.description()?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
                row.failure?.let { failure ->
                    Text(stringResource(failure.explanation()), style = MaterialTheme.typography.bodyMedium)
                }
                HorizontalDivider()
                if (row.dnsHint) Text(stringResource(R.string.dns_hint), style = MaterialTheme.typography.bodySmall)
                Field(R.string.application, row.app)
                row.uid?.let { Field(R.string.uid, it.toString()) }
                Field(R.string.protocol, row.protocol)
                Field(R.string.remote, row.remote)
                Field(R.string.local, row.local)
                HorizontalDivider()
                Field(R.string.sent, stringResource(R.string.bytes, row.sent))
                Field(R.string.received, stringResource(R.string.bytes, row.received))
                Field(R.string.duration, row.durationMillis?.let { stringResource(R.string.elapsed_ms, it) }
                    ?: stringResource(R.string.unavailable))
            }
        }
        if (exchanges.isNotEmpty()) {
            HorizontalDivider()
            Text(stringResource(R.string.requests, exchanges.size), style = MaterialTheme.typography.titleMedium)
            exchanges.forEach { ExchangeItem(it, loadBody, loadMessages) }
        }
    }
}

@Composable
private fun ExchangeItem(
    exchange: ExchangeRow,
    loadBody: suspend (Long, Boolean) -> ByteArray?,
    loadMessages: suspend (Long) -> List<SocketMessage>,
) {
    var open by rememberSaveable(exchange.id) { mutableStateOf(false) }
    OutlinedCard(Modifier.fillMaxWidth().clickable { open = !open }) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                "${exchange.method} ${exchange.status ?: stringResource(R.string.awaiting_response)} · ${exchange.path}",
                style = MaterialTheme.typography.bodyMedium, maxLines = if (open) Int.MAX_VALUE else 2,
            )
            if (open) ExchangeActions(exchange.id)
            if (open) SelectionContainer {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(exchange.url, style = MaterialTheme.typography.bodySmall)
                    Text(exchange.protocol, style = MaterialTheme.typography.labelMedium)
                    Text(stringResource(R.string.request_headers), style = MaterialTheme.typography.labelLarge)
                    HeaderFields(exchange.requestHeaders)
                    Body(exchange, false, exchange.requestHeaders, exchange.requestBytes, loadBody)
                    Text(stringResource(R.string.response_headers), style = MaterialTheme.typography.labelLarge)
                    HeaderFields(exchange.responseHeaders ?: stringResource(R.string.awaiting_response))
                    if (exchange.status == 101) Messages(exchange.id, loadMessages)
                    else if (exchange.complete) Body(exchange, true, exchange.responseHeaders, exchange.responseBytes, loadBody)
                }
            }
        }
    }
}

@Composable
private fun Messages(exchange: Long, loadMessages: suspend (Long) -> List<SocketMessage>) {
    var refresh by remember { androidx.compose.runtime.mutableIntStateOf(0) }
    val messages by produceState<List<SocketMessage>?>(null, exchange, refresh) { value = loadMessages(exchange) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(
            stringResource(R.string.messages, messages?.size ?: 0),
            style = MaterialTheme.typography.labelLarge, modifier = Modifier.weight(1f),
        )
        TextButton(onClick = { refresh++ }) { Text(stringResource(R.string.refresh)) }
    }
    messages?.forEach { message ->
        val arrow = if (message.fromApp) "→" else "←"
        val text = when (message.opcode) {
            1 -> message.payload.decodeToString() + if (message.payload.size < message.size) " …" else ""
            8 -> stringResource(R.string.socket_closed)
            else -> stringResource(R.string.binary_body, message.size)
        }
        Text("$arrow $text", style = MaterialTheme.typography.bodySmall.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace))
    }
}

@Composable
private fun Body(exchange: ExchangeRow, response: Boolean, headers: String?, total: Long, loadBody: suspend (Long, Boolean) -> ByteArray?) {
    val preview by produceState<BodyDetail?>(null, exchange.id, response, total, headers) {
        val bytes = loadBody(exchange.id, response)
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            describeBody(bytes, headers, total)
        }
    }
    var mode by rememberSaveable(exchange.id, response) { mutableStateOf(BodyMode.RAW) }
    Text(stringResource(if (response) R.string.response_body else R.string.request_body), style = MaterialTheme.typography.labelLarge)
    preview?.let { detail ->
        if (detail.modes.size > 1) Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            detail.modes.forEach { option ->
                FilterChip(option == mode, { mode = option }, { Text(option.title) })
            }
        }
        when (mode) {
            BodyMode.IMAGE -> detail.bitmap?.let {
                androidx.compose.foundation.Image(it.asImageBitmap(), "Captured image", Modifier.fillMaxWidth().heightIn(max = 360.dp))
                return
            }
            BodyMode.HEX -> detail.hex?.let { Text(it, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace); return }
            BodyMode.PRETTY -> detail.formatted?.let { Text(it, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace); return }
            BodyMode.RAW -> Unit
        }
    }
    when (val body = preview?.raw) {
        null -> Text(stringResource(R.string.loading_body), style = MaterialTheme.typography.bodySmall)
        BodyPreview.Empty -> Text(stringResource(R.string.empty_body), style = MaterialTheme.typography.bodySmall)
        is BodyPreview.Binary -> Text(stringResource(R.string.binary_body, body.size), style = MaterialTheme.typography.bodySmall)
        is BodyPreview.Unsupported -> Text(stringResource(R.string.encoded_body, body.encoding), style = MaterialTheme.typography.bodySmall)
        is BodyPreview.Text -> {
            Text(body.text, style = MaterialTheme.typography.bodySmall.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace))
            if (body.partial) Text(stringResource(R.string.partial_body, total), style = MaterialTheme.typography.labelSmall)
        }
    }
}

@Composable
private fun Field(name: Int, value: String) {
    Column {
        Text(stringResource(name), style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun Filter.title() = when (this) {
    Filter.HTTP, Filter.HTTPS, Filter.JSON, Filter.WS, Filter.TCP, Filter.UDP -> name
    Filter.IMAGES -> "Images"
    Filter.CLIENT_ERROR -> "4xx"
    Filter.SERVER_ERROR -> "5xx"
    Filter.ALL -> stringResource(R.string.all)
    Filter.PASSTHROUGH -> stringResource(R.string.passthrough)
    Filter.FAILED -> stringResource(R.string.failed)
}

@Composable
private fun ConnectionLabel.title() = when (this) {
    ConnectionLabel.HTTP -> name
    ConnectionLabel.IN_PROGRESS -> stringResource(R.string.connection_in_progress)
    ConnectionLabel.PASSTHROUGH -> stringResource(R.string.passthrough)
    ConnectionLabel.DECRYPTED -> stringResource(R.string.decrypted)
    ConnectionLabel.CA_REJECTED -> stringResource(R.string.ca_rejected)
    ConnectionLabel.SUSPECTED_PINNING -> stringResource(R.string.suspected_pinning)
    ConnectionLabel.PROTOCOL_ERROR -> stringResource(R.string.protocol_error)
    ConnectionLabel.UPSTREAM_CERT_INVALID -> stringResource(R.string.invalid_cert)
    ConnectionLabel.FAILED -> stringResource(R.string.failed)
    ConnectionLabel.QUIC_BLOCKED -> stringResource(R.string.quic_blocked)
    ConnectionLabel.LEARNED_PASSTHROUGH -> stringResource(R.string.learned_passthrough)
    ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY -> stringResource(R.string.app_trusts_system_only)
}

private fun FailureDetail.explanation() = when (this) {
    FailureDetail.NO_TRANSFER -> R.string.failure_no_transfer
    FailureDetail.SENT_ONLY -> R.string.failure_sent_only
    FailureDetail.RECEIVED_DATA -> R.string.failure_received
    FailureDetail.CERTIFICATE_REJECTED -> R.string.failure_rejected
    FailureDetail.POSSIBLE_PINNING -> R.string.failure_possible_pinning
    FailureDetail.PROTOCOL_ERROR -> R.string.failure_protocol
    FailureDetail.INVALID_SERVER_CERTIFICATE -> R.string.failure_invalid_cert
}

@Composable
private fun HeaderFields(headers: String) {
    val lines = remember(headers) { headerLines(headers) }
    lines.forEach { line ->
        Text(line, style = MaterialTheme.typography.bodySmall, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace)
        HorizontalDivider()
    }
}

@Composable
private fun ExchangeActions(id: Long) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val actions = remember(context) { ExportActions(context) }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TextButton({ scope.launch { actions.copyRequest(id, false) } }) { Text("Copy as cURL") }
        TextButton({ scope.launch { actions.copyRequest(id, true) } }) { Text("Share request") }
    }
    Text("URLs and bodies may contain private data. Cookie and authorization headers are omitted.",
        style = MaterialTheme.typography.bodySmall)
}
