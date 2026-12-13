package com.weaver.data

import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Date
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Software keys stand in for AndroidKeyStore, which the JVM cannot provide. */
private class MemoryKeys : CaKeyStore {
    var pair: KeyPair? = null
    var created = 0
    var failing = false

    override fun load(): KeyPair? = if (failing) error("Keystore offline") else pair
    override fun create(): KeyPair {
        if (failing) error("Keystore offline")
        created++
        return KeyPairGenerator.getInstance("EC")
            .apply { initialize(ECGenParameterSpec("secp256r1")) }
            .generateKeyPair().also { pair = it }
    }
    override fun delete() { pair = null }
}

class CertificateAuthorityTest {
    @get:Rule val folder = TemporaryFolder()
    private val file get() = folder.root.resolve("no_backup/public.der")
    private val keys = MemoryKeys()
    private var now = Date(1_797_175_762_956)
    private val ca by lazy { CertificateAuthority(file, keys, "SM-S938B") { now } }

    private fun ready(expected: CaPlan): CaResult.Ready {
        assertEquals(expected, ca.inspect())
        val result = ca.ensure()
        assertTrue("$result", result is CaResult.Ready)
        return (result as CaResult.Ready).also { assertEquals(expected, it.plan) }
    }

    private fun assertUnchanged(expected: CaPlan, bytes: ByteArray?, pair: KeyPair?) {
        assertEquals(expected, ca.inspect())
        assertEquals(CaResult.Failed(expected), ca.ensure())
        if (bytes == null) assertFalse(file.isFile) else assertArrayEquals(bytes, file.readBytes())
        assertEquals(pair, keys.pair)
    }

    @Test fun createsASelfSignedCaWhoseFileMatchesTheKey() {
        val result = ready(CaPlan.Create)
        val cert = result.certificate
        cert.verify(cert.publicKey)
        assertEquals(cert.subjectX500Principal, cert.issuerX500Principal)
        assertTrue(cert.subjectX500Principal.name, cert.subjectX500Principal.name.contains("Weaver CA — SM-S938B — 2026-12-13"))
        assertEquals(0, cert.basicConstraints)
        assertTrue(cert.criticalExtensionOIDs.containsAll(listOf("2.5.29.19", "2.5.29.15")))
        assertTrue(cert.keyUsage[5] && cert.keyUsage[6])
        assertFalse(cert.keyUsage[0])
        assertTrue(cert.serialNumber.signum() > 0)
        assertEquals("SHA256withECDSA", cert.sigAlgName)
        assertTrue(cert.notBefore.before(now))
        // X.509 stores whole seconds.
        assertEquals((now.time + TimeUnit.DAYS.toMillis(CertificateAuthority.VALID_DAYS)) / 1000, cert.notAfter.time / 1000)
        assertArrayEquals(keys.pair!!.public.encoded, cert.publicKey.encoded)
        assertEquals(keys.pair!!.private, result.privateKey)

        val local = readLocalCertificate(file, now) as LocalCertificate.Present
        assertEquals(LocalCertificate.Validity.CURRENT, local.validity)
        assertArrayEquals(cert.encoded, local.certificate.encoded)
        assertEquals(listOf("public.der"), file.parentFile!!.list()!!.toList())
    }

    @Test fun reusesAMatchingCurrentPairWithoutRewriting() {
        val first = ready(CaPlan.Create).certificate
        val modified = file.lastModified()
        now = Date(now.time + TimeUnit.DAYS.toMillis(365))
        val second = ready(CaPlan.Reuse)
        assertArrayEquals(first.encoded, second.certificate.encoded)
        assertEquals(1, keys.created)
        assertEquals(modified, file.lastModified())
    }

    @Test fun replacesStaleOrDamagedStateWithANewKeyAndCertificate() {
        val other = KeyPairGenerator.getInstance("EC").apply { initialize(256) }.generateKeyPair()
        val cases = listOf<Pair<CaPlan.Reason, (X509Certificate) -> Unit>>(
            CaPlan.Reason.MISSING_CERTIFICATE to { _ -> file.delete() },
            CaPlan.Reason.MISSING_KEY to { _ -> keys.pair = null },
            CaPlan.Reason.DAMAGED_CERTIFICATE to { cert -> file.writeBytes(cert.encoded.copyOf(40)) },
            CaPlan.Reason.KEY_MISMATCH to { _ -> keys.pair = other },
        )
        for ((reason, damage) in cases) {
            val before = ready(if (keys.created == 0) CaPlan.Create else CaPlan.Reuse)
            damage(before.certificate)
            val after = ready(CaPlan.Replace(reason))
            assertNotEquals(before.certificate.serialNumber, after.certificate.serialNumber)
            assertArrayEquals(keys.pair!!.public.encoded, after.certificate.publicKey.encoded)
            assertArrayEquals(after.certificate.encoded, file.readBytes())
            assertEquals(CaPlan.Reuse, ca.inspect())
        }
        assertEquals(5, keys.created)
    }

    @Test fun replacesAnExpiredCa() {
        val first = ready(CaPlan.Create).certificate
        now = Date(first.notAfter.time + 1)
        val second = ready(CaPlan.Replace(CaPlan.Reason.EXPIRED)).certificate
        assertTrue(second.notBefore.before(now) && second.notAfter.after(now))
    }

    @Test fun validityBoundariesAreInclusive() {
        val first = ready(CaPlan.Create).certificate
        now = first.notAfter
        assertEquals(CaPlan.Reuse, ca.inspect())
        now = first.notBefore
        assertEquals(CaPlan.Reuse, ca.inspect())
    }

    @Test fun aClockBeforeValidityDoesNotDiscardTheCa() {
        val first = ready(CaPlan.Create).certificate
        val pair = keys.pair
        now = Date(first.notBefore.time - 1)
        assertUnchanged(CaPlan.Blocked(CaPlan.BlockedReason.CLOCK_BEFORE_VALIDITY), first.encoded, pair)
    }

    @Test fun anUnreadableFileIsNotTreatedAsMissing() {
        file.mkdirs()
        assertUnchanged(CaPlan.Blocked(CaPlan.BlockedReason.UNREADABLE_CERTIFICATE), null, null)
        assertTrue(file.isDirectory)
        assertEquals(0, keys.created)
    }

    @Test fun keystoreFailureLeavesFilesAlone() {
        val first = ready(CaPlan.Create).certificate
        val pair = keys.pair
        keys.failing = true
        assertUnchanged(CaPlan.Blocked(CaPlan.BlockedReason.KEYSTORE_UNAVAILABLE), first.encoded, pair)
    }

    @Test fun storageFailureReportsSeparatelyAndRecovers() {
        val dir = folder.root.resolve("no_backup").apply { mkdirs(); setWritable(false) }
        assertEquals(CaResult.Failed(CaPlan.Blocked(CaPlan.BlockedReason.STORAGE_UNAVAILABLE)), ca.ensure())
        assertEquals(1, keys.created)
        assertEquals(0, dir.list()!!.size)
        dir.setWritable(true)
        ready(CaPlan.Replace(CaPlan.Reason.MISSING_CERTIFICATE))
        assertEquals(2, keys.created)
    }

    @Test fun inspectNeverCreatesState() {
        repeat(3) { assertEquals(CaPlan.Create, ca.inspect()) }
        assertFalse(folder.root.resolve("no_backup").exists())
        assertEquals(null, keys.pair)
        assertEquals(0, keys.created)
    }
}
