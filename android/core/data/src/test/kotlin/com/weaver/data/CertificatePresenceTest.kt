package com.weaver.data

import java.security.KeyStore
import java.security.KeyStoreException
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import org.junit.Assert.assertEquals
import org.junit.Test

class CertificatePresenceTest {
    // Use a public X.509 certificate already available in the JVM. No private key or network.
    private val certificate by lazy {
        TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
            .apply { init(null as KeyStore?) }
            .trustManagers.filterIsInstance<X509TrustManager>().first().acceptedIssuers.first()
    }

    @Test fun noLocalCertificateSkipsStoreAccess() {
        assertEquals(CertificatePresence.NO_LOCAL_CERTIFICATE, certificatePresence(null))
    }

    @Test fun tracksInstallAndRemovalInMemory() {
        val store = KeyStore.getInstance("JKS").apply { load(null) }
        fun presence() = inspectCertificate(certificate, store::lookupCertificate)
        assertEquals(CertificatePresence.ABSENT, presence())
        store.setCertificateEntry("user:abc", certificate)
        assertEquals(CertificatePresence.USER_STORE, presence())
        store.deleteEntry("user:abc")
        assertEquals(CertificatePresence.ABSENT, presence())
    }

    @Test fun exactCertificateDistinguishesStoreOrigins() {
        for ((alias, expected) in listOf(
            "user:abc" to CertificatePresence.USER_STORE,
            "system:abc" to CertificatePresence.SYSTEM_STORE,
            "vendor:abc" to CertificatePresence.UNKNOWN_STORE,
        )) {
            assertEquals(expected, inspectCertificate(certificate) { alias to it.encoded.copyOf() })
        }
    }

    @Test fun staleCertificateAtSameAliasDoesNotMatch() {
        val different = certificate.encoded.copyOf()
        different[different.lastIndex] = different.last().inc()
        assertEquals(CertificatePresence.ABSENT, inspectCertificate(certificate) { "user:abc" to different })
    }

    @Test fun absentAndInaccessibleAreDistinct() {
        assertEquals(CertificatePresence.ABSENT, inspectCertificate(certificate) { null })
        assertEquals(CertificatePresence.UNAVAILABLE, inspectCertificate(certificate) { throw KeyStoreException() })
        assertEquals(CertificatePresence.UNAVAILABLE, inspectCertificate(certificate) { throw SecurityException() })
    }
}
