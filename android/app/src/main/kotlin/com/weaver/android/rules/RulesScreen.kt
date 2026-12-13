package com.weaver.android.rules

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.weaver.android.AppContainer
import com.weaver.android.LIVE_SESSION
import com.weaver.android.R
import com.weaver.android.ui.components.SectionCard
import com.weaver.android.ui.components.SectionHeader
import com.weaver.android.ui.components.SourceAvatar
import com.weaver.android.ui.components.Tag
import com.weaver.android.ui.components.appLabel
import com.weaver.android.ui.theme.LocalSignals
import com.weaver.data.BypassRule
import com.weaver.data.LearnedRule
import com.weaver.data.PassthroughPolicy
import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.stateIn

/** What Weaver has seen an app do with its CA, independent of the user's inspection choice. */
internal enum class AppTrustEvidence { DECRYPTED, MIXED, SYSTEM_ONLY, REJECTED, PINNING, NONE }

internal data class AppRow(
    val uid: Int, val title: String, val evidence: String, val rule: BypassRule?,
    val included: Boolean, val learned: List<String>,
    val trust: AppTrustEvidence = AppTrustEvidence.NONE,
)

internal fun appRows(records: List<Connection>, excluded: List<BypassRule>, learned: Set<LearnedRule>): List<AppRow> {
    val groups = records.filter { it.owner != null }.groupBy { it.owner!!.uid }
    return (groups.keys + learned.mapNotNull { it.uid }).map { uid ->
        val rows = groups[uid].orEmpty()
        val name = rows.mapNotNull { it.owner?.packageName }.distinct().singleOrNull()
        val rule = name?.let { BypassRule.parse(BypassRule.Kind.APP, it) }
        val decrypted = rows.count { it.label == ConnectionLabel.DECRYPTED }
        val system = rows.count { it.label == ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY }
        val (trust, evidence) = when {
            decrypted > 0 && system > 0 -> AppTrustEvidence.MIXED to "Mixed results · $decrypted decrypted · $system system-only"
            decrypted > 0 -> AppTrustEvidence.DECRYPTED to "$decrypted TLS connection${if (decrypted == 1) "" else "s"} decrypted"
            system > 0 -> AppTrustEvidence.SYSTEM_ONLY to "App trusts only system certificates"
            rows.any { it.label == ConnectionLabel.CA_REJECTED } -> AppTrustEvidence.REJECTED to "Certificate rejected"
            rows.any { it.label == ConnectionLabel.SUSPECTED_PINNING } -> AppTrustEvidence.PINNING to "Possible certificate pinning"
            else -> AppTrustEvidence.NONE to "No decrypted connections observed"
        }
        AppRow(uid, name ?: "UID $uid", evidence, rule, rule != null && rule !in excluded,
            learned.filter { it.uid == uid }.map { it.host }.sorted(), trust)
    }.sortedBy { it.title.lowercase() }
}

internal class RulesViewModel(container: AppContainer) : ViewModel() {
    private val policy = container.passthrough
    val state = combine(container.store.observe(LIVE_SESSION), policy.rules, policy.learned, ::appRows)
        .flowOn(Dispatchers.Default).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

    fun scope(row: AppRow, include: Boolean) {
        val rule = row.rule ?: return
        if (include) policy.remove(rule) else policy.add(rule)
    }

    fun forget(uid: Int) = policy.forgetApp(uid)
}

