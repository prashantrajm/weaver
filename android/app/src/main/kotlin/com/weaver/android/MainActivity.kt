package com.weaver.android

import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.StrictMode
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (BuildConfig.DEBUG) StrictMode.enableDefaults()
        val device = getString(R.string.device_info, Build.MODEL, Build.VERSION.RELEASE, Build.VERSION.SDK_INT)
        setContent {
            MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
                SetupScreen(device, ::openVpnSettings)
            }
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
private fun SetupScreen(device: String, onReviewVpn: () -> Unit) {
    val type = MaterialTheme.typography
    Surface {
        Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.TopCenter) {
            Column(
                modifier = Modifier.widthIn(max = 560.dp).verticalScroll(rememberScrollState()).padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Text(stringResource(R.string.app_name), style = type.displaySmall)
                Text(stringResource(R.string.idle), style = type.titleMedium, color = MaterialTheme.colorScheme.primary)
                Text(stringResource(R.string.preview))
                HorizontalDivider()
                Text(stringResource(R.string.device), style = type.titleMedium)
                Text(device)
                HorizontalDivider()
                Text(stringResource(R.string.vpn_title), style = type.titleMedium)
                Text(stringResource(R.string.vpn_description))
                Button(onClick = onReviewVpn) {
                    Text(stringResource(R.string.vpn_settings))
                }
            }
        }
    }
}
