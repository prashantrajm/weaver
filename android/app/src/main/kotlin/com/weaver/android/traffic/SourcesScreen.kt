package com.weaver.android.traffic

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.weaver.android.LIVE_LIMIT
import com.weaver.android.Phase
import com.weaver.android.title
import com.weaver.android.R
import com.weaver.android.ui.components.EmptyState
import com.weaver.android.ui.components.Notice
import com.weaver.android.ui.components.NoticeTone
import com.weaver.android.ui.components.SourceAvatar
import com.weaver.android.ui.components.StatusDot
import com.weaver.android.ui.components.Tag
import com.weaver.android.ui.components.appLabel
import com.weaver.android.ui.formatAge
import com.weaver.android.ui.plural
import com.weaver.android.ui.theme.LocalSignals
import com.weaver.traffic.SourceKey
import com.weaver.traffic.SourceKind
import com.weaver.traffic.SourceSummary

/** Capture state the Traffic header shows, gathered by the shell from the service. */
internal data class CaptureUi(
    val phase: Phase = Phase.IDLE,
    /** HTTPS inspection is switched on for the next or current capture. */
    val decrypt: Boolean = false,
    /** The running capture is actually inspecting. */
    val inspecting: Boolean = false,
    /** Android always-on manages this capture; stop it from system settings. */
    val managed: Boolean = false,
    val dropped: Long = 0,
) {
    val active get() = phase == Phase.RUNNING || phase == Phase.STARTING || phase == Phase.STOPPING
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SourcesScreen(
    state: SourcesState,
    kind: SourceKind,
    search: String,
    capture: CaptureUi,
    onKind: (SourceKind) -> Unit,
    onSearch: (String) -> Unit,
    onOpen: (SourceKey) -> Unit,
    onPin: (SourceSummary) -> Unit,
    onStart: () -> Unit,
    onStop: () -> Unit,
    onGuide: () -> Unit,
    onClearAll: () -> Unit,
    onRetry: () -> Unit,
) {
    var clearing by rememberSaveable { mutableStateOf(false) }
    val list = rememberLazyListState()
    LaunchedEffect(kind, search) { list.scrollToItem(0) }
    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text(stringResource(R.string.traffic))
                        CaptureStatus(capture)
                    }
                },
                actions = {
                    CaptureButton(capture, onStart, onStop)
                    var menu by rememberSaveable { mutableStateOf(false) }
                    Box {
                        IconButton({ menu = true }) { Icon(Icons.Default.MoreVert, "More options") }
                        DropdownMenu(menu, { menu = false }) {
                            DropdownMenuItem(text = { Text("Setup guide") }, enabled = !capture.active, onClick = { menu = false; onGuide() })
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.clear_history)) },
                                enabled = !capture.active && state.hasRecords,
                                onClick = { menu = false; clearing = true },
                            )
                        }
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(top = padding.calculateTopPadding(), bottom = 24.dp)) {
            item(key = "banners") { CaptureBanners(state, capture) }
            if (state.loading || state.storageError || !state.hasRecords) {
                item(key = "empty") {
                    when {
                        state.loading -> Box(Modifier.fillMaxWidth().padding(48.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator()
                        }
                        state.storageError -> EmptyState(
                            stringResource(R.string.storage_error), action = stringResource(R.string.retry), onAction = onRetry,
                        )
                        capture.active -> EmptyState(stringResource(R.string.waiting), stringResource(R.string.waiting_info))
                        else -> EmptyState(
                            stringResource(R.string.no_records), stringResource(R.string.capture_info),
                            action = "Set up your first capture", onAction = onGuide,
                        )
                    }
                }
                return@LazyColumn
            }
            item(key = "controls") {
                Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SearchField(search, stringResource(R.string.search), onSearch)
                    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                        SourceKind.entries.forEachIndexed { index, option ->
                            SegmentedButton(
                                selected = kind == option,
                                onClick = { onKind(option) },
                                shape = SegmentedButtonDefaults.itemShape(index, SourceKind.entries.size),
                            ) { Text(if (option == SourceKind.APP) "Apps" else "Domains") }
                        }
                    }
                }
            }
            if (state.sources.isEmpty()) {
                item(key = "no-results") {
                    EmptyState(stringResource(R.string.no_results), action = stringResource(R.string.clear_filters), onAction = { onSearch("") })
                }
            }
            items(state.sources, key = { it.key.encode() }) { source ->
                SourceRow(source, { onOpen(source.key) }, { onPin(source) })
                HorizontalDivider(Modifier.padding(start = 72.dp))
            }
        }
    }
    if (clearing) {
        AlertDialog(
            onDismissRequest = { clearing = false },
            title = { Text(stringResource(R.string.clear_title)) },
            text = { Text(stringResource(R.string.clear_body)) },
            confirmButton = { TextButton({ clearing = false; onClearAll() }) { Text(stringResource(R.string.clear)) } },
            dismissButton = { TextButton({ clearing = false }) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
}

@Composable
private fun CaptureStatus(capture: CaptureUi) {
    val signals = LocalSignals.current
    val color = when (capture.phase) {
        Phase.RUNNING -> signals.onSuccess
        Phase.ERROR, Phase.STALLED, Phase.REVOKED, Phase.DENIED -> MaterialTheme.colorScheme.error
        Phase.STARTING, Phase.STOPPING -> signals.onWarning
        Phase.IDLE -> MaterialTheme.colorScheme.outline
    }
    val mode = if (capture.phase == Phase.RUNNING) {
        if (capture.inspecting) " · HTTPS" else " · metadata"
    } else ""
    StatusDot(color, stringResource(capture.phase.title()) + mode)
}

@Composable
private fun CaptureButton(capture: CaptureUi, onStart: () -> Unit, onStop: () -> Unit) {
    val label = when {
        capture.active && capture.managed -> "VPN settings"
        capture.active -> stringResource(R.string.stop)
        else -> stringResource(R.string.start)
    }
    val enabled = capture.phase != Phase.STOPPING
    if (capture.active) {
        FilledTonalButton(onStop, enabled = enabled) { Text(label) }
    } else {
        Button(onStart, enabled = enabled) { Text(label) }
    }
}

@Composable
private fun CaptureBanners(state: SourcesState, capture: CaptureUi) {
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (capture.phase == Phase.RUNNING && capture.decrypt && !capture.inspecting) {
            Notice("Metadata only. Stop capture and check the certificate in HTTPS.", NoticeTone.ERROR)
        }
        if (capture.phase == Phase.RUNNING) state.firstFlow?.let {
            Notice(it.text, if (it == FirstFlow.WAITING) NoticeTone.INFO else NoticeTone.SUCCESS)
        }
        if (capture.dropped > 0) Notice(stringResource(R.string.dropped, capture.dropped), NoticeTone.ERROR)
        if (capture.active && state.hasRecords) {
            Text(
                stringResource(R.string.live_window, LIVE_LIMIT),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
internal fun SearchField(value: String, placeholder: String, onChange: (String) -> Unit, modifier: Modifier = Modifier) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        modifier = modifier.fillMaxWidth(),
        placeholder = { Text(placeholder, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
        trailingIcon = if (value.isEmpty()) null else {
            { IconButton({ onChange("") }) { Icon(Icons.Default.Clear, "Clear search") } }
        },
        singleLine = true,
        shape = RoundedCornerShape(28.dp),
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SourceRow(source: SourceSummary, onOpen: () -> Unit, onPin: () -> Unit) {
    val title = appLabel(source.packageName, source.title)
    val signals = LocalSignals.current
    ListItem(
        modifier = Modifier.combinedClickable(
            onClick = onOpen, onLongClick = onPin, onLongClickLabel = if (source.pinned) "Unpin" else "Pin",
        ),
        leadingContent = { SourceAvatar(title, source.packageName) },
        headlineContent = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = { Text(source.subtitle(title), maxLines = 1, overflow = TextOverflow.Ellipsis) },
        trailingContent = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (source.errors > 0) Tag("${source.errors}", signals.warning, signals.onWarning)
                if (source.failed > 0) Tag("${source.failed}", signals.danger, signals.onDanger)
                if (source.pinned) Icon(
                    painterResource(R.drawable.ic_pin), "Pinned",
                    Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary,
                )
            }
        },
    )
}

/** "24 requests · 6 hosts · 2m ago", or the connection count for traffic Weaver could not read. */
private fun SourceSummary.subtitle(title: String) = buildList {
    if (key.kind == SourceKind.APP && packageName != null && title != packageName) add(packageName!!)
    add(if (requests > 0) plural(requests, "request") else plural(connections, "connection"))
    if (requests == 0 && encrypted == connections) add("encrypted")
    if (related > 1) add(if (key.kind == SourceKind.APP) plural(related, "host") else plural(related, "app"))
    add(formatAge(lastSeenMillis))
}.joinToString(" · ")
