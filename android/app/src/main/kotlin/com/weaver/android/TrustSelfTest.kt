package com.weaver.android

import android.net.http.X509TrustManagerExtensions
import bridge.CASigner
import com.weaver.data.CertificateAuthority
import java.net.Inet6Address
import java.net.InetAddress
import java.security.KeyStore
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal enum class TrustCheck { VERIFIED, NOT_TRUSTED, OTHER_ANCHOR, PIPELINE_FAILED, NOT_READY }

/** Runs one request through the engine's decryption pipeline and returns the PEM chain presented. */
internal fun interface PipelineRunner {
    fun run(ca: ByteArray, signer: CASigner, roots: ByteArray, address: String, host: String): ByteArray
}

/** Returns the chain Android trusts, or throws CertificateException. */
internal fun interface ChainTrust {
    fun trusted(chain: List<X509Certificate>, host: String): List<X509Certificate>
}

/** Weaver's network security config trusts user CAs, like a debug build that opts in. */
internal object PlatformChainTrust : ChainTrust {
    override fun trusted(chain: List<X509Certificate>, host: String): List<X509Certificate> {
        val manager = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
            .apply { init(null as KeyStore?) }
            .trustManagers.filterIsInstance<X509TrustManager>().first()
        return X509TrustManagerExtensions(manager).checkServerTrusted(chain.toTypedArray(), "ECDHE_ECDSA", host)
    }
}

internal const val SELF_TEST_HOST = "www.google.com"

/**
 * Store presence is not trust. This check proves the whole path: Keystore
 * signing, server validation, an HTTP exchange, and Android's own verdict on
 * the chain Weaver presented. It does not route through the VPN.
 */
internal suspend fun runTrustSelfTest(
    authority: CertificateAuthority,
    pipeline: PipelineRunner,
    trust: ChainTrust,
    host: String = SELF_TEST_HOST,
    resolve: (String) -> InetAddress = InetAddress::getByName,
    roots: () -> ByteArray = ::systemRootsPem,
): TrustCheck = withContext(Dispatchers.IO) {
    val ready = authority.current() ?: return@withContext TrustCheck.NOT_READY
    val ca = ready.certificate
    val chain = try {
        val ip = resolve(host)
        val address = if (ip is Inet6Address) "[${ip.hostAddress}]:443" else "${ip.hostAddress}:443"
        val pem = pipeline.run(ca.encoded, KeystoreSigner(ready.privateKey), roots(), address, host)
        CertificateFactory.getInstance("X.509").generateCertificates(pem.inputStream()).map { it as X509Certificate }
    } catch (_: Exception) {
        return@withContext TrustCheck.PIPELINE_FAILED
    }
    val leaf = chain.firstOrNull() ?: return@withContext TrustCheck.PIPELINE_FAILED
    val issuedByWeaver = leaf.issuerX500Principal == ca.subjectX500Principal &&
        runCatching { leaf.verify(ca.publicKey) }.isSuccess
    if (!issuedByWeaver) return@withContext TrustCheck.PIPELINE_FAILED
    try {
        val path = trust.trusted(chain, host)
        when {
            authority.current()?.certificate != ca -> TrustCheck.NOT_READY
            path.lastOrNull()?.encoded?.contentEquals(ca.encoded) == true -> TrustCheck.VERIFIED
            else -> TrustCheck.OTHER_ANCHOR
        }
    } catch (_: CertificateException) {
        TrustCheck.NOT_TRUSTED
    } catch (_: IllegalArgumentException) {
        TrustCheck.NOT_TRUSTED
    } catch (_: RuntimeException) {
        TrustCheck.PIPELINE_FAILED
    }
}

internal fun TrustCheck.message() = when (this) {
    TrustCheck.VERIFIED -> R.string.trust_verified
    TrustCheck.NOT_TRUSTED -> R.string.trust_not_trusted
    TrustCheck.OTHER_ANCHOR -> R.string.trust_other_anchor
    TrustCheck.PIPELINE_FAILED -> R.string.trust_pipeline_failed
    TrustCheck.NOT_READY -> R.string.trust_not_ready
}
