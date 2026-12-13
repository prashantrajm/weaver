package com.weaver.android.traffic

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.weaver.android.R
import com.weaver.android.description
import com.weaver.android.ui.components.EmptyState
import com.weaver.android.ui.components.InfoRow
import com.weaver.android.ui.components.MethodBadge
import com.weaver.android.ui.components.Notice
import com.weaver.android.ui.components.NoticeTone
import com.weaver.android.ui.components.SectionHeader
import com.weaver.android.ui.components.StatusBadge
import com.weaver.android.ui.components.appLabel
import com.weaver.android.ui.formatBytes
import com.weaver.android.ui.formatTime
import com.weaver.android.ui.plural

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ConnectionScreen(state: ConnectionState, onRequest: (Long) -> Unit, onBack: () -> Unit) {
    val row = state.connection
    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = { IconButton(onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") } },
                title = { Text(row?.domain ?: "Connection", maxLines = 1, overflow = TextOverflow.Ellipsis) },
            )
        },
    ) { padding ->
        if (row == null) {
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                if (state.loading) CircularProgressIndicator()
                else EmptyState("Connection unavailable", "It was cleared or has aged out.", action = "Back", onAction = onBack)
            }
            return@Scaffold
        }
        Column(
            Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(row.label.title(), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
            row.label.description()?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
            row.failure?.let { Notice(stringResource(it.explanation()), NoticeTone.WARNING) }
            if (row.dnsHint) Text(stringResource(R.string.dns_hint), style = MaterialTheme.typography.bodySmall)
            val app = appLabel(row.app.takeIf { '.' in it }, row.app)
            SelectionContainer {
                Column {
                    InfoRow(stringResource(R.string.application), app)
                    if (app != row.app) InfoRow("Package", row.app)
                    row.uid?.let { InfoRow(stringResource(R.string.uid), it.toString()) }
                    InfoRow(stringResource(R.string.protocol), row.protocol)
                    InfoRow(stringResource(R.string.remote), row.remote, mono = true)
                    InfoRow(stringResource(R.string.local), row.local, mono = true)
                    if (row.startedAtMillis > 0) InfoRow("Started", formatTime(row.startedAtMillis))
                    InfoRow(stringResource(R.string.sent), formatBytes(row.sent))
                    InfoRow(stringResource(R.string.received), formatBytes(row.received))
                    InfoRow(
                        stringResource(R.string.duration),
                        row.durationMillis?.let { stringResource(R.string.elapsed_ms, it) } ?: stringResource(R.string.unavailable),
                    )
                }
            }
            if (state.exchanges.isNotEmpty()) {
                SectionHeader(plural(state.exchanges.size, "request"))
                Column {
                    state.exchanges.forEach { exchange ->
                        ListItem(
                            modifier = Modifier.clickable { onRequest(exchange.id) },
                            leadingContent = { MethodBadge(exchange.method) },
                            headlineContent = {
                                Text(exchange.path, maxLines = 2, overflow = TextOverflow.Ellipsis, fontFamily = FontFamily.Monospace,
                                    style = MaterialTheme.typography.bodyMedium)
                            },
                            trailingContent = { StatusBadge(exchange.status) },
                        )
                        HorizontalDivider()
                    }
                }
            }
        }
    }
}
