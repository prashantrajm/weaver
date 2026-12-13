package com.weaver.android.https

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import com.weaver.android.settings.Options

internal enum class DebugTarget(val title: String, val instructions: String) {
    NATIVE("Native", "In your application module, use src/debug. Rebuild the debug variant."),
    REACT("React Native", "Use android/app/src/debug in your project. Rebuild the native debug app. Reloading JavaScript alone will not apply these changes."),
    EXPO("Expo", "Use a development build of your project with its own Android directory. After prebuild, edit android/app/src/debug and rebuild the debug variant. Clean prebuild can replace these files. Preserve changes through a local config plugin if you regenerate native projects."),
}

internal const val DEBUG_TRUST = """<network-security-config>
    <debug-overrides>
        <trust-anchors>
            <certificates src="user" />
        </trust-anchors>
    </debug-overrides>
</network-security-config>"""

internal const val DEBUG_MANIFEST = """<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:networkSecurityConfig="@xml/debug_trust" />
</manifest>"""

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun DeveloperHelper(back: () -> Unit) {
    var target by rememberSaveable { mutableStateOf(DebugTarget.NATIVE) }
    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = { IconButton(back) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") } },
                title = { Text("Developer helper") },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text("For debug builds of your own app. This lets the build trust user-installed CAs, including Weaver’s. Keep release settings unchanged.")
            Options(DebugTarget.entries, target, true, { it.title }) { target = it }
            Text(target.instructions)
            Text("Merge these snippets into the debug source set. If you already use a network security config, add debug-overrides to that resource and keep the existing manifest reference.")
            Snippet("res/xml/debug_trust.xml", DEBUG_TRUST)
            Snippet("AndroidManifest.xml", DEBUG_MANIFEST)
            Text("Install your debug build and make a test request. Apps using custom certificate checks or a separate network stack may still stay encrypted.")
        }
    }
}

@Composable
private fun Snippet(path: String, code: String) {
    val clipboard = LocalContext.current.getSystemService(ClipboardManager::class.java)
    var copied by remember { mutableStateOf(false) }
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(path, style = MaterialTheme.typography.titleSmall)
            SelectionContainer {
                Text(code, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
            }
            TextButton({
                clipboard.setPrimaryClip(ClipData.newPlainText(path, code))
                copied = true
            }) { Text(if (copied) "Copied" else "Copy snippet") }
        }
    }
}
