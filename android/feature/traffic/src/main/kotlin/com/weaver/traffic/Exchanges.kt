package com.weaver.traffic

import com.weaver.model.Exchange
import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.URI
import java.util.zip.GZIPInputStream
import java.util.zip.InflaterInputStream

data class ExchangeRow(
    val id: Long,
    val method: String,
    val url: String,
    val path: String,
    /** Null while the response has not arrived. */
    val status: Int?,
    val protocol: String,
    val requestHeaders: String,
    val responseHeaders: String?,
    val requestBytes: Long,
    val responseBytes: Long,
    val complete: Boolean,
    val startedAtMillis: Long = 0,
)

/** Path and query as sent, or the whole input when it is not a URL. */
fun urlPath(url: String): String = try {
    URI(url).let { uri -> (uri.rawPath?.ifEmpty { "/" } ?: "/") + (uri.rawQuery?.let { "?$it" } ?: "") }
} catch (_: Exception) {
    url
}

/** Lower-case host, or null when [url] has none. */
fun urlHost(url: String): String? = try {
    URI(url).host?.lowercase()?.removeSurrounding("[", "]")?.takeIf { it.isNotEmpty() }
} catch (_: Exception) {
    null
}

fun Exchange.toRow() = ExchangeRow(
    id, method, url, urlPath(url), status, protocol, requestHeaders.trimEnd(), responseHeaders?.trimEnd(),
    requestBytes, responseBytes, responseComplete, startedAtMillis,
)

sealed interface BodyPreview {
    data object Empty : BodyPreview
    /** [partial] is true when the stored or shown text is shorter than the body. */
    data class Text(val text: String, val partial: Boolean) : BodyPreview
    data class Binary(val size: Long) : BodyPreview
    data class Unsupported(val encoding: String) : BodyPreview
}

const val PREVIEW_CHARS = 64 * 1024
private const val MAX_DECODED = 4 * 1024 * 1024

/** "Name: value" lines as pairs, in order, including HTTP/2 pseudo-headers. Lines without a name are kept whole as the value. */
fun headerPairs(headers: String?): List<Pair<String, String>> = headers.orEmpty().lineSequence()
    .filter { it.isNotBlank() }
    .map { line ->
        // HTTP/2 pseudo-headers such as ":path" start with a colon.
        val colon = line.indexOf(':', if (line.startsWith(':')) 1 else 0)
        if (colon > 0) line.substring(0, colon).trim() to line.substring(colon + 1).trim() else "" to line.trim()
    }
    .toList()

/** Value of the last matching header in "Name: value" lines, case-insensitive. */
fun headerValue(headers: String?, name: String): String? = headers?.lineSequence()
    ?.mapNotNull { line ->
        val colon = line.indexOf(':')
        if (colon > 0 && line.substring(0, colon).trim().equals(name, ignoreCase = true)) line.substring(colon + 1).trim() else null
    }
    ?.lastOrNull()

/**
 * Bodies are stored as sent. A truncated compressed body still decodes up to
 * the stored prefix.
 */
fun bodyPreview(stored: ByteArray?, headers: String?, total: Long): BodyPreview {
    if (stored == null || stored.isEmpty()) return if (total > 0) BodyPreview.Binary(total) else BodyPreview.Empty
    var partial = stored.size < total
    val encoding = headerValue(headers, "Content-Encoding")?.lowercase()?.trim()
    val bytes = when (encoding) {
        null, "", "identity" -> stored
        "gzip", "x-gzip" -> inflate { GZIPInputStream(stored.inputStream()) }
        "deflate" -> inflate { InflaterInputStream(stored.inputStream()) }
        else -> return BodyPreview.Unsupported(encoding)
    } ?: return BodyPreview.Unsupported(encoding ?: "")
    if (bytes.size >= MAX_DECODED) partial = true
    if (bytes.any { it == 0.toByte() }) return BodyPreview.Binary(total)
    val text = bytes.toString(Charsets.UTF_8)
    val replaced = text.count { it == '�' }
    val controls = text.count { it < ' ' && it != '\n' && it != '\r' && it != '\t' }
    if ((replaced + controls) * 100 > text.length) return BodyPreview.Binary(total)
    return if (text.length > PREVIEW_CHARS) BodyPreview.Text(text.take(PREVIEW_CHARS), true)
    else BodyPreview.Text(text, partial)
}

/** Decodes as much as the stored prefix allows. Null when nothing decodes. */
private fun inflate(open: () -> InputStream): ByteArray? {
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(16 * 1024)
    try {
        open().use {
            while (out.size() < MAX_DECODED) {
                val n = it.read(buffer)
                if (n < 0) break
                out.write(buffer, 0, n)
            }
        }
    } catch (_: EOFException) {
        // Truncated capture: keep what decoded.
    } catch (_: IOException) {
        if (out.size() == 0) return null
    }
    return out.toByteArray()
}
