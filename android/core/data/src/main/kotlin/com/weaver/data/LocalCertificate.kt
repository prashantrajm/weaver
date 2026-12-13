package com.weaver.data

import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.NoSuchFileException
import java.security.cert.CertificateException
import java.security.cert.CertificateExpiredException
import java.security.cert.CertificateFactory
import java.security.cert.CertificateNotYetValidException
import java.security.cert.X509Certificate
import java.util.Date

/** Read-only diagnostics for the local public certificate, independent of Android trust. */
sealed interface LocalCertificate {
    data object Missing : LocalCertificate
    data object Unreadable : LocalCertificate
    data object Malformed : LocalCertificate

    // Retain the identity even when expired so a stale installation can still be identified.
    data class Present(val certificate: X509Certificate, val validity: Validity) : LocalCertificate

    enum class Validity { NOT_YET_VALID, CURRENT, EXPIRED }
}

private const val MAX_DER_BYTES = 64 * 1024

/** Blocking. Expect a single DER certificate in app-private storage. Never modify the file. */
fun readLocalCertificate(file: File, now: Date = Date()): LocalCertificate {
    val bytes = try {
        val path = file.toPath()
        if (Files.notExists(path)) return LocalCertificate.Missing
        if (!Files.isRegularFile(path)) return LocalCertificate.Unreadable
        Files.newByteChannel(path).use { channel ->
            val buffer = ByteBuffer.allocate(MAX_DER_BYTES + 1)
            while (buffer.hasRemaining() && channel.read(buffer) > 0) {
                // Stop at the limit even if the file grows during the read.
            }
            val size = buffer.position()
            if (size !in 1..MAX_DER_BYTES) return LocalCertificate.Malformed
            buffer.array().copyOf(size)
        }
    } catch (_: NoSuchFileException) {
        return LocalCertificate.Missing
    } catch (_: IOException) {
        return LocalCertificate.Unreadable
    } catch (_: SecurityException) {
        return LocalCertificate.Unreadable
    }

    return try {
        val cert = CertificateFactory.getInstance("X.509")
            .generateCertificate(bytes.inputStream()) as X509Certificate
        if (!bytes.contentEquals(cert.encoded)) return LocalCertificate.Malformed
        val validity = try {
            cert.checkValidity(now)
            LocalCertificate.Validity.CURRENT
        } catch (_: CertificateExpiredException) {
            LocalCertificate.Validity.EXPIRED
        } catch (_: CertificateNotYetValidException) {
            LocalCertificate.Validity.NOT_YET_VALID
        }
        LocalCertificate.Present(cert, validity)
    } catch (_: CertificateException) {
        LocalCertificate.Malformed
    }
}
