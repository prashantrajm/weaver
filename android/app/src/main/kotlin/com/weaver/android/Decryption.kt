package com.weaver.android

import android.content.Context
import androidx.core.content.edit
import bridge.CASigner
import bridge.Engine
import com.weaver.data.CertificatePresence
import com.weaver.data.certificatePresence
import com.weaver.data.CertificateAuthority
import com.weaver.data.RuleStorage
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.cert.X509Certificate
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** The user's decryption choice. Off until they accept the separate disclosure. */
internal class DecryptionSetting(context: Context) {
    private val prefs = context.getSharedPreferences("weaver", Context.MODE_PRIVATE)
    private val state = MutableStateFlow(prefs.getBoolean(KEY, false))
    val enabled = state.asStateFlow()

    fun set(enabled: Boolean) {
        prefs.edit { putBoolean(KEY, enabled) }
        state.value = enabled
    }

    private companion object {
        const val KEY = "decrypt"
    }
}

internal class PrefsRuleStorage(context: Context) : RuleStorage {
    private val prefs = context.getSharedPreferences("passthrough", Context.MODE_PRIVATE)
    override fun read(key: String): Set<String>? = prefs.getStringSet(key, null)
    override fun write(key: String, values: Set<String>) = prefs.edit { putStringSet(key, values) }
}

/** Signs with the Keystore handle. The private key material stays in Keystore. */
internal class KeystoreSigner(private val key: PrivateKey) : CASigner {
    override fun sign(msg: ByteArray?): ByteArray? = try {
        Signature.getInstance("SHA256withECDSA").run {
            initSign(key)
            update(msg ?: return null)
            sign()
        }
    } catch (_: Exception) {
        null
    }
}

/** Android's current system roots, which is what a default-configured app trusts. */
internal fun systemRootsPem(store: KeyStore = KeyStore.getInstance("AndroidCAStore").apply { load(null) }): ByteArray {
    val out = StringBuilder()
    for (alias in store.aliases()) {
        if (!alias.startsWith("system:")) continue
        val cert = store.getCertificate(alias) as? X509Certificate ?: continue
        out.append(String(pem(cert.encoded), Charsets.US_ASCII))
    }
    return out.toString().toByteArray(Charsets.US_ASCII)
}

/**
 * Installs interception only when the user opted in and a current CA exists.
 * Never creates or replaces a CA here; Setup does that on request.
 */
internal fun enableInterception(
    enabled: Boolean,
    authority: CertificateAuthority,
    roots: () -> ByteArray = ::systemRootsPem,
    installed: (X509Certificate) -> Boolean,
    install: (ca: ByteArray, signer: CASigner, roots: ByteArray) -> Unit,
): Boolean {
    if (!enabled) return false
    val ready = authority.current() ?: return false
    if (!installed(ready.certificate)) return false
    return try {
        install(ready.certificate.encoded, KeystoreSigner(ready.privateKey), roots())
        true
    } catch (_: Exception) {
        false
    }
}

internal fun Engine.enableInterception(enabled: Boolean, authority: CertificateAuthority) =
    enableInterception(enabled, authority, installed = {
        when (certificatePresence(it)) {
            CertificatePresence.USER_STORE, CertificatePresence.SYSTEM_STORE, CertificatePresence.UNKNOWN_STORE -> true
            else -> false
        }
    }) { ca, signer, roots -> setInterception(ca, signer, roots) }
