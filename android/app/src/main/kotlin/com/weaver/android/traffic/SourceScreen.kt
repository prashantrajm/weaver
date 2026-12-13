package com.weaver.android.traffic

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.weaver.android.R
import com.weaver.android.ui.components.EmptyState
import com.weaver.android.ui.components.MethodBadge
import com.weaver.android.ui.components.Notice
import com.weaver.android.ui.components.SourceAvatar
import com.weaver.android.ui.components.StatusBadge
import com.weaver.android.ui.components.Tag
import com.weaver.android.ui.components.appLabel
import com.weaver.android.ui.formatBytes
import com.weaver.android.ui.formatTime
import com.weaver.android.ui.plural
import com.weaver.android.ui.theme.LocalSignals
import com.weaver.data.HistoryScope
import com.weaver.traffic.Filter
import com.weaver.traffic.RequestItem
import com.weaver.traffic.SourceKind
import com.weaver.traffic.SourceSummary
import com.weaver.traffic.encrypted

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SourceScreen(
    state: SourceState,
    kind: SourceKind,
    fallbackTitle: String,
    filter: Filter,
    search: String,
    clearScope: HistoryScope?,
    captureActive: Boolean,
    onFilter: (Filter) -> Unit,
    onSearch: (String) -> Unit,
    onPin: () -> Unit,
    onClear: () -> Unit,
    onRequest: (Long) -> Unit,
    onConnection: (Long) -> Unit,
    onBack: () -> Unit,
) {
    val summary = state.summary
    val title = appLabel(summary?.packageName, summary?.title ?: fallbackTitle)
    var clearing by rememberSaveable { mutableStateOf(false) }
    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
                },
                title = {
                    Column {
                        Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        summary?.headerLine(title)?.let {
                            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                },
                actions = {
                    if (summary != null) IconButton(onPin) {
                        Icon(
                            painterResource(if (summary.pinned) R.drawable.ic_pin else R.drawable.ic_pin_outline),
                            if (summary.pinned) "Unpin" else "Pin to top",
                        )
                    }
                    var menu by rememberSaveable { mutableStateOf(false) }
                    if (clearScope != null) Box {
                        IconButton({ menu = true }) { Icon(Icons.Default.MoreVert, "More options") }
                        DropdownMenu(menu, { menu = false }) {
                            DropdownMenuItem(
                                text = { Text(if (kind == SourceKind.APP) "Clear this app’s history" else "Clear this domain’s history") },
                                enabled = !captureActive && summary != null,
                                onClick = { menu = false; clearing = true },
                            )
                        }
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = padding.calculateTopPadding(), bottom = 24.dp)) {
            when {
                state.loading -> item {
                    Box(Modifier.fillMaxWidth().padding(48.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                }
                state.storageError -> item { EmptyState(stringResource(R.string.storage_error)) }
                summary == null -> item {
                    EmptyState("No saved traffic", "History for $title was cleared or has aged out.", action = "Back", onAction = onBack)
                }
                else -> {
                    item(key = "header") { SourceHeader(summary, title) }
                    item(key = "controls") {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            SearchField(search, "Search URLs, headers or hosts", onSearch, Modifier.padding(horizontal = 16.dp))
                            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                items(requestFilters) { option ->
                                    FilterChip(filter == option, { onFilter(option) }, { Text(option.title()) })
                                }
                            }
                        }
                    }
                    if (state.items.isEmpty()) item(key = "none") {
                        EmptyState("No matching requests", action = stringResource(R.string.clear_filters), onAction = {
                            onFilter(Filter.ALL)
                            onSearch("")
                        })
                    }
                    items(state.items, key = { it.key }) { item ->
                        when (item) {
                            is RequestItem.Http -> HttpRow(item, kind) { onRequest(item.exchangeId) }
                            is RequestItem.Stream -> StreamRow(item) { onConnection(item.connection.id) }
                        }
                        HorizontalDivider(Modifier.padding(start = 16.dp))
                    }
                }
            }
        }
    }
    if (clearing) {
        AlertDialog(
            onDismissRequest = { clearing = false },
            title = { Text("Clear history for $title?") },
            text = { Text("This deletes matching connections, requests and bodies on this device.") },
            confirmButton = { TextButton({ clearing = false; onClear() }) { Text(stringResource(R.string.clear)) } },
            dismissButton = { TextButton({ clearing = false }) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
}

private fun SourceSummary.headerLine(title: String) = when (key.kind) {
    SourceKind.APP -> listOfNotNull(packageName?.takeIf { it != title }, key.uid?.let { "UID $it" }).joinToString(" · ")
    SourceKind.DOMAIN -> if (packages.size == 1) "via ${packages.single()}" else plural(related, "app")
}.ifEmpty { null }

@Composable
private fun SourceHeader(summary: SourceSummary, title: String) {
    val signals = LocalSignals.current
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            SourceAvatar(title, summary.packageName, 48.dp)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (summary.requests > 0) Tag(plural(summary.requests, "request"), MaterialTheme.colorScheme.primaryContainer, MaterialTheme.colorScheme.onPrimaryContainer)
                Tag(plural(summary.connections, "connection"), signals.neutral, signals.onNeutral)
                if (summary.errors > 0) Tag(plural(summary.errors, "error"), signals.warning, signals.onWarning)
                if (summary.failed > 0) Tag("${summary.failed} failed", signals.danger, signals.onDanger)
            }
        }
        if (summary.requests == 0 && summary.encrypted > 0) Notice(
            if (summary.key.kind == SourceKind.APP) {
                "Weaver forwarded this app’s connections without reading them. Most apps trust only system certificates. See Rules for why and to change inspection."
            } else {
                "Weaver forwarded connections to this host without reading them. Open one to see why."
            },
        )
    }
}

@Composable
private fun HttpRow(item: RequestItem.Http, kind: SourceKind, onClick: () -> Unit) {
    val origin = if (kind == SourceKind.APP) item.host else appLabel(item.app.takeIf { '.' in it }, item.app)
    ListItem(
        modifier = Modifier.clickable(onClick = onClick),
        leadingContent = { MethodBadge(item.method) },
        headlineContent = {
            Text(item.path, maxLines = 2, overflow = TextOverflow.Ellipsis, fontFamily = FontFamily.Monospace,
                style = MaterialTheme.typography.bodyMedium)
        },
        supportingContent = {
            Text(
                listOfNotNull(origin, formatTime(item.startedAtMillis), item.responseBytes.takeIf { it > 0 }?.let(::formatBytes), item.contentType)
                    .joinToString(" · "),
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        },
        trailingContent = { StatusBadge(item.status) },
    )
}

@Composable
private fun StreamRow(item: RequestItem.Stream, onClick: () -> Unit) {
    val row = item.connection
    val signals = LocalSignals.current
    ListItem(
        modifier = Modifier.clickable(onClick = onClick),
        leadingContent = {
            Box(Modifier.width(52.dp), contentAlignment = Alignment.Center) {
                when {
                    row.failure != null -> Icon(Icons.Default.Warning, null, Modifier.size(20.dp), tint = signals.onDanger)
                    row.label.encrypted -> Icon(painterResource(R.drawable.ic_encrypted), null, Modifier.size(20.dp),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    else -> Icon(Icons.Default.Info, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        },
        headlineContent = { Text(row.domain, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            Text(
                "${row.label.title()} · ${row.protocol} · ↑${formatBytes(row.sent)} ↓${formatBytes(row.received)} · ${formatTime(row.startedAtMillis)}",
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        },
    )
}
