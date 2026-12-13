package com.weaver.data

import java.security.KeyStore
import java.util.Date
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class LocalCertificateTest {
    @get:Rule val folder = TemporaryFolder()
    private val file get() = folder.root.resolve("public.der")
    private val certificate by lazy {
        TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
            .apply { init(null as KeyStore?) }
            .trustManagers.filterIsInstance<X509TrustManager>().first().acceptedIssuers.first()
    }

    @Test fun missingDoesNotCreateAFile() {
        assertEquals(LocalCertificate.Missing, readLocalCertificate(file))
        assertFalse(file.exists())
    }

    @Test fun inaccessiblePathIsNotMissing() {
        assertEquals(LocalCertificate.Unreadable, readLocalCertificate(folder.root))
    }

    @Test fun rejectsEmptyTruncatedOversizedAndMultipleCertificatesWithoutChangingThem() {
        val der = certificate.encoded
        for (bytes in listOf(byteArrayOf(), der.copyOf(12), ByteArray(65537), der + der, der + 0.toByte())) {
            file.writeBytes(bytes)
            assertEquals(LocalCertificate.Malformed, readLocalCertificate(file))
            assertArrayEquals(bytes, file.readBytes())
        }
    }

    @Test fun reportsValidityWithInclusiveBoundariesAndRetainsIdentity() {
        file.writeBytes(certificate.encoded)
        for ((date, validity) in listOf(
            Date(certificate.notBefore.time - 1) to LocalCertificate.Validity.NOT_YET_VALID,
            certificate.notBefore to LocalCertificate.Validity.CURRENT,
            certificate.notAfter to LocalCertificate.Validity.CURRENT,
            Date(certificate.notAfter.time + 1) to LocalCertificate.Validity.EXPIRED,
        )) {
            assertEquals(LocalCertificate.Present(certificate, validity), readLocalCertificate(file, date))
        }
        assertArrayEquals(certificate.encoded, file.readBytes())
    }
}
