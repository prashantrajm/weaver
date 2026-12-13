package com.weaver.android.settings

import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.weaver.android.AppContainer
import com.weaver.android.Appearance
import com.weaver.android.BuildConfig
import com.weaver.android.InspectorLock
import com.weaver.android.LIVE_SESSION
import com.weaver.android.Phase
import com.weaver.android.Preferences
import com.weaver.android.busy
import com.weaver.android.exportHar
import com.weaver.android.ui.components.SectionCard
import com.weaver.android.ui.components.SectionHeader
import com.weaver.data.HistoryScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SettingsScreen(
    container: AppContainer, lock: InspectorLock, settings: Preferences, phase: Phase,
    vpn: () -> Unit, security: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var pending by remember { mutableStateOf<Preferences?>(null) }
    var clear by remember { mutableStateOf<HistoryScope?>(null) }
    var scrub by remember { mutableStateOf(false) }
    val idle = !phase.busy && !busy
    fun perform(success: String, action: suspend () -> Unit) {
        if (!idle) return
        busy = true
        scope.launch {
            val result = try {
                withContext(Dispatchers.IO) { action() }
                success
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                "Could not finish. Check storage and stop capture before retrying."
            } finally {
                busy = false
            }
            Toast.makeText(context, result, Toast.LENGTH_LONG).show()
        }
    }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        if (uri != null) perform("HAR saved") {
            checkNotNull(context.contentResolver.openOutputStream(uri, "wt")).bufferedWriter().use {
                container.store.exportHar(it)
            }
        }
    }
    Scaffold(topBar = { TopAppBar(title = { Text("Settings") }) }) { padding ->
        Column(
            Modifier.fillMaxSize().padding(top = padding.calculateTopPadding()).verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SectionHeader("Appearance")
            SectionCard {
                Options(Appearance.entries, settings.appearance, true, { it.name }) { container.settings.save(settings.copy(appearance = it)) }
            }
            SectionHeader("Always-on VPN")
            SectionCard {
                Text("Start capture manually once to review what Weaver saves. To allow Android to restart capture with your saved settings, choose Weaver in system VPN settings and enable Always-on VPN. Turn it off there to stop automatic capture. Blocking connections without VPN can interrupt all network access.",
                    style = MaterialTheme.typography.bodyMedium)
                OutlinedButton(vpn) { Text("System VPN settings") }
            }
            SectionHeader("History")
            SectionCard {
                Text("Oldest records are removed first. The size budget estimates captured content. Open connections can temporarily exceed it.",
                    style = MaterialTheme.typography.bodyMedium)
                if (phase.busy) Text("Stop capture to manage history.", color = MaterialTheme.colorScheme.error)
                Text("Keep for", style = MaterialTheme.typography.labelLarge)
                Options(listOf(1, 7, 30), settings.days, idle, { if (it == 1) "1 day" else "$it days" }) {
                    pending = settings.copy(days = it)
                }
                Text("Size budget", style = MaterialTheme.typography.labelLarge)
                Options(listOf(250, 500, 1000, 2000), settings.megabytes, idle, { "$it MB" }) {
                    pending = settings.copy(megabytes = it)
                }
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                HorizontalDivider()
                Text("HAR includes all saved exchanges. URLs, headers and bodies may contain private data. Cookie and authorization headers are omitted.",
                    style = MaterialTheme.typography.bodySmall)
                OutlinedButton({ save.launch("Weaver.har") }, enabled = idle) { Text("Save HAR 1.2") }
                Text("Clear one app or domain from its page in Traffic.", style = MaterialTheme.typography.bodySmall)
                TextButton({ clear = HistoryScope.All }, enabled = idle) { Text("Clear all history") }
            }
            SectionHeader("Privacy")
            SectionCard {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("App lock", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                    Switch(lock.enabled, { lock.authenticate(it) }, enabled = !lock.authenticating)
                }
                Text("Require biometrics or your device credential when returning to Weaver. Capture continues in the background. Screenshots are blocked while app lock is enabled.",
                    style = MaterialTheme.typography.bodySmall)
                HorizontalDivider()
                Text("Capture history stays on this device until you copy, share or export it. Most apps trust only system certificates.",
                    style = MaterialTheme.typography.bodySmall)
                Text("To remove Weaver’s CA, stop capture. In system Settings open Security › Encryption and credentials › User credentials. Select the Weaver certificate and remove it. Menu names vary. Delete the exported certificate from Downloads separately.",
                    style = MaterialTheme.typography.bodySmall)
                OutlinedButton(security) { Text("Open security settings") }
            }
            Text("Weaver " + BuildConfig.VERSION_NAME, style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    pending?.let { value ->
        AlertDialog(onDismissRequest = { pending = null }, title = { Text("Apply retention limits?") },
            text = { Text("Older records beyond the new limits will be deleted immediately.") },
            confirmButton = { TextButton({
                pending = null
                perform("Retention updated") {
                    container.store.prune(LIVE_SESSION, value.retention)
                    container.settings.save(value)
                }
            }, enabled = idle) { Text("Apply") } },
            dismissButton = { TextButton({ pending = null }) { Text("Cancel") } })
    }
    clear?.let { target ->
        AlertDialog(onDismissRequest = { clear = null }, title = { Text(target.confirmation()) },
            text = {
                Column {
                    Text("This deletes matching history and files permanently.")
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(scrub, { scrub = it })
                        Text("Overwrite body and message files first")
                    }
                    Text("Flash storage may retain older copies. Physical erasure cannot be guaranteed.")
                }
            },
            confirmButton = { TextButton({
                clear = null
                perform("History cleared") { container.store.clear(LIVE_SESSION, target, scrub) }
            }, enabled = idle) { Text("Delete") } },
            dismissButton = { TextButton({ clear = null }) { Text("Cancel") } })
    }
}

private fun HistoryScope.confirmation() = when (this) {
    HistoryScope.All -> "Clear all history?"
    is HistoryScope.App -> "Clear history for UID $uid?"
    is HistoryScope.Domain -> "Clear history for $group?"
}

@Composable
internal fun <T> Options(values: List<T>, selected: T, enabled: Boolean, label: (T) -> String, change: (T) -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        values.forEach { value ->
            FilterChip(selected == value, { if (value != selected) change(value) }, { Text(label(value)) }, enabled = enabled)
        }
    }
}
