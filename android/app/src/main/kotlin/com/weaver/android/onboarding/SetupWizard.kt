package com.weaver.android.onboarding

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.weaver.android.AppContainer
import com.weaver.android.R
import com.weaver.android.https.CertificatePanel

internal enum class SetupStep(val heading: String) {
    VPN("Allow a local VPN"), HTTPS("Choose what to capture"),
    CERTIFICATE("Install and verify"), NETWORK("Network coverage"),
    BATTERY("Background capture"), FINISH("Try a browser request")
}

internal fun batteryGuide(manufacturer: String) = when {
    manufacturer.equals("samsung", true) ->
        "If capture stops in the background, open Settings › Apps › Weaver › Battery and select Unrestricted. Also check Background usage limits for sleeping apps."
    else -> "If capture stops in the background, check Settings › Apps › Weaver › Battery and allow background use. Menu names vary by device."
}

@Composable
internal fun SetupWizard(
    container: AppContainer, openSecurity: () -> Unit, openVpn: () -> Unit,
    dismiss: () -> Unit, finish: () -> Unit,
) {
    val context = LocalContext.current
    var step by rememberSaveable { mutableStateOf(SetupStep.VPN) }
    var denied by rememberSaveable { mutableStateOf(false) }
    val enabled by container.decryption.enabled.collectAsStateWithLifecycle()
    val vpn = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        denied = it.resultCode != Activity.RESULT_OK
        if (!denied) step = SetupStep.HTTPS
    }
    val previous = {
        when (step) {
            SetupStep.VPN -> dismiss()
            SetupStep.NETWORK -> step = if (enabled) SetupStep.CERTIFICATE else SetupStep.HTTPS
            else -> step = SetupStep.entries[step.ordinal - 1]
        }
    }
    BackHandler { previous() }
    Surface {
        Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(previous) { Text("Back") }
                TextButton(dismiss) { Text("Close guide") }
            }
            LinearProgressIndicator(progress = { (step.ordinal + 1f) / SetupStep.entries.size }, modifier = Modifier.fillMaxWidth())
            Text(step.heading, style = MaterialTheme.typography.headlineMedium)
            key(step) {
                Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 28.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    when (step) {
                        SetupStep.VPN -> {
                            Text(stringResource(R.string.consent_body))
                            Text("This step grants VPN permission. You’ll choose whether to inspect HTTPS next. Capture stays off until you confirm Start.")
                            if (denied) Text("VPN permission was not granted. Try again or close the guide.", color = MaterialTheme.colorScheme.error)
                            Button({
                                try {
                                    val prompt = container.prepareVpn(context)
                                    if (prompt == null) step = SetupStep.HTTPS else vpn.launch(prompt)
                                } catch (_: RuntimeException) { denied = true }
                            }) { Text("Review VPN permission") }
                        }
                        SetupStep.HTTPS -> {
                            Text("Metadata shows connections without reading their contents. To inspect a browser request, choose HTTPS and install your own Weaver certificate.")
                            Text("Most Android apps trust only system certificates. Those connections stay encrypted. Some apps also use certificate pinning.")
                            Button({ step = SetupStep.CERTIFICATE }) { Text("Set up HTTPS") }
                            OutlinedButton({
                                container.decryption.set(false)
                                step = SetupStep.NETWORK
                            }) { Text("Use metadata only") }
                        }
                        SetupStep.CERTIFICATE -> {
                            Text("Create this installation’s certificate, save it, then follow the system steps. Return here and run the trust check.")
                            CertificatePanel(container, openSecurity, guided = true) { step = SetupStep.NETWORK }
                        }
                        SetupStep.NETWORK -> {
                            Text("Weaver captures IPv4 and IPv6 traffic in this profile. Work profiles may have a separate VPN. Private DNS can limit host names.")
                            Text("HTTP/3 uses QUIC. With HTTPS inspection on, blocking QUIC encourages a retry over TCP. Some clients may not retry. Change this in the HTTPS tab.")
                            Button({ step = SetupStep.BATTERY }) { Text("Continue") }
                        }
                        SetupStep.BATTERY -> {
                            Text(batteryGuide(Build.MANUFACTURER))
                            OutlinedButton({
                                val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    android.net.Uri.fromParts("package", context.packageName, null))
                                runCatching { context.startActivity(intent) }
                            }) { Text("Open app settings") }
                            Text("Optional after your first manual start, enable Always-on VPN for Weaver in system VPN settings to let Android restart capture. Blocking connections without VPN may leave you offline if capture stops.")
                            TextButton(openVpn) { Text("Review VPN settings") }
                            Button({ step = SetupStep.FINISH }) { Text("Continue") }
                        }
                        SetupStep.FINISH -> {
                            Text(if (enabled) "Confirm Start, then visit https://example.com in a browser that accepts user certificates. Return to Traffic and look for HTTPS request decrypted. Open the browser there to see each request."
                                else "Confirm Start, open a browser and load a page. Return to Traffic to see the connection. You can add HTTPS inspection later from the HTTPS tab.")
                            Text("If a page was already open, reload it in a fresh tab. You can rerun this guide from the HTTPS tab.")
                            Button(finish) { Text("Review and start capture") }
                        }
                    }
                }
            }
        }
    }
}
