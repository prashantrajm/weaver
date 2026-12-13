package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.Endpoint
import com.weaver.model.Exchange
import com.weaver.model.Transport
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ExchangeStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private fun open() = ConnectionStore.open(RuntimeEnvironment.getApplication())

    private val request = Exchange(1, 10, 100, "GET", "https://api.example/a", "HTTP/2.0", "Accept: */*\n")

    @Test fun backfillsVersionTwoAndKeepsIndexLive() = runBlocking {
        val schema = java.io.File("schemas/com.weaver.data.CaptureDatabase/2.json")
            .bufferedReader().use { org.json.JSONObject(it.readText()) }.getJSONObject("database")
        val app = RuntimeEnvironment.getApplication()
        app.openOrCreateDatabase("connections.db", 0, null).use { db ->
            val tables = schema.getJSONArray("entities")
            for (i in 0 until tables.length()) {
                val table = tables.getJSONObject(i)
                fun create(item: org.json.JSONObject) {
                    db.execSQL(item.getString("createSql").replace("\${TABLE_NAME}", table.getString("tableName")))
                }
                create(table)
                val indices = table.getJSONArray("indices")
                for (j in 0 until indices.length()) create(indices.getJSONObject(j))
            }
            db.execSQL("""INSERT INTO exchanges VALUES
                ('s',10,1,100,'GET','https://api.example/a','HTTP/2.0','Accept: */*',NULL,NULL,0,0,0,0)""")
            db.version = 2
        }
        open().use { store ->
            assertEquals(10L, store.search("s", "api.example Acc").first().single().id)
            store.writeExchanges("s", listOf(request.copy(responseHeaders = "Content-Type: application/json")))
            assertEquals(10L, store.search("s", "content-type JSON").first().single().id)
        }
    }

    @Test fun searchIsLiteralScopedAndTracksUpdatesAndDeletes() = runBlocking {
        open().use { store ->
            for (session in listOf("s", "other")) store.writeExchanges(session, listOf(request))
            assertEquals(listOf(request), store.search("s", "https://api.example").first())
            assertTrue(store.search("s", "api OR missing").first().isEmpty())
            assertTrue(store.search("s", "* -() \"").first().isEmpty())
            store.writeExchanges("s", listOf(request.copy(requestHeaders = "Language: français")))
            assertTrue(store.search("s", "Accept").first().isEmpty())
            assertEquals(1, store.search("s", "franç").first().size)
            store.clear("s")
            assertTrue(store.search("s", "api").first().isEmpty())
            assertEquals(listOf(request), store.search("other", "api").first())
        }
    }

    @Test fun latestExchangeSnapshotsPersistPerConnection() = runBlocking {
        val done = request.copy(status = 200, responseHeaders = "Content-Type: text/plain\n", responseBytes = 5,
            requestComplete = true, responseComplete = true)
        open().use { store ->
            store.record("s") { writer ->
                writer.offer(Connection(1, Transport.TCP, Endpoint("10.0.0.2", 1), Endpoint("192.0.2.1", 443), 1))
                writer.offer(request)
                writer.offer(request.copy(id = 11, connectionId = 2))
                writer.offer(done)
            }
        }
        open().use { store ->
            assertEquals(listOf(done), store.observeExchanges("s", 1).first())
            assertEquals(listOf(11L), store.observeExchanges("s", 2).first().map { it.id })
            assertTrue(store.observeExchanges("other", 1).first().isEmpty())
        }
    }

    @Test fun clearingHistoryRemovesExchangesAndBodies() = runBlocking {
        open().use { store ->
            store.record("s") { it.offer(request) }
            assertTrue(store.bodies.append("s", 10, true, "body".toByteArray()))
            store.clear("s")
            assertTrue(store.observeExchanges("s", 1).first().isEmpty())
            assertNull(store.bodies.read("s", 10, true))
        }
    }

    @Test fun bodiesAppendUpToTheLimitPerDirectionAndSession() {
        val bodies = BodyStore(folder.root, limit = 6)
        assertTrue(bodies.append("a", 1, false, "abc".toByteArray()))
        assertFalse(bodies.append("a", 1, false, "defgh".toByteArray()))
        assertFalse(bodies.append("a", 1, false, "i".toByteArray()))
        assertArrayEquals("abcdef".toByteArray(), bodies.read("a", 1, false))
        assertNull(bodies.read("a", 1, true))
        assertTrue(bodies.append("b", 1, false, "other".toByteArray()))
        bodies.clear("a")
        assertNull(bodies.read("a", 1, false))
        assertArrayEquals("other".toByteArray(), bodies.read("b", 1, false))
    }

    @Test fun socketMessagesRoundTripWithinTheLimit() {
        val bodies = BodyStore(folder.root, limit = 64)
        assertTrue(bodies.appendMessage("a", 1, SocketMessage(true, 1, "hi".toByteArray(), 2)))
        assertTrue(bodies.appendMessage("a", 1, SocketMessage(false, 2, byteArrayOf(0, 1), 70_000)))
        assertFalse(bodies.appendMessage("a", 1, SocketMessage(false, 1, ByteArray(40), 40)))
        val read = bodies.readMessages("a", 1)
        assertEquals(listOf(true to 1, false to 2), read.map { it.fromApp to it.opcode })
        assertEquals("hi", read[0].payload.decodeToString())
        assertEquals(70_000L, read[1].size)
        folder.root.listFiles()!!.single().resolve("1.ws").appendBytes(byteArrayOf(1, 1, 0))
        assertEquals(2, bodies.readMessages("a", 1).size)
        assertTrue(bodies.readMessages("a", 2).isEmpty())
        bodies.clear("a")
        assertTrue(bodies.readMessages("a", 1).isEmpty())
    }

    @Test fun rejectsImpossibleValues() {
        for (bad in listOf({ request.copy(status = 42) }, { request.copy(responseBytes = -1) })) {
            assertTrue(runCatching(bad).isFailure)
        }
    }
}
