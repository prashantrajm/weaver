package com.weaver.android

import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.view.WindowManager
import android.widget.Toast
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/** The unlock grant belongs only to this activity. Never persist it or restore it from a bundle. */
internal class InspectorLock(
    enabled: Boolean,
    private val persist: (Boolean) -> Unit,
    private val prompt: ((Boolean) -> Unit) -> Unit,
) {
    var enabled by mutableStateOf(enabled)
        private set
    var locked by mutableStateOf(enabled)
        private set
    var authenticating by mutableStateOf(false)
        private set
    private var attempt = 0

    fun background() {
        locked = enabled
        // A successful prompt may return from the system credential activity.
        // An authenticated grant must never be carried over to another activity.
    }

    fun dispose() {
        attempt++
        authenticating = false
        locked = enabled
    }

    fun authenticate(desired: Boolean = enabled) {
        if (authenticating || (locked && !desired)) return
        authenticating = true
        val id = ++attempt
        prompt { success ->
            if (attempt == id) {
                attempt++
                authenticating = false
                if (success) {
                    if (enabled != desired) persist(desired)
                    enabled = desired
                    locked = false
                }
            }
        }
    }
}

internal class DeviceAuthentication(private val activity: Activity) {
    private var signal: CancellationSignal? = null

    fun protect(enabled: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_SECURE
        if (enabled) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }

    fun cancel() { signal?.cancel() }

    @Suppress("DEPRECATION")
    fun show(result: (Boolean) -> Unit) {
        fun fail(message: CharSequence) {
            Toast.makeText(activity, message, Toast.LENGTH_LONG).show()
            result(false)
        }
        if (!activity.getSystemService(KeyguardManager::class.java).isDeviceSecure) {
            fail("Set a device screen lock before using app lock.")
            return
        }
        val cancellation = CancellationSignal()
        signal = cancellation
        try {
            val builder = BiometricPrompt.Builder(activity).setTitle("Authenticate for Weaver")
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG or
                    BiometricManager.Authenticators.DEVICE_CREDENTIAL)
            } else {
                builder.setDeviceCredentialAllowed(true)
            }
            builder.build().authenticate(cancellation, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                    result(!cancellation.isCanceled && !activity.isDestroyed)
                }
                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    if (!cancellation.isCanceled) fail(errString)
                }
            })
        } catch (_: RuntimeException) {
            fail("Device authentication unavailable. Check your screen lock.")
        }
    }
}

@Composable
internal fun LockedScreen(lock: InspectorLock) {
    Surface(Modifier.fillMaxSize()) {
        Column(Modifier.safeDrawingPadding().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically)) {
            Text("Weaver is locked", style = MaterialTheme.typography.headlineMedium)
            Button({ lock.authenticate() }, enabled = !lock.authenticating) { Text("Unlock inspector") }
        }
    }
}
