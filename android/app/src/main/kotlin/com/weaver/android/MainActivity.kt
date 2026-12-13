package com.weaver.android

import android.Manifest
import android.app.StatusBarManager
import android.content.ComponentName
import android.graphics.drawable.Icon
import android.content.pm.PackageManager
import android.net.VpnService
import androidx.activity.result.contract.ActivityResultContracts
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.StrictMode
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.BackHandler
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.mutableIntStateOf
import androidx.annotation.StringRes
import com.weaver.data.CaPlan
import kotlinx.coroutines.launch
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

class MainActivity : ComponentActivity() {
    private var review by mutableStateOf(false)
    private var openingTile by mutableStateOf(false)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == REVIEW_CAPTURE) review = true
    }

    private fun addTile() {
        if (Build.VERSION.SDK_INT < 33 || openingTile) return
        openingTile = true
        getSystemService(StatusBarManager::class.java).requestAddTileService(
            ComponentName(this, CaptureTileService::class.java),
            getString(R.string.app_name),
            Icon.createWithResource(this, R.drawable.weaver_monochrome),
            mainExecutor,
        ) { result ->
            openingTile = false
            val message = when (result) {
                StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED,
                StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED -> R.string.tile_added
                else -> R.string.tile_manual
            }
            Toast.makeText(this, message, Toast.LENGTH_LONG).show()
        }
    }

    private val inspector by viewModels<TrafficViewModel> {
        viewModelFactory {
            initializer { TrafficViewModel((application as WeaverApplication).container.live) }
        }
    }

    private val apps by viewModels<AppsViewModel> {
        viewModelFactory { initializer { AppsViewModel((application as WeaverApplication).container) } }
    }

    private val capture get() = (application as WeaverApplication).container.capture

    private val notifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        command(CaptureVpnService.START)
    }

    private val consent = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (it.resultCode == RESULT_OK) requestNotifications()
        else capture.phase.value = Phase.DENIED
    }

    private fun requestNotifications() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            command(CaptureVpnService.START)
        }
    }

    private fun requestCapture() {
        try {
            val prompt = VpnService.prepare(this)
            if (prompt == null) requestNotifications() else consent.launch(prompt)
        } catch (_: RuntimeException) {
            capture.phase.value = Phase.ERROR
        }
    }

    private fun command(action: String) {
        try {
            val intent = Intent(this, CaptureVpnService::class.java).setAction(action)
            if (action == CaptureVpnService.START) {
                capture.phase.value = Phase.STARTING
                startForegroundService(intent)
            } else {
                startService(intent)
            }
        } catch (_: RuntimeException) {
            capture.phase.value = Phase.ERROR
        }
    }

    private val authentication = DeviceAuthentication(this)
    private val lock by lazy {
        val settings = (application as WeaverApplication).container.settings
        InspectorLock(settings.lockEnabled, {
            authentication.protect(it)
            settings.lockEnabled = it
        }, authentication::show)
    }

    override fun onStop() {
        lock.background()
        super.onStop()
    }

    override fun onDestroy() {
        lock.dispose()
        authentication.cancel()
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        authentication.protect(lock.enabled)
        enableEdgeToEdge()
        review = savedInstanceState == null && intent.action == REVIEW_CAPTURE
        if (BuildConfig.DEBUG) StrictMode.enableDefaults()
        val device = getString(R.string.device_info, Build.MODEL, Build.VERSION.RELEASE, Build.VERSION.SDK_INT)
        setContent {
            val container = (application as WeaverApplication).container
            val preferences by container.settings.state.collectAsStateWithLifecycle()
            val dark = when (preferences.appearance) {
                Appearance.System -> isSystemInDarkTheme()
                Appearance.Light -> false
                Appearance.Dark -> true
            }
            MaterialTheme(colorScheme = if (dark) darkColorScheme() else lightColorScheme()) {
                var wizard by rememberSaveable { mutableStateOf(false) }
                var settings by rememberSaveable { mutableStateOf(false) }
                var showApps by rememberSaveable { mutableStateOf(false) }
                var setup by rememberSaveable { mutableStateOf(false) }
                if (lock.locked) {
                    LockedScreen(lock)
                    return@MaterialTheme
                }
                val state by inspector.state.collectAsStateWithLifecycle()
                val phase by capture.phase.collectAsStateWithLifecycle()
                val inspecting by capture.decrypting.collectAsStateWithLifecycle()
                val managed by capture.alwaysOn.collectAsStateWithLifecycle()
                val dropped by capture.dropped.collectAsStateWithLifecycle()
                val decrypt by (application as WeaverApplication).container.decryption.enabled.collectAsStateWithLifecycle()
                if (wizard && !review && !phase.busy) {
                    SetupWizard(container, ::openSecuritySettings, ::openVpnSettings, { wizard = false }) {
                        wizard = false
                        settings = false
                        review = true
                    }
                } else if (showApps && !review) {
                    val rows by apps.state.collectAsStateWithLifecycle()
                    BackHandler { showApps = false }
                    AppsScreen(rows, apps::scope, apps::forget) { showApps = false }
                } else if (setup && !review) {
                    BackHandler { setup = false }
                    SetupScreen(device, ::openVpnSettings, ::openSecuritySettings, ::addTile) { setup = false }
                } else if (settings && !review) {
                    BackHandler { settings = false }
                    SettingsScreen(container, lock, preferences, phase, state.selected, { showApps = true },
                        { setup = true }, { wizard = true }, ::openVpnSettings, ::openSecuritySettings) { settings = false }
                } else {
                    InspectorScreen(
                        state, inspector::update, inspector::select,
                        inspector::clear, inspector::observe, phase, dropped,
                        ::requestCapture, { if (managed) openVpnSettings() else command(CaptureVpnService.STOP) },
                        review, { wizard = false; setup = false; showApps = false; settings = false; review = false },
                        inspecting = inspecting, managed = managed, onWizard = { wizard = true }, onApps = { showApps = true }, onSettings = { settings = true },
                        decrypt = decrypt, loadBody = inspector::body, loadMessages = inspector::messages,
                    ) { setup = true }
                }
            }
        }
    }

    private fun openSecuritySettings() {
        try {
            startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
        } catch (_: ActivityNotFoundException) {
            Toast.makeText(this, R.string.security_unavailable, Toast.LENGTH_LONG).show()
        }
    }

    private fun openVpnSettings() {
        try {
            startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
        } catch (_: ActivityNotFoundException) {
            Toast.makeText(this, R.string.vpn_unavailable, Toast.LENGTH_LONG).show()
        }
    }
}

