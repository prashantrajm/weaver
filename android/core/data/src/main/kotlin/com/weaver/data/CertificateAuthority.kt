package com.weaver.data

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.io.FileOutputStream
import java.math.BigInteger
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.TimeUnit
import org.bouncycastle.asn1.x500.X500NameBuilder
import org.bouncycastle.asn1.x500.style.BCStyle
import org.bouncycastle.asn1.x509.BasicConstraints
import org.bouncycastle.asn1.x509.Extension
import org.bouncycastle.asn1.x509.KeyUsage
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509ExtensionUtils
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder

/** Holds the CA signing key. Implementations must never export the private key. */
interface CaKeyStore {
    /** Null when no key exists. Throws when the store cannot be read. */
    fun load(): KeyPair?
    fun create(): KeyPair
    fun delete()
}

/** EC P-256 signing key in AndroidKeyStore. A reinstall or data clear removes it. */
class AndroidCaKeyStore(private val alias: String = "weaver-ca") : CaKeyStore {
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    override fun load(): KeyPair? {
        val entry = store().getEntry(alias, null) as? KeyStore.PrivateKeyEntry ?: return null
        return KeyPair(entry.certificate.publicKey, entry.privateKey)
    }

    override fun create(): KeyPair = KeyPairGenerator
        .getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
        .apply {
            initialize(
                KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .build(),
            )
        }
        .generateKeyPair()

    override fun delete() = store().deleteEntry(alias)
}

/** What [CertificateAuthority.ensure] will do, decided without changing anything. */
sealed interface CaPlan {
    data object Create : CaPlan
    data object Reuse : CaPlan
    data class Replace(val reason: Reason) : CaPlan
    /** Replacing would discard a possibly good CA, so nothing happens until the cause is fixed. */
    data class Blocked(val reason: BlockedReason) : CaPlan

    enum class Reason { MISSING_KEY, MISSING_CERTIFICATE, DAMAGED_CERTIFICATE, KEY_MISMATCH, EXPIRED }
    enum class BlockedReason { KEYSTORE_UNAVAILABLE, STORAGE_UNAVAILABLE, UNREADABLE_CERTIFICATE, CLOCK_BEFORE_VALIDITY }
}

sealed interface CaResult {
    /** [privateKey] is a handle for signing leaves. With AndroidKeyStore it cannot be exported. */
    data class Ready(val certificate: X509Certificate, val privateKey: PrivateKey, val plan: CaPlan) : CaResult
    data class Failed(val plan: CaPlan) : CaResult
}

/**
 * Per-install CA: one key in [keys] and its public certificate in [file].
 * A stale, mismatched or expired pair is replaced as a whole. An already
 * installed certificate then stops matching, and Setup reports it as absent.
 */
