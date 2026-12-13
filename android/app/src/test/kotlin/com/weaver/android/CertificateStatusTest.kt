package com.weaver.android

import com.weaver.data.CertificatePresence
import com.weaver.data.LocalCertificate
import java.security.KeyStore
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class CertificateStatusTest {
    @Test fun noStoreLookupWithoutAReadableCertificate() {
        for ((local, message) in listOf(
            LocalCertificate.Missing to R.string.cert_missing,
            LocalCertificate.Malformed to R.string.cert_malformed,
            LocalCertificate.Unreadable to R.string.cert_unreadable,
        )) {
            assertEquals(CertificateStatus(message), certificateStatus(local) { error("Unexpected lookup") })
        }
    }

    @Test fun datesAndMembershipAreIndependent() {
        val publicCert = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
            .apply { init(null as KeyStore?) }
            .trustManagers.filterIsInstance<X509TrustManager>().first().acceptedIssuers.first()
        for ((validity, message) in listOf(
            LocalCertificate.Validity.CURRENT to R.string.cert_current,
            LocalCertificate.Validity.EXPIRED to R.string.cert_expired,
            LocalCertificate.Validity.NOT_YET_VALID to R.string.cert_future,
        )) {
            val local = LocalCertificate.Present(publicCert, validity)
            for ((presence, store) in listOf(
                CertificatePresence.USER_STORE to R.string.cert_user,
                CertificatePresence.SYSTEM_STORE to R.string.cert_system,
                CertificatePresence.UNKNOWN_STORE to R.string.cert_unknown,
                CertificatePresence.UNAVAILABLE to R.string.cert_unavailable,
                CertificatePresence.ABSENT to R.string.cert_absent,
            )) {
                val status = certificateStatus(local) {
                    assertSame(publicCert, it)
                    presence
                }
                assertEquals(CertificateStatus(message, store), status)
            }
        }
    }
}
