package com.weaver.android

import android.content.ContentResolver
import android.content.ContentValues
import android.net.Uri
import android.provider.MediaStore
import androidx.annotation.StringRes
import com.weaver.data.LocalCertificate
import com.weaver.data.readLocalCertificate
import java.io.File
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal const val EXPORT_NAME = "Weaver-CA.crt"
private const val EXPORT_MIME = "application/x-x509-ca-cert"

/** Writes one public file to shared Downloads. Returns false when nothing was saved. */
internal fun interface DownloadsWriter {
    fun write(name: String, mime: String, bytes: ByteArray): Boolean
}

/** Returns a string resource. Only the public certificate is written; the private key stays in Android Keystore. */
internal suspend fun exportCertificate(file: File, downloads: DownloadsWriter): Int =
    withContext(Dispatchers.IO) {
        val local = readLocalCertificate(file)
        if (local !is LocalCertificate.Present || local.validity != LocalCertificate.Validity.CURRENT) {
            return@withContext R.string.export_not_ready
        }
        val saved = try {
            downloads.write(EXPORT_NAME, EXPORT_MIME, pem(local.certificate.encoded))
        } catch (_: Exception) {
            false
        }
        if (saved) R.string.export_done else R.string.export_failed
    }

internal fun pem(der: ByteArray): ByteArray {
    val body = Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(der)
    return "-----BEGIN CERTIFICATE-----\n$body\n-----END CERTIFICATE-----\n".toByteArray(Charsets.US_ASCII)
}

/** Replaces Weaver's earlier export in Downloads instead of adding numbered copies. */
internal class MediaStoreDownloads(private val resolver: ContentResolver) : DownloadsWriter {
    override fun write(name: String, mime: String, bytes: ByteArray): Boolean {
        val collection = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        // Without storage permissions the query only returns files this app created.
        val existing = resolver.query(
            collection, arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.DISPLAY_NAME} = ?", arrayOf(name), null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) Uri.withAppendedPath(collection, cursor.getLong(0).toString()) else null
        }
        val uri = existing ?: resolver.insert(
            collection,
            ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            },
        ) ?: return false
        try {
            resolver.openOutputStream(uri, "wt")?.use { it.write(bytes) } ?: return false
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
            return true
        } catch (e: Exception) {
            if (existing == null) resolver.delete(uri, null, null)
            throw e
        }
    }
}

/** Settings paths move between releases and OEM builds. Guidance names them as examples. */
@StringRes
internal fun installSteps(manufacturer: String): Int =
    if (manufacturer.equals("samsung", ignoreCase = true)) R.string.install_steps_samsung else R.string.install_steps_generic
