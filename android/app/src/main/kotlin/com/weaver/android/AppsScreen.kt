package com.weaver.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.weaver.data.BypassRule
import com.weaver.data.LearnedRule
import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.*

internal data class AppRow(
    val uid: Int, val title: String, val evidence: String, val rule: BypassRule?,
    val included: Boolean, val learned: List<String>,
)

internal fun appRows(records: List<Connection>, excluded: List<BypassRule>, learned: Set<LearnedRule>): List<AppRow> {
    val groups = records.filter { it.owner != null }.groupBy { it.owner!!.uid }
    return (groups.keys + learned.mapNotNull { it.uid }).map { uid ->
        val rows = groups[uid].orEmpty()
        val name = rows.mapNotNull { it.owner?.packageName }.distinct().singleOrNull()
        val rule = name?.let { BypassRule.parse(BypassRule.Kind.APP, it) }
        val decrypted = rows.count { it.label == ConnectionLabel.DECRYPTED }
        val system = rows.count { it.label == ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY }
        val evidence = when {
            decrypted > 0 && system > 0 -> "Mixed results · $decrypted decrypted · $system system-only"
            decrypted > 0 -> "$decrypted TLS connections decrypted"
            system > 0 -> "App trusts only system certificates"
            rows.any { it.label == ConnectionLabel.CA_REJECTED } -> "Certificate rejected"
            else -> "No decrypted connections observed"
        }
        AppRow(uid, name ?: "UID $uid", evidence, rule, rule != null && rule !in excluded,
            learned.filter { it.uid == uid }.map { it.host }.sorted())
    }.sortedBy { it.title.lowercase() }
}

internal class AppsViewModel(container: AppContainer) : ViewModel() {
    private val policy = container.passthrough
    val state = combine(container.store.observe(LIVE_SESSION), policy.rules, policy.learned, ::appRows)
        .flowOn(Dispatchers.Default).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    fun scope(row: AppRow, include: Boolean) {
        val rule = row.rule ?: return
        if (include) policy.remove(rule) else policy.add(rule)
    }

    fun forget(uid: Int) = policy.forgetApp(uid)
}

@Composable
internal fun AppsScreen(
    rows: List<AppRow>, change: (AppRow, Boolean) -> Unit, forget: (Int) -> Unit, back: () -> Unit,
) {
    Surface {
        LazyColumn(Modifier.fillMaxSize().safeDrawingPadding(), contentPadding = PaddingValues(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                TextButton(back) { Text("Back") }
                Text("Apps", style = MaterialTheme.typography.headlineMedium)
                Text("Include apps in HTTPS inspection for new connections. Global decryption must be on. Most apps trust only system certificates and stay encrypted.")
            }
            if (rows.isEmpty()) item { Text("Apps appear here after capture identifies them.") }
            items(rows, key = { it.uid }) { row ->
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (row.rule != null) AppIcon(row.title)
                        Column(Modifier.weight(1f)) {
                            Text(row.title, style = MaterialTheme.typography.titleMedium)
                            Text(row.evidence, style = MaterialTheme.typography.bodySmall)
                        }
                        Switch(row.included, { change(row, it) }, enabled = row.rule != null,
                            modifier = Modifier.semantics { contentDescription = "Include ${row.title}" })
                    }
                    if (row.rule == null) Text("No unique package identified. Scope unavailable.")
                    if (row.learned.isNotEmpty()) {
                        row.learned.forEach { Text(it, style = MaterialTheme.typography.bodySmall) }
                        TextButton({ forget(row.uid) }) { Text("Reset learned passthrough") }
                    }
                    HorizontalDivider()
                }
            }
        }
    }
}
