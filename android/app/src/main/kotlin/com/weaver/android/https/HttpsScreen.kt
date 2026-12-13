package com.weaver.android.https

import android.os.Build
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.weaver.android.AppContainer
import com.weaver.android.CertificateStatus
import com.weaver.android.EXPORT_NAME
import com.weaver.android.Preferences
import com.weaver.android.R
import com.weaver.android.SELF_TEST_HOST
import com.weaver.android.TrustCheck
import com.weaver.android.certificateStatuses
import com.weaver.android.exportCertificate
import com.weaver.android.installSteps
import com.weaver.android.message
import com.weaver.android.planMessage
import com.weaver.android.prepareCertificate
import com.weaver.android.runTrustSelfTest
import com.weaver.android.ui.components.SectionCard
import com.weaver.android.ui.components.SectionHeader
import com.weaver.data.CaPlan
import kotlinx.coroutines.launch

/**
 * The HTTPS tab: this installation's CA, the verified trust check, the decryption
 * switch and related capture options. Everything that makes decryption work lives here.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun HttpsScreen(
    container: AppContainer,
    settings: Preferences,
    captureActive: Boolean,
    device: String,
    onGuide: () -> Unit,
    onDeveloperGuide: () -> Unit,
    onOpenSecurity: () -> Unit,
    onReviewVpn: () -> Unit,
    onAddTile: () -> Unit,
) {
    Scaffold(topBar = { TopAppBar(title = { Text("HTTPS") }) }) { padding ->
        // A short static page: a plain scrolling column keeps every section composed.
        Column(
            Modifier.fillMaxSize().padding(top = padding.calculateTopPadding()).verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SectionCard {
                Text("Guided setup", style = MaterialTheme.typography.titleMedium)
                Text("Walk through VPN permission, the certificate, the trust check and your first decrypted request.")
                Button(onGuide, enabled = !captureActive) { Text("Run setup guide") }
                if (captureActive) Text("Stop capture to change certificate settings.", style = MaterialTheme.typography.bodySmall)
            }
            SectionHeader("Certificate and decryption")
            SectionCard { CertificatePanel(container, onOpenSecurity) }
            SectionHeader("Capture")
            SectionCard {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Block QUIC during inspection", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                    Switch(settings.blockQuic, { container.settings.save(settings.copy(blockQuic = it)) })
                }
                Text(
                    "Applies next capture. Blocking UDP port 443 encourages TCP fallback. If allowed, HTTP/3 traffic remains encrypted.",
                    style = MaterialTheme.typography.bodySmall,
                )
                HorizontalDivider()
                Text(stringResource(R.string.vpn_title), style = MaterialTheme.typography.titleSmall)
                Text(stringResource(R.string.vpn_description), style = MaterialTheme.typography.bodySmall)
                OutlinedButton(onReviewVpn) { Text(stringResource(R.string.vpn_settings)) }
                HorizontalDivider()
                Text(stringResource(R.string.quick_settings), style = MaterialTheme.typography.titleSmall)
                if (Build.VERSION.SDK_INT >= 33) {
                    OutlinedButton(onAddTile) { Text(stringResource(R.string.add_tile)) }
                } else {
                    Text(stringResource(R.string.tile_manual), style = MaterialTheme.typography.bodySmall)
                }
            }
            SectionHeader("Your own apps")
            SectionCard {
                Text("Let debug builds of your app trust Weaver’s certificate. Release builds stay unchanged.")
                FilledTonalButton(onDeveloperGuide) { Text("Developer helper") }
            }
            Text(stringResource(R.string.device) + " · " + device, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun CertificateAction(plan: CaPlan?, working: Boolean, @StringRes failure: Int?, onPrepare: () -> Unit) {
    plan?.let { planMessage(it) }?.let { Text(stringResource(it)) }
    val label = when (plan) {
        CaPlan.Create -> R.string.cert_create
        is CaPlan.Replace -> R.string.cert_replace
        else -> null
    }
    if (plan is CaPlan.Replace) Text(stringResource(R.string.cert_replace_note), style = MaterialTheme.typography.bodySmall)
    if (label != null) {
        Button(onClick = onPrepare, enabled = !working) {
            Text(stringResource(if (working) R.string.cert_working else label))
        }
    }
    // A blocked plan already explains the same failure.
    failure?.takeIf { it != plan?.let(::planMessage) }?.let {
        Text(stringResource(it), color = MaterialTheme.colorScheme.error)
    }
}

@Composable
private fun InstallGuide(@StringRes exported: Int?, onOpenSecurity: () -> Unit, onExport: () -> Unit) {
    Text(stringResource(R.string.install_title), style = MaterialTheme.typography.titleSmall)
    Text(stringResource(R.string.install_intro))
    Button(onClick = onExport) { Text(stringResource(R.string.export_action)) }
    exported?.let {
        Text(
            stringResource(it, EXPORT_NAME),
            color = if (it == R.string.export_done) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.error,
        )
    }
    Text(stringResource(installSteps(Build.MANUFACTURER)))
    Text(stringResource(R.string.install_paths_vary), style = MaterialTheme.typography.bodySmall)
    OutlinedButton(onClick = onOpenSecurity) {
        Text(stringResource(R.string.open_security))
    }
}

@Composable
private fun DecryptionSection(enabled: Boolean, active: Boolean, available: Boolean, onChange: (Boolean) -> Unit) {
    var asking by rememberSaveable { mutableStateOf(false) }
    val type = MaterialTheme.typography
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.decrypt_title), style = type.titleMedium, modifier = Modifier.weight(1f))
        Switch(
            checked = enabled,
            onCheckedChange = { if (it) asking = true else onChange(false) },
            enabled = available || enabled,
            modifier = Modifier.semantics { contentDescription = "Decrypt HTTPS" },
        )
    }
    Text(stringResource(R.string.decrypt_description))
    if (!available) Text(stringResource(R.string.decrypt_needs_cert), style = type.bodySmall)
    Text(
        stringResource(if (active) R.string.decrypt_active else R.string.decrypt_next_start),
        style = type.bodySmall,
    )
    if (asking) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(stringResource(R.string.decrypt_consent_title)) },
            text = { Text(stringResource(R.string.decrypt_consent_body), Modifier.verticalScroll(rememberScrollState())) },
            confirmButton = {
                androidx.compose.material3.TextButton(onClick = { onChange(true); asking = false }) {
                    Text(stringResource(R.string.agree))
                }
            },
            dismissButton = {
                androidx.compose.material3.TextButton(onClick = { asking = false }) { Text(stringResource(android.R.string.cancel)) }
            },
        )
    }
}

@Composable
private fun TrustCheckSection(checking: Boolean, result: TrustCheck?, onRun: () -> Unit) {
    Text(stringResource(R.string.trust_title), style = MaterialTheme.typography.titleSmall)
    Text(stringResource(R.string.trust_description, SELF_TEST_HOST), style = MaterialTheme.typography.bodySmall)
    OutlinedButton(onClick = onRun, enabled = !checking) {
        Text(stringResource(if (checking) R.string.trust_running else R.string.trust_run))
    }
    result?.let {
        Text(
            stringResource(it.message()),
            color = if (it == TrustCheck.VERIFIED) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
        )
    }
}

@Composable
internal fun CertificatePanel(
    container: AppContainer, onOpenSecurity: () -> Unit, guided: Boolean = false, next: () -> Unit = {},
) {
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    var working by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<Int?>(null) }
    var exported by remember { mutableStateOf<Int?>(null) }
    var checking by remember { mutableStateOf(false) }
    var trust by remember { mutableStateOf<TrustCheck?>(null) }
    var generation by remember { mutableIntStateOf(0) }
    androidx.lifecycle.compose.LifecycleResumeEffect(container) {
        onPauseOrDispose {
            generation++
            trust = null
            checking = false
        }
    }
    val status by remember(container, revision) {
        certificateStatuses(container.certificateFile, container.authority)
    }.collectAsStateWithLifecycle(
        initialValue = CertificateStatus(R.string.cert_checking),
        minActiveState = Lifecycle.State.RESUMED,
    )
    val prepare: () -> Unit = {
        if (!working) {
            working = true
            failure = null
            generation++
            checking = false
            trust = null
            exported = null
            scope.launch {
                failure = prepareCertificate(container.authority)
                working = false
                revision++
            }
        }
    }
    val type = MaterialTheme.typography
    Text(stringResource(R.string.cert_title), style = type.titleMedium)
    Text(stringResource(status.local))
    status.store?.let { store ->
        Text(stringResource(store))
        Text(stringResource(R.string.cert_limit), style = type.bodySmall)
    }
    CertificateAction(status.plan, working, failure, prepare)
    if (status.plan == CaPlan.Reuse) {
        InstallGuide(exported, onOpenSecurity) {
            scope.launch { exported = exportCertificate(container.certificateFile, container.downloads) }
        }
        TrustCheckSection(checking, trust) {
            if (!checking) {
                checking = true
                trust = null
                val attempt = ++generation
                scope.launch {
                    val result = runTrustSelfTest(
                        container.authority, container.pipeline, container.chainTrust,
                        resolve = container.resolveHost, roots = container.serverRoots,
                    )
                    if (attempt == generation) {
                        trust = result
                        checking = false
                        revision++
                    }
                }
            }
        }
    }
    HorizontalDivider()
    val decrypt by container.decryption.enabled.collectAsStateWithLifecycle()
    val decrypting by container.capture.decrypting.collectAsStateWithLifecycle()
    val verified = status.plan == CaPlan.Reuse && trust == TrustCheck.VERIFIED
    if (!guided || verified || decrypt) DecryptionSection(decrypt, decrypting, status.plan == CaPlan.Reuse, container.decryption::set)
    if (guided) {
        if (!verified) Text("Run the trust check before continuing with HTTPS.")
        Button(onClick = next, enabled = decrypt && verified) { Text("Continue with HTTPS") }
    }
}
