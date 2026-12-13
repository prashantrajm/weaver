package com.weaver.android

import com.weaver.data.CertificateAuthority
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class DecryptionTest {
    @get:Rule val folder = TemporaryFolder()
    private val keys = MemoryCaKeys()
    private val authority by lazy { CertificateAuthority(folder.root.resolve("public.der"), keys, "Test") }
    private val installs = mutableListOf<ByteArray>()
    private fun enable(enabled: Boolean, roots: () -> ByteArray = { "roots".toByteArray() }) =
        enableInterception(enabled, authority, roots, installed = { true }) { ca, signer, _ ->
            installs += ca
            assertTrue(signer.sign("probe".toByteArray())!!.isNotEmpty())
        }

    @Test fun staysMetadataOnlyUntilOptedInWithACurrentCa() {
        assertFalse(enable(true))
        assertEquals(0, keys.created)
        authority.ensure()
        assertFalse(enable(false))
        assertTrue(installs.isEmpty())
        assertTrue(enable(true))
        assertArrayEquals(folder.root.resolve("public.der").readBytes(), installs.single())
        assertEquals(1, keys.created)
    }

    @Test fun neverReplacesAStaleCaWhileStarting() {
        authority.ensure()
        keys.pair = null
        assertFalse(enable(true))
        assertEquals(1, keys.created)
        assertTrue(installs.isEmpty())
    }

    @Test fun removedOrUnavailableInstalledCertificateKeepsMetadataOnly() {
        authority.ensure()
        var attempted = false
        assertFalse(enableInterception(true, authority, installed = { false }) { _, _, _ -> attempted = true })
        assertFalse(attempted)
        assertEquals(1, keys.created)
    }

    @Test fun installFailureLeavesCaptureMetadataOnly() {
        authority.ensure()
        assertFalse(enableInterception(true, authority, { ByteArray(0) }, installed = { true }) { _, _, _ -> error("bad roots") })
        assertFalse(enable(true) { error("store unavailable") })
    }

    @Test fun signerProducesVerifiableSignaturesAndFailsClosed() {
        val pair = KeyPairGenerator.getInstance("EC").apply { initialize(256) }.generateKeyPair()
        val signature = KeystoreSigner(pair.private).sign("tbs".toByteArray())
        val verifier = Signature.getInstance("SHA256withECDSA").apply { initVerify(pair.public); update("tbs".toByteArray()) }
        assertTrue(verifier.verify(signature))
        val rsa = KeyPairGenerator.getInstance("RSA").apply { initialize(1024) }.generateKeyPair()
        assertNull(KeystoreSigner(rsa.private).sign("tbs".toByteArray()))
        assertNull(KeystoreSigner(pair.private).sign(null))
    }

    @Test fun serverRootsIncludeOnlySystemCertificates() {
        authority.ensure()
        val ours = CertificateFactory.getInstance("X.509")
            .generateCertificate(folder.root.resolve("public.der").inputStream()) as X509Certificate
        val store = KeyStore.getInstance(KeyStore.getDefaultType()).apply { load(null) }
        store.setCertificateEntry("system:abc.0", ours)
        store.setCertificateEntry("user:def.0", ours)
        val pem = systemRootsPem(store)
        val parsed = CertificateFactory.getInstance("X.509").generateCertificates(pem.inputStream())
        assertEquals(1, parsed.size)
        val userOnly = KeyStore.getInstance(KeyStore.getDefaultType()).apply { load(null); setCertificateEntry("user:x", ours) }
        assertEquals(0, systemRootsPem(userOnly).size)
    }
}
