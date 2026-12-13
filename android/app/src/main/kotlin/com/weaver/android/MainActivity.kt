package com.weaver.android

import android.Manifest
import android.app.StatusBarManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.StrictMode
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.weaver.android.ui.ProvideAppIdentities
import com.weaver.android.ui.SystemActions
import com.weaver.android.ui.WeaverApp
import com.weaver.android.ui.theme.WeaverTheme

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
            WeaverTheme(preferences.appearance) {
                if (lock.locked) {
                    LockedScreen(lock)
                    return@WeaverTheme
                }
                ProvideAppIdentities(container) {
                    WeaverApp(container, lock, actions, device, review) { review = false }
                }
            }
        }
    }

    private val actions = object : SystemActions {
        override fun startCapture() = requestCapture()
        override fun stopCapture() = command(CaptureVpnService.STOP)
        override fun openVpnSettings() = this@MainActivity.openVpnSettings()
        override fun openSecuritySettings() = this@MainActivity.openSecuritySettings()
        override fun addTile() = this@MainActivity.addTile()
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