/**
 * Everything that decides whether Weaver reads a connection or forwards it untouched:
 * per-app inspection, host and app bypass rules, and rules learned from apps that
 * rejected the CA or appear to pin certificates.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun RulesScreen(
    rows: List<AppRow>,
    policy: PassthroughPolicy,
    change: (AppRow, Boolean) -> Unit,
    forget: (Int) -> Unit,
) {
    Scaffold(topBar = { TopAppBar(title = { Text("Rules") }) }) { padding ->
        LazyColumn(
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = padding.calculateTopPadding(), bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Text(
                    "Choose which apps Weaver inspects. HTTPS inspection must be on. Most apps trust only system certificates or pin their own, so they stay encrypted and are forwarded untouched.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            item { SectionHeader("Apps") }
            if (rows.isEmpty()) item { Text("Apps appear here after capture identifies them.") }
            items(rows, key = { it.uid }) { row -> AppRule(row, change, forget) }
            item { SectionHeader(stringResource(R.string.passthrough_title)) }
            item { SectionCard { PassthroughSection(policy) } }
        }
    }
}

@Composable
private fun AppRule(row: AppRow, change: (AppRow, Boolean) -> Unit, forget: (Int) -> Unit) {
    val title = appLabel(row.rule?.value, row.title)
    val signals = LocalSignals.current
    SectionCard {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            SourceAvatar(title, row.rule?.value)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, style = MaterialTheme.typography.titleMedium)
                if (title != row.title) Text(row.title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                val (container, content) = when (row.trust) {
                    AppTrustEvidence.DECRYPTED -> signals.success to signals.onSuccess
                    AppTrustEvidence.MIXED, AppTrustEvidence.PINNING -> signals.warning to signals.onWarning
                    AppTrustEvidence.REJECTED -> signals.danger to signals.onDanger
                    AppTrustEvidence.SYSTEM_ONLY, AppTrustEvidence.NONE -> signals.neutral to signals.onNeutral
                }
                Tag(row.evidence, container, content)
            }
            Switch(row.included, { change(row, it) }, enabled = row.rule != null,
                modifier = Modifier.semantics { contentDescription = "Include ${row.title}" })
        }
        if (row.rule == null) Text("No unique package identified. Scope unavailable.", style = MaterialTheme.typography.bodySmall)
        if (row.learned.isNotEmpty()) {
            Text("Learned passthrough", style = MaterialTheme.typography.labelLarge)
            row.learned.forEach { Text(it, style = MaterialTheme.typography.bodySmall) }
            TextButton({ forget(row.uid) }) { Text("Reset learned passthrough") }
        }
    }
}

@Composable
internal fun PassthroughSection(policy: PassthroughPolicy) {
    val rules by policy.rules.collectAsStateWithLifecycle()
    val learned by policy.learned.collectAsStateWithLifecycle()
    var input by rememberSaveable { mutableStateOf("") }
    var error by remember { mutableStateOf<Int?>(null) }
    val type = MaterialTheme.typography
    val add = { kind: BypassRule.Kind ->
        val rule = BypassRule.parse(kind, input)
        if (rule == null) {
            error = if (kind == BypassRule.Kind.HOST) R.string.invalid_host else R.string.invalid_app
        } else {
            policy.add(rule)
            input = ""
            error = null
        }
    }
    Text(stringResource(R.string.passthrough_description), style = type.bodyMedium)
    rules.forEach { rule ->
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(if (rule.kind == BypassRule.Kind.HOST) R.string.rule_host else R.string.rule_app, rule.value),
                modifier = Modifier.weight(1f),
            )
            TextButton(onClick = { policy.remove(rule) }) { Text(stringResource(R.string.remove)) }
        }
        HorizontalDivider()
    }
    OutlinedTextField(
        value = input,
        onValueChange = { input = it; error = null },
        label = { Text(stringResource(R.string.passthrough_input)) },
        singleLine = true,
        isError = error != null,
        supportingText = error?.let { { Text(stringResource(it)) } },
        modifier = Modifier.fillMaxWidth(),
    )
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(onClick = { add(BypassRule.Kind.HOST) }) { Text(stringResource(R.string.add_host)) }
        OutlinedButton(onClick = { add(BypassRule.Kind.APP) }) { Text(stringResource(R.string.add_app)) }
    }
    Text(stringResource(R.string.learned_title), style = type.titleSmall)
    Text(stringResource(R.string.learned_description), style = type.bodySmall)
    if (learned.isEmpty()) {
        Text(stringResource(R.string.learned_none), style = type.bodySmall)
    } else {
        learned.toList().takeLast(20).asReversed().forEach { rule ->
            Text(
                stringResource(R.string.learned_entry, rule.uid?.let { "UID $it" } ?: stringResource(R.string.learned_unknown_app), rule.host),
                style = type.bodySmall,
            )
        }
        OutlinedButton(onClick = policy::forget) {
            Text(stringResource(R.string.forget_learned, learned.size))
        }
    }
}
