package com.weaver.android

import androidx.activity.compose.BackHandler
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
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.weaver.model.ConnectionLabel
import com.weaver.traffic.Filter
import com.weaver.traffic.GroupBy
import com.weaver.traffic.TrafficQuery
import com.weaver.traffic.TrafficRow

@Composable
internal fun InspectorScreen(
    state: TrafficState,
    update: (TrafficQuery) -> Unit,
    select: (TrafficRow?) -> Unit,
    toggleSamples: () -> Unit,
    retry: () -> Unit,
    onSetup: () -> Unit,
) {
    val scroll = rememberLazyListState()
    val query = state.query
    LaunchedEffect(query) { scroll.scrollToItem(0) }
    BackHandler(enabled = state.selected != null) { select(null) }
    Surface {
        Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.TopCenter) {
            val content = Modifier.widthIn(max = 720.dp).fillMaxSize()
            if (state.selected != null) {
                ConnectionDetail(state.selected, content) { select(null) }
                return@Box
            }
            LazyColumn(state = scroll, modifier = content, contentPadding = PaddingValues(vertical = 12.dp)) {
                item {
                    Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(stringResource(R.string.traffic), style = MaterialTheme.typography.headlineLarge)
                            if (state.hasRecords) SampleNotice()
                            else Text(stringResource(R.string.idle), style = MaterialTheme.typography.labelLarge)
                        }
                        TextButton(onClick = onSetup) { Text(stringResource(R.string.setup)) }
                    }
                }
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
                                    Text(stringResource(R.string.no_records), style = MaterialTheme.typography.titleMedium)
                                    Text(stringResource(R.string.sample_info))
                                    Button(onClick = toggleSamples) { Text(stringResource(R.string.load_samples)) }
                                }
                            }
                        }
                    }
                    return@LazyColumn
                }
                item {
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
                            Text(group.title, Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp),
                                style = MaterialTheme.typography.titleSmall)
                        }
                    }
                    items(group.rows, key = { it.id }) { row ->
                        ListItem(
                            content = { Text(if (query.groupBy == GroupBy.APP) row.domain else row.app) },
                            supportingContent = { Text(row.protocol) },
                            trailingContent = { Text(row.label.title()) },
                            modifier = Modifier.clickable { select(row) },
                        )
                        HorizontalDivider()
                    }
                }
                item {
                    TextButton(onClick = toggleSamples, modifier = Modifier.padding(horizontal = 12.dp)) {
                        Text(stringResource(R.string.clear_samples))
                    }
                }
            }
        }
    }
}

@Composable
private fun SampleNotice() {
    Text(stringResource(R.string.sample), style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.primary)
}

@Composable
private fun ConnectionDetail(row: TrafficRow, modifier: Modifier, back: () -> Unit) {
    Column(modifier.verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        TextButton(onClick = back) { Text(stringResource(R.string.back)) }
        SampleNotice()
        SelectionContainer {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(row.domain, style = MaterialTheme.typography.headlineMedium)
                Text(row.label.title(), color = MaterialTheme.colorScheme.primary)
                HorizontalDivider()
                Field(R.string.application, row.app)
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
    Filter.TCP, Filter.UDP -> name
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
}
