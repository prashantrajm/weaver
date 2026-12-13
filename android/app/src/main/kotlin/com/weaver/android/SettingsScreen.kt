package com.weaver.android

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
import com.weaver.data.HistoryScope
import com.weaver.traffic.TrafficRow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal val Phase.busy get() = this == Phase.RUNNING || this == Phase.STARTING || this == Phase.STOPPING

@Composable
internal fun SettingsScreen(
    container: AppContainer, lock: InspectorLock, settings: Preferences, phase: Phase, selected: TrafficRow?,
    apps: () -> Unit, setup: () -> Unit, wizard: () -> Unit, vpn: () -> Unit, security: () -> Unit, back: () -> Unit,
) {
    var helper by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    if (helper) {
        androidx.activity.compose.BackHandler { helper = false }
        DeveloperHelper { helper = false }
        return
    }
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
    Surface {
        Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            TextButton(back, enabled = !busy) { Text("Back to traffic") }
            Text("Settings", style = MaterialTheme.typography.headlineMedium)
            Text("Appearance", style = MaterialTheme.typography.titleMedium)
            Options(Appearance.entries, settings.appearance, true, { it.name }) { container.settings.save(settings.copy(appearance = it)) }
            HorizontalDivider()
            Text("HTTPS inspection", style = MaterialTheme.typography.titleMedium)
            Button(wizard, enabled = !phase.busy) { Text("Run setup guide") }
            OutlinedButton(setup, enabled = !phase.busy) { Text("Certificate, trust and bypass rules") }
            OutlinedButton(apps) { Text("Apps and decryption scope") }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Block QUIC during inspection", Modifier.weight(1f))
                Switch(settings.blockQuic, { container.settings.save(settings.copy(blockQuic = it)) })
            }
            Text("Applies next capture. Blocking UDP port 443 encourages TCP fallback. If allowed, HTTP/3 traffic remains encrypted.")
            HorizontalDivider()
            Text("Always-on VPN", style = MaterialTheme.typography.titleMedium)
            Text("Start capture manually once to review what Weaver saves. To allow Android to restart capture with your saved settings, choose Weaver in system VPN settings and enable Always-on VPN. Turn it off there to stop automatic capture. Blocking connections without VPN can interrupt all network access.")
            OutlinedButton(vpn) { Text("System VPN settings") }
            Text("History", style = MaterialTheme.typography.titleMedium)
            Text("Oldest records are removed first. The size budget estimates captured content. Open connections can temporarily exceed it.")
            if (phase.busy) Text("Stop capture to manage history or change certificate settings.")
            Options(listOf(1, 7, 30), settings.days, idle, { if (it == 1) "1 day" else "$it days" }) {
                pending = settings.copy(days = it)
            }
            Options(listOf(250, 500, 1000, 2000), settings.megabytes, idle, { "$it MB" }) {
                pending = settings.copy(megabytes = it)
            }
            if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            Text("HAR includes all saved exchanges. URLs, headers and bodies may contain private data. Cookie and authorization headers are omitted.")
            OutlinedButton({ save.launch("Weaver.har") }, enabled = idle) { Text("Save HAR 1.2") }
            selected?.let { row ->
                Text("Selected connection", style = MaterialTheme.typography.labelLarge)
                TextButton({ clear = HistoryScope.Domain(row.domain) }, enabled = idle) { Text("Clear domain · ${row.domain}") }
                row.uid?.let { uid ->
                    TextButton({ clear = HistoryScope.App(uid) }, enabled = idle) { Text("Clear app UID $uid · ${row.app}") }
                }
            } ?: Text("Select a connection in Traffic before opening Settings to clear its app or domain.")
            TextButton({ clear = HistoryScope.All }, enabled = idle) { Text("Clear all history") }
            HorizontalDivider()
            OutlinedButton({ helper = true }) { Text("Developer helper") }
            Text("Privacy and certificates", style = MaterialTheme.typography.titleMedium)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("App lock", Modifier.weight(1f))
                Switch(lock.enabled, { lock.authenticate(it) }, enabled = !lock.authenticating)
            }
            Text("Require biometrics or your device credential when returning to Weaver. Capture continues in the background. Screenshots are blocked while app lock is enabled.")
            Text("Capture history stays on this device until you copy, share or export it. Most apps trust only system certificates.")
            Text("To remove Weaver’s CA, stop capture. In system Settings open Security › Encryption and credentials › User credentials. Select the Weaver certificate and remove it. Menu names vary. Delete the exported certificate from Downloads separately.")
            OutlinedButton(security) { Text("Open security settings") }
            Text("Weaver " + BuildConfig.VERSION_NAME, style = MaterialTheme.typography.labelMedium)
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
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        values.forEach { value ->
            FilterChip(selected == value, { if (value != selected) change(value) }, { Text(label(value)) }, enabled = enabled)
        }
    }
}
