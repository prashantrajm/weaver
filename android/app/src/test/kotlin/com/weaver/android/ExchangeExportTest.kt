package com.weaver.android

import com.weaver.model.Exchange
import com.weaver.data.ConnectionStore
import com.weaver.data.HistoryScope
import com.weaver.data.record
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.robolectric.RuntimeEnvironment
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.StringWriter

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ExchangeExportTest {
    private val sample = Exchange(1, 2, 10, "POST", "https://example.com/a?q=a+b&q=%26", "HTTP/2",
        "X-Test: one\nX-Test: two\nCookie: OMIT\nAuthorization: OMIT", 200, "Set-Cookie: OMIT", 3, 4, true, true)

    @Test fun searchAndPagedExportFollowDomainDeletion() = runBlocking {
        ConnectionStore.open(RuntimeEnvironment.getApplication()).use { store ->
            store.record(LIVE_SESSION) { writer ->
                writer.offer(sampleConnections.first())
                repeat(35) { writer.offer(sample.copy(id = it + 1L, requestHeaders = "X-Trace: result$it")) }
            }
            assertEquals(35, store.matches(LIVE_SESSION, "X-Trace result").first().size)
            suspend fun count(): Int {
                val output = StringWriter()
                store.exportHar(output)
                return JSONObject(output.toString()).getJSONObject("log").getJSONArray("entries").length()
            }
            assertEquals(35, count())
            store.clear(LIVE_SESSION, HistoryScope.Domain("news.example"))
            assertEquals(0, count())
            assertTrue(store.matches(LIVE_SESSION, "result").first().isEmpty())
        }
    }

    @Test fun archivePreservesDuplicatesAndMarksPartialBodies() {
        val output = StringWriter()
        HarWriter(output).apply {
            add(sample, "abc".toByteArray(), byteArrayOf(-1))
            add(sample.copy(responseHeaders = "Content-Encoding: gzip"), null, byteArrayOf(1))
            finish()
        }
        assertFalse(output.toString().contains("OMIT"))
        val log = JSONObject(output.toString()).getJSONObject("log")
        assertEquals("1.2", log.getString("version"))
        val entries = log.getJSONArray("entries")
        assertEquals(2, entries.length())
        val entry = entries.getJSONObject(0)
        val req = entry.getJSONObject("request")
        assertEquals(2, req.getJSONArray("headers").length())
        assertEquals("abc", req.getJSONObject("postData").getString("text"))
        assertEquals("a+b", req.getJSONArray("queryString").getJSONObject(0).getString("value"))
        assertEquals("&", req.getJSONArray("queryString").getJSONObject(1).getString("value"))
        assertTrue(entry.has("comment"))
        for (i in 0..1) assertEquals("base64", entries.getJSONObject(i).getJSONObject("response")
            .getJSONObject("content").getString("encoding"))
    }

    @Test fun copyQuotesTextAndRefusesPartialOrBinaryRequests() {
        val command = sample.curl("@'x".toByteArray())!!
        assertTrue(command.contains("--data-raw '@'\\''x'"))
        assertFalse(command.contains("OMIT"))
        assertNull(sample.curl(null))
        assertNull(sample.curl(byteArrayOf(0, 1, 2)))
        assertNull(sample.copy(requestComplete = false).curl("abc".toByteArray()))
    }
}
