package com.weaver.android

import com.weaver.data.CertificateAuthority
import java.net.InetAddress
import java.security.KeyStore
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class TrustSelfTestTest {
    @get:Rule val folder = TemporaryFolder()
    private val authority by lazy { CertificateAuthority(folder.root.resolve("public.der"), MemoryCaKeys(), "Test") }
    private val ca get() = CertificateFactory.getInstance("X.509")
        .generateCertificate(folder.root.resolve("public.der").inputStream()) as X509Certificate
    private val addresses = mutableListOf<String>()

    // The CA stands in for a leaf it issued: same issuer and a valid signature.
    private val pipeline = PipelineRunner { caDer, signer, _, address, host ->
        addresses += "$address $host"
        assertTrue(signer.sign("probe".toByteArray())!!.isNotEmpty())
        pem(caDer)
    }

    private fun check(
        trust: ChainTrust,
        run: PipelineRunner = pipeline,
        ip: InetAddress = InetAddress.getByAddress(byteArrayOf(192.toByte(), 0, 2, 1)),
    ) = runBlocking { runTrustSelfTest(authority, run, trust, "check.example", { ip }, { ByteArray(0) }) }

    @Test fun needsACurrentCaAndNeverCreatesOne() {
        assertEquals(TrustCheck.NOT_READY, check({ _, _ -> error("unreachable") }))
        assertTrue(addresses.isEmpty())
        assertTrue(!folder.root.resolve("public.der").exists())
    }

    @Test fun verifiedOnlyWhenAndroidTrustsThePathToWeaversCa() {
        authority.ensure()
        assertEquals(TrustCheck.VERIFIED, check({ chain, host ->
            assertEquals("check.example", host)
            chain
        }))
        assertEquals(listOf("192.0.2.1:443 check.example"), addresses)
        assertEquals(TrustCheck.NOT_TRUSTED, check({ _, _ -> throw CertificateException("untrusted") }))
        val other = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
            .apply { init(null as KeyStore?) }
            .trustManagers.filterIsInstance<X509TrustManager>().first().acceptedIssuers.first()
        assertEquals(TrustCheck.OTHER_ANCHOR, check({ _, _ -> listOf(other) }))
    }

    @Test fun pipelineFailuresAreNotTrustVerdicts() {
        authority.ensure()
        val trust = ChainTrust { chain, _ -> chain }
        assertEquals(TrustCheck.PIPELINE_FAILED, check(trust, { _, _, _, _, _ -> error("offline") }))
        assertEquals(TrustCheck.PIPELINE_FAILED, check(trust, { _, _, _, _, _ -> ByteArray(0) }))
        val stranger = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
            .apply { init(null as KeyStore?) }
            .trustManagers.filterIsInstance<X509TrustManager>().first().acceptedIssuers.first()
        assertEquals(TrustCheck.PIPELINE_FAILED, check(trust, { _, _, _, _, _ -> pem(stranger.encoded) }))
    }

    @Test fun lostCertificateDuringCheckCannotReportVerifiedOrRecreateIt() {
        authority.ensure()
        val file = folder.root.resolve("public.der")
        assertEquals(TrustCheck.NOT_READY, check({ chain, _ ->
            assertTrue(file.delete())
            chain
        }))
        assertTrue(!file.exists())
    }

    @Test fun ipv6AddressesAreBracketed() {
        authority.ensure()
        check({ chain, _ -> chain }, ip = InetAddress.getByName("2001:db8::1"))
        assertEquals("[2001:db8:0:0:0:0:0:1]:443 check.example", addresses.single())
        assertEquals(ca.subjectX500Principal, ca.issuerX500Principal)
    }
}
