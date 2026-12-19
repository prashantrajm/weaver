package com.weaver.android

import com.weaver.model.Exchange
import com.weaver.traffic.headerValue
import org.json.JSONArray
import org.json.JSONObject
import java.io.Writer
import java.net.URI
import java.net.URLDecoder
import java.time.Instant
import java.util.Base64

private val privateHeaders = setOf("authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key")

private fun headers(text: String?) = text.orEmpty().lineSequence().mapNotNull {
    val name = it.substringBefore(':', "").trim()
    if (name.isEmpty() || name.lowercase() in privateHeaders) null else name to it.substringAfter(':').trim()
}.toList()

private fun List<Pair<String, String>>.fields() = JSONArray().also { array ->
    for ((key, value) in this) array.put(JSONObject().put("name", key).put("value", value))
}

private fun decode(value: String) = URLDecoder.decode(value.replace("+", "%2B"), "UTF-8")
private fun URI?.parameters() = this?.rawQuery?.takeIf { it.isNotEmpty() }?.split('&')?.map {
    decode(it.substringBefore('=')) to decode(it.substringAfter('=', ""))
}.orEmpty().fields()

private fun String.quoteShell() = "'" + replace("'", "'\\''") + "'"

/** A copyable command for complete, textual requests. Never execute the command in the app. */
internal fun Exchange.curl(body: ByteArray?): String? {
    val uri = runCatching { URI(url) }.getOrNull() ?: return null
    if (uri.scheme !in listOf("http", "https") || uri.host == null || uri.userInfo != null) return null
    if (!requestComplete || requestBytes != (body?.size ?: 0).toLong()) return null
    val text = body?.let { runCatching { it.decodeToString(throwOnInvalidSequence = true) }.getOrNull() ?: return null }
    if (text?.contains('\u0000') == true) return null
    return buildString {
        append("curl --globoff --request ").append(method.quoteShell())
        for ((key, value) in headers(requestHeaders)) {
            if (key.lowercase() in setOf("content-length", "transfer-encoding", "connection", "host")) continue
            append(" --header ").append("$key: $value".quoteShell())
        }
        if (!text.isNullOrEmpty()) append(" --data-raw ").append(text.quoteShell())
        append(" --url ").append(url.quoteShell())
    }
}

internal suspend fun com.weaver.data.ConnectionStore.exportHar(output: Writer) {
    val har = HarWriter(output)
    forEachExchange(LIVE_SESSION) { e ->
        har.add(e, bodies.read(LIVE_SESSION, e.id, false), bodies.read(LIVE_SESSION, e.id, true))
    }
    har.finish()
}

internal class HarWriter(private val output: Writer) {
    private var first = true
    init {
        output.write("""{"log":{"version":"1.2","creator":{"name":"Weaver","version":"${BuildConfig.VERSION_NAME}"},"entries":[""")
    }

    fun add(e: Exchange, request: ByteArray?, response: ByteArray?) {
        val uri = runCatching { URI(e.url) }.getOrNull()
        val req = JSONObject().put("method", e.method).put("url", e.url).put("httpVersion", e.protocol)
            .put("headers", headers(e.requestHeaders).fields()).put("queryString", uri.parameters())
            .put("headersSize", -1).put("bodySize", e.requestBytes)
        if (request != null && request.isNotEmpty()) {
            val post = JSONObject().put("mimeType", headerValue(e.requestHeaders, "Content-Type") ?: "application/octet-stream")
            val text = runCatching { request.decodeToString(throwOnInvalidSequence = true) }.getOrNull()
            post.put("text", text ?: "")
            if (text == null) post.put("comment", "Binary request omitted")
            req.put("postData", post)
        }
        val content = JSONObject().put("size", e.responseBytes)
            .put("mimeType", headerValue(e.responseHeaders, "Content-Type") ?: "application/octet-stream")
        val bytes = response ?: byteArrayOf()
        val text = runCatching { bytes.decodeToString(throwOnInvalidSequence = true) }.getOrNull()
        if (text == null || headerValue(e.responseHeaders, "Content-Encoding") != null) {
            content.put("encoding", "base64").put("text", Base64.getEncoder().encodeToString(bytes))
        } else content.put("text", text)
        val res = JSONObject().put("status", e.status ?: 0).put("statusText", "").put("httpVersion", e.protocol)
            .put("headers", headers(e.responseHeaders).fields()).put("content", content)
            .put("redirectURL", headerValue(e.responseHeaders, "Location") ?: "")
            .put("headersSize", -1).put("bodySize", e.responseBytes)
        val entry = JSONObject().put("startedDateTime", Instant.ofEpochMilli(e.startedAtMillis).toString())
            .put("time", 0).put("request", req).put("response", res).put("cache", JSONObject())
            .put("timings", JSONObject().put("send", 0).put("wait", 0).put("receive", 0))
            .put("serverIPAddress", uri?.host.orEmpty())
        if (!e.requestComplete || !e.responseComplete || (request?.size ?: 0).toLong() < e.requestBytes ||
            bytes.size.toLong() < e.responseBytes) entry.put("comment", "Incomplete capture")
        if (!first) output.write(",")
        output.write(entry.toString())
        first = false
    }

    fun finish() {
        output.write("]}}")
        output.flush()
    }
}

internal class ExportActions(private val context: android.content.Context) {
    private val store get() = (context.applicationContext as WeaverApplication).container.store

    suspend fun copyRequest(id: Long, share: Boolean) {
        val command = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            store.exchange(LIVE_SESSION, id)?.curl(store.bodies.read(LIVE_SESSION, id, false))
        }
        if (command == null || command.toByteArray().size > 250_000) {
            android.widget.Toast.makeText(context, "Request unavailable, incomplete, binary or too large to copy.",
                android.widget.Toast.LENGTH_LONG).show()
        } else if (share) {
            val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(android.content.Intent.EXTRA_TEXT, command)
            }
            context.startActivity(android.content.Intent.createChooser(intent, "Share request"))
        } else {
            val clip = android.content.ClipData.newPlainText("Request", command)
            clip.description.extras = android.os.PersistableBundle().apply {
                putBoolean("android.content.extra.IS_SENSITIVE", true)
            }
            context.getSystemService(android.content.ClipboardManager::class.java).setPrimaryClip(clip)
        }
    }
}
