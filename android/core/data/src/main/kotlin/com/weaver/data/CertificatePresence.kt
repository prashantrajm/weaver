package com.weaver.data

import java.security.KeyStore
import java.security.cert.X509Certificate

/** Store membership alone says nothing about an individual app's trust policy. */
enum class CertificatePresence {
    NO_LOCAL_CERTIFICATE, ABSENT, USER_STORE, SYSTEM_STORE, UNKNOWN_STORE, UNAVAILABLE,
}

/** Blocking. Call on an IO dispatcher with the public certificate from this installation. */
fun certificatePresence(local: X509Certificate?): CertificatePresence =
    inspectCertificate(local) { certificate ->
        val store = KeyStore.getInstance("AndroidCAStore").apply { load(null) }
        store.lookupCertificate(certificate)
    }

internal fun KeyStore.lookupCertificate(certificate: X509Certificate): Pair<String, ByteArray>? {
    val alias = getCertificateAlias(certificate) ?: return null
    return alias to checkNotNull(getCertificate(alias)).encoded
}

internal fun inspectCertificate(
    local: X509Certificate?,
    lookup: (X509Certificate) -> Pair<String, ByteArray>?,
): CertificatePresence {
    if (local == null) return CertificatePresence.NO_LOCAL_CERTIFICATE
    return try {
        val (alias, encoded) = lookup(local) ?: return CertificatePresence.ABSENT
        when {
            !local.encoded.contentEquals(encoded) -> CertificatePresence.ABSENT
            alias.startsWith("user:") -> CertificatePresence.USER_STORE
            alias.startsWith("system:") -> CertificatePresence.SYSTEM_STORE
            else -> CertificatePresence.UNKNOWN_STORE
        }
    } catch (_: Exception) {
        CertificatePresence.UNAVAILABLE
    }
}
