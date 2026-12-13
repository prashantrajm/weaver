package com.weaver.traffic

import com.weaver.model.Exchange
import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ExchangesTest {
    private fun gzip(text: String) = ByteArrayOutputStream().also { out ->
        GZIPOutputStream(out).use { it.write(text.toByteArray()) }
    }.toByteArray()

    @Test fun rowsShowPathAndQueryAndWaitForTheResponse() {
        val row = Exchange(1, 2, 3, "GET", "https://api.example/v1/items?page=2", "HTTP/2.0", "Accept: */*\n").toRow()
        assertEquals("/v1/items?page=2", row.path)
        assertEquals(null, row.status)
        assertEquals("Accept: */*", row.requestHeaders)
        assertEquals("/", Exchange(1, 2, 3, "GET", "http://plain.example", "HTTP/1.1", "").toRow().path)
        assertEquals("not a url", Exchange(1, 2, 3, "GET", "not a url", "HTTP/1.1", "").toRow().path)
    }

    @Test fun headerLookupIsCaseInsensitiveAndTakesTheLast() {
        val headers = "Content-Type: text/plain\ncontent-encoding: gzip\nX-Empty:\n"
        assertEquals("gzip", headerValue(headers, "Content-Encoding"))
        assertEquals("", headerValue(headers, "x-empty"))
        assertEquals(null, headerValue(headers, "Missing"))
        assertEquals(null, headerValue(null, "Missing"))
    }

    @Test fun textBodiesAreShownAndMarkedPartialWhenTruncated() {
        assertEquals(BodyPreview.Empty, bodyPreview(null, null, 0))
        assertEquals(BodyPreview.Text("{\"ok\":true}", false), bodyPreview("{\"ok\":true}".toByteArray(), null, 11))
        assertEquals(BodyPreview.Text("abc", true), bodyPreview("abc".toByteArray(), null, 10))
        val long = "x".repeat(PREVIEW_CHARS + 5)
        val preview = bodyPreview(long.toByteArray(), null, long.length.toLong()) as BodyPreview.Text
        assertEquals(PREVIEW_CHARS, preview.text.length)
        assertTrue(preview.partial)
    }

    @Test fun compressedBodiesDecodeEvenWhenCaptureWasCut() {
        val text = "hello ".repeat(5000)
        val packed = gzip(text)
        assertEquals(BodyPreview.Text(text, false), bodyPreview(packed, "Content-Encoding: gzip", packed.size.toLong()))
        val cut = bodyPreview(packed.copyOf(packed.size / 2), "Content-Encoding: gzip", packed.size.toLong()) as BodyPreview.Text
        assertTrue(cut.partial && cut.text.isNotEmpty() && text.startsWith(cut.text))
        assertEquals(BodyPreview.Unsupported("br"), bodyPreview(byteArrayOf(1, 2), "Content-Encoding: br", 2))
        assertEquals(BodyPreview.Unsupported("gzip"), bodyPreview("not gzip".toByteArray(), "Content-Encoding: gzip", 8))
    }

    @Test fun binaryBodiesReportTheirFullSize() {
        assertEquals(BodyPreview.Binary(4000), bodyPreview(byteArrayOf(0x89.toByte(), 'P'.code.toByte(), 0, 1), null, 4000))
        assertEquals(BodyPreview.Binary(4000), bodyPreview(null, null, 4000))
        assertEquals(BodyPreview.Binary(3), bodyPreview(byteArrayOf(0xff.toByte(), 0xfe.toByte(), 0x01), null, 3))
    }

    @Test fun headerPairsKeepOrderAndPseudoHeaders() {
        assertEquals(
            listOf(":path" to "/a?b=1", "Accept" to "*/*", "X-Empty" to "", "" to "folded"),
            headerPairs(":path: /a?b=1\nAccept: */*\n\nX-Empty:\nfolded\n"),
        )
        assertEquals(emptyList<Pair<String, String>>(), headerPairs(null))
    }

    @Test fun urlHostIsLowerCaseAndBracketFree() {
        assertEquals("api.example", urlHost("https://API.Example/x"))
        assertEquals("2001:db8::1", urlHost("https://[2001:db8::1]:8443/"))
        assertEquals(null, urlHost("not a url"))
    }
}
