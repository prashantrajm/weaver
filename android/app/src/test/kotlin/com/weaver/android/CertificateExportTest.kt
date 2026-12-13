package com.weaver.android

import com.weaver.data.CertificateAuthority
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Date
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class CertificateExportTest {
    @get:Rule val folder = TemporaryFolder()
    private val file get() = folder.root.resolve("public.der")
    private val writes = mutableListOf<Triple<String, String, ByteArray>>()
    private val downloads = DownloadsWriter { name, mime, bytes -> writes += Triple(name, mime, bytes); true }

    private fun parse(bytes: ByteArray) =
        CertificateFactory.getInstance("X.509").generateCertificate(bytes.inputStream()) as X509Certificate

    @Test fun refusesWithoutACurrentCertificateAndWritesNothing() = runBlocking {
        assertEquals(R.string.export_not_ready, exportCertificate(file, downloads))
        file.writeText("damaged")
        assertEquals(R.string.export_not_ready, exportCertificate(file, downloads))
        assertTrue(writes.isEmpty())
    }

    @Test fun refusesAnExpiredCertificate() = runBlocking {
        val keys = MemoryCaKeys()
        CertificateAuthority(file, keys, "Test") { Date(0) }.ensure()
        assertEquals(R.string.export_not_ready, exportCertificate(file, downloads))
        assertTrue(writes.isEmpty())
    }

    @Test fun savesOnlyThePublicCertificateAsPem() = runBlocking {
        CertificateAuthority(file, MemoryCaKeys(), "Test").ensure()
        assertEquals(R.string.export_done, exportCertificate(file, downloads))
        val (name, mime, bytes) = writes.single()
        assertEquals("Weaver-CA.crt", name)
        assertEquals("application/x-x509-ca-cert", mime)
        val text = bytes.toString(Charsets.US_ASCII)
        assertTrue(text.startsWith("-----BEGIN CERTIFICATE-----\n"))
        assertTrue(text.endsWith("-----END CERTIFICATE-----\n"))
        assertTrue(!text.contains("PRIVATE"))
        assertTrue(text.lines().all { it.length <= 64 })
        assertArrayEquals(file.readBytes(), parse(bytes).encoded)
    }

    @Test fun reportsWriterFailures() = runBlocking {
        CertificateAuthority(file, MemoryCaKeys(), "Test").ensure()
        assertEquals(R.string.export_failed, exportCertificate(file) { _, _, _ -> false })
        assertEquals(R.string.export_failed, exportCertificate(file) { _, _, _ -> error("Storage full") })
    }

    @Test fun guidanceFollowsTheManufacturer() {
        assertEquals(R.string.install_steps_samsung, installSteps("samsung"))
        assertEquals(R.string.install_steps_samsung, installSteps("Samsung"))
        assertEquals(R.string.install_steps_generic, installSteps("Google"))
    }
}
