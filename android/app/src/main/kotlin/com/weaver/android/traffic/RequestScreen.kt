package com.weaver.android.traffic

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.PrimaryScrollableTabRow
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.weaver.android.ExportActions
import com.weaver.android.R
import com.weaver.android.description
import com.weaver.android.ui.components.EmptyState
import com.weaver.android.ui.components.InfoRow
import com.weaver.android.ui.components.MethodBadge
import com.weaver.android.ui.components.SectionHeader
import com.weaver.android.ui.components.StatusBadge
import com.weaver.android.ui.components.appLabel
import com.weaver.android.ui.formatBytes
import com.weaver.android.ui.formatTime
import com.weaver.data.SocketMessage
import com.weaver.traffic.ExchangeRow
import com.weaver.traffic.TrafficRow
import kotlinx.coroutines.launch

private enum class RequestTab(val title: String) { OVERVIEW("Overview"), REQUEST("Request"), RESPONSE("Response"), MESSAGES("Messages") }

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
internal fun RequestScreen(
    state: RequestState,
    loadBody: suspend (Boolean) -> ByteArray?,
    loadMessages: suspend () -> List<SocketMessage>,
    onConnection: (Long) -> Unit,
    onBack: () -> Unit,
) {
    val exchange = state.exchange
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val actions = remember(context) { ExportActions(context) }
    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = { IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") } },
                title = {
                    Text(exchange?.let { "${it.method} ${it.path}" } ?: "Request", maxLines = 1, overflow = TextOverflow.Ellipsis)
                },
                actions = {
                    if (exchange != null) {
                        IconButton({ scope.launch { actions.copyRequest(exchange.id, false) } }) {
                            Icon(painterResource(R.drawable.ic_copy), "Copy as cURL")
                        }
                        IconButton({ scope.launch { actions.copyRequest(exchange.id, true) } }) {
                            Icon(Icons.Default.Share, "Share request")
                        }
                    }
                },
            )
        },
    ) { padding ->
        if (exchange == null) {
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                if (state.loading) CircularProgressIndicator()
                else EmptyState("Request unavailable", "It was cleared or has aged out.", action = "Back", onAction = onBack)
            }
            return@Scaffold
        }
        val tabs = remember(exchange.status) {
            RequestTab.entries.filter { it != RequestTab.MESSAGES || exchange.status == 101 }
        }
        var selected by rememberSaveable(exchange.id) { mutableStateOf(RequestTab.OVERVIEW) }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = padding.calculateTopPadding(), bottom = 32.dp)) {
            item(key = "summary") { Summary(exchange, state.contentType) }
            stickyHeader(key = "tabs") {
                Surface {
                    PrimaryScrollableTabRow(selectedTabIndex = tabs.indexOf(selected).coerceAtLeast(0), edgePadding = 16.dp) {
                        tabs.forEach { tab ->
                            Tab(selected == tab, { selected = tab }, text = { Text(tab.title) })
                        }
                    }
                }
            }
            item(key = selected.name) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    when (selected) {
                        RequestTab.OVERVIEW -> Overview(exchange, state.connection, state.contentType, onConnection)
                        RequestTab.REQUEST -> {
                            SectionHeader(stringResource(R.string.request_headers))
                            HeaderTable(exchange.requestHeaders)
                            SectionHeader(stringResource(R.string.request_body))
                            BodyView(exchange.id, false, exchange.requestHeaders, exchange.requestBytes) { loadBody(false) }
                        }
                        RequestTab.RESPONSE -> {
                            SectionHeader(stringResource(R.string.response_headers))
                            HeaderTable(exchange.responseHeaders, stringResource(R.string.awaiting_response))
                            SectionHeader(stringResource(R.string.response_body))
                            when {
                                exchange.status == 101 -> Text("The connection switched protocols. See Messages.")
                                exchange.complete -> BodyView(exchange.id, true, exchange.responseHeaders, exchange.responseBytes) { loadBody(true) }
                                else -> Text(stringResource(R.string.awaiting_response), style = MaterialTheme.typography.bodySmall)
                            }
                        }
                        RequestTab.MESSAGES -> MessageList(exchange.id, loadMessages)
                    }
                }
            }
            item(key = "privacy") {
                Text(
                    "URLs and bodies may contain private data. Copy and share omit cookie and authorization headers.",
                    Modifier.padding(horizontal = 16.dp),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

@Composable
private fun Summary(exchange: ExchangeRow, contentType: String?) {
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            MethodBadge(exchange.method)
            StatusBadge(exchange.status)
            Text(exchange.protocol, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        SelectionContainer {
            Text(exchange.url, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
        }
        Text(
            listOfNotNull(
                exchange.startedAtMillis.takeIf { it > 0 }?.let(::formatTime),
                "↑ ${formatBytes(exchange.requestBytes)}",
                "↓ ${formatBytes(exchange.responseBytes)}",
                contentType,
            ).joinToString(" · "),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun Overview(exchange: ExchangeRow, connection: TrafficRow?, contentType: String?, onConnection: (Long) -> Unit) {
    SelectionContainer {
        Column {
            InfoRow("Method", exchange.method)
            InfoRow("Status", exchange.status?.toString() ?: stringResource(R.string.awaiting_response))
            InfoRow(stringResource(R.string.protocol), exchange.protocol)
            if (exchange.startedAtMillis > 0) InfoRow("Started", formatTime(exchange.startedAtMillis))
            InfoRow("Request size", formatBytes(exchange.requestBytes))
            InfoRow("Response size", formatBytes(exchange.responseBytes))
            contentType?.let { InfoRow("Content type", it) }
        }
    }
    if (connection != null) {
        SectionHeader("Connection")
        SelectionContainer {
            Column {
                InfoRow(stringResource(R.string.application), appLabel(connection.app.takeIf { '.' in it }, connection.app))
                InfoRow("Host", connection.domain)
                InfoRow(stringResource(R.string.remote), connection.remote, mono = true)
                InfoRow("Inspection", connection.label.title())
                connection.label.description()?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        TextButton({ onConnection(connection.id) }) { Text("View connection") }
    }
}