class CertificateAuthority(
    private val file: File,
    private val keys: CaKeyStore,
    private val subject: String,
    private val clock: () -> Date = ::Date,
) {
    /** Blocking and read-only. */
    @Synchronized
    fun inspect(): CaPlan = inspect(clock()).first

    /** Take a read-only snapshot for capture or trust checks. Never repair a changed pair. */
    @Synchronized
    fun current(): CaResult.Ready? {
        val (plan, existing) = inspect(clock())
        return existing?.let { (pair, certificate) -> CaResult.Ready(certificate, pair.private, plan) }
    }

    /** Blocking. Creates or replaces the CA when [inspect] says so. */
    @Synchronized
    fun ensure(): CaResult {
        val now = clock()
        val (plan, existing) = inspect(now)
        return when (plan) {
            is CaPlan.Blocked -> CaResult.Failed(plan)
            CaPlan.Reuse -> CaResult.Ready(existing!!.second, existing.first.private, plan)
            CaPlan.Create, is CaPlan.Replace -> {
                val (pair, certificate) = try {
                    keys.delete()
                    val pair = keys.create()
                    pair to issue(pair, now)
                } catch (_: Exception) {
                    return CaResult.Failed(CaPlan.Blocked(CaPlan.BlockedReason.KEYSTORE_UNAVAILABLE))
                }
                try {
                    writeAtomically(certificate.encoded)
                } catch (_: Exception) {
                    // The orphaned key is replaced on the next attempt.
                    return CaResult.Failed(CaPlan.Blocked(CaPlan.BlockedReason.STORAGE_UNAVAILABLE))
                }
                CaResult.Ready(certificate, pair.private, plan)
            }
        }
    }

    private fun inspect(now: Date): Pair<CaPlan, Pair<KeyPair, X509Certificate>?> {
        val key = try {
            keys.load()
        } catch (_: Exception) {
            return CaPlan.Blocked(CaPlan.BlockedReason.KEYSTORE_UNAVAILABLE) to null
        }
        val local = readLocalCertificate(file, now)
        val plan = when (local) {
            LocalCertificate.Unreadable -> CaPlan.Blocked(CaPlan.BlockedReason.UNREADABLE_CERTIFICATE)
            LocalCertificate.Missing ->
                if (key == null) CaPlan.Create else CaPlan.Replace(CaPlan.Reason.MISSING_CERTIFICATE)
            LocalCertificate.Malformed -> CaPlan.Replace(CaPlan.Reason.DAMAGED_CERTIFICATE)
            is LocalCertificate.Present -> when {
                key == null -> CaPlan.Replace(CaPlan.Reason.MISSING_KEY)
                !key.public.encoded.contentEquals(local.certificate.publicKey.encoded) ->
                    CaPlan.Replace(CaPlan.Reason.KEY_MISMATCH)
                local.validity == LocalCertificate.Validity.EXPIRED -> CaPlan.Replace(CaPlan.Reason.EXPIRED)
                local.validity == LocalCertificate.Validity.NOT_YET_VALID ->
                    CaPlan.Blocked(CaPlan.BlockedReason.CLOCK_BEFORE_VALIDITY)
                else -> return CaPlan.Reuse to (key to local.certificate)
            }
        }
        return plan to null
    }

    private fun issue(pair: KeyPair, now: Date): X509Certificate {
        val day = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply { timeZone = TimeZone.getTimeZone("UTC") }
        val name = X500NameBuilder(BCStyle.INSTANCE)
            .addRDN(BCStyle.CN, "Weaver CA — $subject — ${day.format(now)}")
            .addRDN(BCStyle.O, "Weaver (this device only)")
            .build()
        val serial = BigInteger(127, SecureRandom()).setBit(126)
        val notBefore = Date(now.time - TimeUnit.HOURS.toMillis(1))
        val notAfter = Date(now.time + TimeUnit.DAYS.toMillis(VALID_DAYS))
        val extensions = JcaX509ExtensionUtils()
        val holder = JcaX509v3CertificateBuilder(name, serial, notBefore, notAfter, name, pair.public)
            .addExtension(Extension.basicConstraints, true, BasicConstraints(0))
            .addExtension(Extension.keyUsage, true, KeyUsage(KeyUsage.keyCertSign or KeyUsage.cRLSign))
            .addExtension(Extension.subjectKeyIdentifier, false, extensions.createSubjectKeyIdentifier(pair.public))
            // Default JCA lookup lets AndroidKeyStore sign with its own handle. No provider is installed.
            .build(JcaContentSignerBuilder("SHA256withECDSA").build(pair.private))
        return JcaX509CertificateConverter().getCertificate(holder)
    }

    private fun writeAtomically(bytes: ByteArray) {
        val dir = checkNotNull(file.parentFile)
        dir.mkdirs()
        val temp = File.createTempFile("public", ".tmp", dir)
        try {
            FileOutputStream(temp).use { out ->
                out.write(bytes)
                out.fd.sync()
            }
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } finally {
            temp.delete()
        }
    }

    companion object {
        const val VALID_DAYS = 3650L
    }
}
