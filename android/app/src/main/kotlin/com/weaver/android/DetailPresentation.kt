package com.weaver.android

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.weaver.model.ConnectionLabel
import com.weaver.traffic.BodyPreview
import com.weaver.traffic.bodyPreview
import com.weaver.traffic.headerValue
import java.net.URLDecoder
import org.json.JSONArray
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser

internal enum class BodyMode(val title: String) { RAW("Raw"), PRETTY("Formatted"), HEX("Hex"), IMAGE("Image") }
internal data class BodyDetail(
    val raw: BodyPreview, val formatted: String?, val hex: String?, val bitmap: Bitmap?,
) {
    val modes = buildList {
        add(BodyMode.RAW)
        if (formatted != null) add(BodyMode.PRETTY)
        if (hex != null) add(BodyMode.HEX)
        if (bitmap != null) add(BodyMode.IMAGE)
    }
}

internal fun describeBody(bytes: ByteArray?, headers: String?, total: Long): BodyDetail {
    val raw = bodyPreview(bytes, headers, total)
    val type = headerValue(headers, "Content-Type").orEmpty().lowercase()
    val formatted = if (raw is BodyPreview.Text && !raw.partial) runCatching {
        when {
            "json" in type -> {
                val text = raw.text.trim()
                if (text.startsWith("[")) JSONArray(text).toString(2) else JSONObject(text).toString(2)
            }
            "xml" in type -> prettyXml(raw.text)
            "x-www-form-urlencoded" in type -> raw.text.split('&').joinToString("\n") {
                URLDecoder.decode(it.substringBefore('='), "UTF-8") + " = " +
                    URLDecoder.decode(it.substringAfter('=', ""), "UTF-8")
            }
            else -> null
        }
    }.getOrNull() else null
    val hex = bytes?.takeIf { it.isNotEmpty() }?.let {
        buildString {
            val digits = "0123456789abcdef"
            for (i in 0 until minOf(it.size, 4096)) {
                if (i > 0) append(if (i % 16 == 0) '\n' else ' ')
                val n = it[i].toInt() and 255
                append(digits[n shr 4]).append(digits[n and 15])
            }
            if (it.size > 4096 || it.size < total) append("\n…")
        }
    }
    val image = if (type.startsWith("image/") && bytes != null) runCatching {
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        val side = maxOf(opts.outWidth, opts.outHeight)
        require(side in 1..65536)
        while (side / opts.inSampleSize.coerceAtLeast(1) > 1024) opts.inSampleSize = opts.inSampleSize.coerceAtLeast(1) * 2
        opts.inJustDecodeBounds = false
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    }.getOrNull() else null
    return BodyDetail(raw, formatted, hex, image)
}

private fun prettyXml(text: String): String = buildString {
    require(!text.contains("<!DOCTYPE", true))
    val xml = android.util.Xml.newPullParser()
    xml.setInput(text.reader())
    while (xml.next() != XmlPullParser.END_DOCUMENT) {
        require(xml.depth <= 48 && length < 256 * 1024)
        val pad = "  ".repeat((xml.depth - 1).coerceAtLeast(0))
        when (xml.eventType) {
            XmlPullParser.START_TAG -> {
                append(pad).append('<').append(xml.name)
                for (i in 0 until xml.attributeCount) {
                    append(' ').append(xml.getAttributeName(i)).append("=\"")
                        .append(android.text.TextUtils.htmlEncode(xml.getAttributeValue(i))).append('"')
                }
                appendLine(">")
            }
            XmlPullParser.END_TAG -> appendLine("$pad</" + xml.name + ">")
            XmlPullParser.TEXT -> if (!xml.isWhitespace) appendLine("$pad  " + android.text.TextUtils.htmlEncode(xml.text))
        }
    }
}

internal fun ConnectionLabel.description() = when (this) {
    ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY -> "This app accepts only system certificates. Weaver left the connection encrypted."
    ConnectionLabel.LEARNED_PASSTHROUGH -> "An earlier trust check failed for this app or host. Review learned rules in the Rules tab."
    ConnectionLabel.PASSTHROUGH -> "Weaver forwarded this connection without reading its contents. Inspection may be off, excluded or unsupported."
    ConnectionLabel.QUIC_BLOCKED -> "UDP on port 443 was blocked to let the client retry over TCP."
    ConnectionLabel.HTTP -> "Cleartext HTTP. No TLS certificate was needed."
    ConnectionLabel.DECRYPTED -> "Weaver inspected this TLS connection. Requests appear below when available."
    ConnectionLabel.IN_PROGRESS -> "This connection has not been classified yet."
    else -> null // FailureDetail carries the more specific explanation.
}

internal fun headerLines(headers: String) = headers.trimEnd().ifEmpty { "—" }.lines()