@Composable
private fun SetupScreen(
    device: String,
    onReviewVpn: () -> Unit,
    onOpenSecurity: () -> Unit,
    addTile: () -> Unit,
    onBack: () -> Unit,
) {
    val container = (LocalContext.current.applicationContext as WeaverApplication).container
    val type = MaterialTheme.typography
    Surface {
        Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.TopCenter) {
            Column(
                modifier = Modifier.widthIn(max = 560.dp).verticalScroll(rememberScrollState()).padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                androidx.compose.material3.TextButton(onClick = onBack) {
                    Text(stringResource(R.string.back))
                }
                Text(stringResource(R.string.app_name), style = type.displaySmall)
                Text(stringResource(R.string.preview))
                HorizontalDivider()
                Text(stringResource(R.string.quick_settings), style = type.titleMedium)
                if (Build.VERSION.SDK_INT >= 33) {
                    Button(onClick = addTile) { Text(stringResource(R.string.add_tile)) }
                } else {
                    Text(stringResource(R.string.tile_manual))
                }
                HorizontalDivider()
                Text(stringResource(R.string.device), style = type.titleMedium)
                Text(device)
                HorizontalDivider()
                Text(stringResource(R.string.vpn_title), style = type.titleMedium)
                Text(stringResource(R.string.vpn_description))
                Button(onClick = onReviewVpn) {
                    Text(stringResource(R.string.vpn_settings))
                }
                HorizontalDivider()
                CertificatePanel(container, onOpenSecurity)
                HorizontalDivider()
                PassthroughSection(container.passthrough)
            }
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
    androidx.compose.material3.OutlinedButton(onClick = onOpenSecurity) {
        Text(stringResource(R.string.open_security))
    }
}

@Composable
private fun DecryptionSection(enabled: Boolean, active: Boolean, available: Boolean, onChange: (Boolean) -> Unit) {
    var asking by rememberSaveable { mutableStateOf(false) }
    val type = MaterialTheme.typography
    androidx.compose.foundation.layout.Row(verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.decrypt_title), style = type.titleMedium, modifier = Modifier.weight(1f))
        androidx.compose.material3.Switch(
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
private fun PassthroughSection(policy: com.weaver.data.PassthroughPolicy) {
    val rules by policy.rules.collectAsStateWithLifecycle()
    val learned by policy.learned.collectAsStateWithLifecycle()
    var input by rememberSaveable { mutableStateOf("") }
    var error by remember { mutableStateOf<Int?>(null) }
    val type = MaterialTheme.typography
    val add = { kind: com.weaver.data.BypassRule.Kind ->
        val rule = com.weaver.data.BypassRule.parse(kind, input)
        if (rule == null) {
            error = if (kind == com.weaver.data.BypassRule.Kind.HOST) R.string.invalid_host else R.string.invalid_app
        } else {
            policy.add(rule)
            input = ""
            error = null
        }
    }
    Text(stringResource(R.string.passthrough_title), style = type.titleMedium)
    Text(stringResource(R.string.passthrough_description))
    rules.forEach { rule ->
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(if (rule.kind == com.weaver.data.BypassRule.Kind.HOST) R.string.rule_host else R.string.rule_app, rule.value),
                modifier = Modifier.weight(1f),
            )
            androidx.compose.material3.TextButton(onClick = { policy.remove(rule) }) { Text(stringResource(R.string.remove)) }
        }
    }
    androidx.compose.material3.OutlinedTextField(
        value = input,
        onValueChange = { input = it; error = null },
        label = { Text(stringResource(R.string.passthrough_input)) },
        singleLine = true,
        isError = error != null,
        supportingText = error?.let { { Text(stringResource(it)) } },
        modifier = Modifier.fillMaxWidth(),
    )
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        androidx.compose.material3.OutlinedButton(onClick = { add(com.weaver.data.BypassRule.Kind.HOST) }) { Text(stringResource(R.string.add_host)) }
        androidx.compose.material3.OutlinedButton(onClick = { add(com.weaver.data.BypassRule.Kind.APP) }) { Text(stringResource(R.string.add_app)) }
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
        androidx.compose.material3.OutlinedButton(onClick = policy::forget) {
            Text(stringResource(R.string.forget_learned, learned.size))
        }
    }
}

@Composable
private fun TrustCheckSection(checking: Boolean, result: TrustCheck?, onRun: () -> Unit) {
    Text(stringResource(R.string.trust_title), style = MaterialTheme.typography.titleSmall)
    Text(stringResource(R.string.trust_description, SELF_TEST_HOST), style = MaterialTheme.typography.bodySmall)
    androidx.compose.material3.OutlinedButton(onClick = onRun, enabled = !checking) {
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
