package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.Endpoint
import com.weaver.model.Exchange
import com.weaver.model.Owner
import com.weaver.model.Transport
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.FileInputStream

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class RetentionTest {
    private val app get() = RuntimeEnvironment.getApplication()
    private fun open() = ConnectionStore.open(app)

    private suspend fun ConnectionStore.populate() {
        for (id in 1L..3L) {
            write("s", listOf(Connection(id, Transport.TCP, Endpoint("::1", 1), Endpoint("::1", 443),
                id * 100, owner = Owner(if (id == 2L) 2 else 1), serverName = "host$id.example",
                durationMillis = if (id == 3L) null else 2)))
            writeExchanges("s", listOf(Exchange(id, id + 10, id * 100, "GET", "https://host$id.example", "h2", "")))
            bodies.append("s", id + 10, false, ByteArray(1000) { 7 })
            bodies.append("s", id + 10, true, byteArrayOf(1))
            bodies.appendMessage("s", id + 10, SocketMessage(true, 1, byteArrayOf(2), 1))
        }
    }

    @Test fun sizeThenAgePrunesOldestWithIndexAndPayloads() = runBlocking {
        open().use { store ->
            store.populate()
            store.prune("s", Retention(maxBytes = 3000), 310)
            assertEquals(listOf(3L, 2L), store.observe("s").first().map { it.id })
            assertTrue(store.search("s", "host1").first().isEmpty())
            assertNull(store.bodies.read("s", 11, false))
            assertTrue(store.bodies.readMessages("s", 11).isEmpty())
            store.prune("s", Retention(maxAgeMillis = 110), 310)
            assertEquals(setOf(13L), store.bodies.sizes("s").keys)
        }
    }

    @Test fun scopedScrubOverwritesOpenFileAndPreservesOtherApps() = runBlocking {
        open().use { store ->
            store.populate()
            val file = app.noBackupFilesDir.resolve("bodies").walk().single { it.name == "11.req" }
            FileInputStream(file).use { input ->
                store.clear("s", HistoryScope.Domain("host1.example"), scrub = true)
                assertArrayEquals(ByteArray(1000), input.readBytes())
            }
            assertEquals(listOf(3L, 2L), store.observe("s").first().map { it.id })
            store.clear("s", HistoryScope.App(1))
            assertEquals(listOf(2L), store.observe("s").first().map { it.id })
            assertEquals(setOf(12L), store.bodies.sizes("s").keys)
            assertEquals(12L, store.search("s", "example").first().single().id)
            store.clear("s", scrub = true)
            assertTrue(store.bodies.sizes("s").isEmpty())
        }
    }

    @Test fun livePruneProtectsOpenConnectionsAndDefersOrphanCleanup() = runBlocking {
        open().use { store ->
            store.populate()
            store.bodies.append("s", 99, true, byteArrayOf(7))
            store.record("s") {
                assertTrue(runCatching { store.clear("s") }.exceptionOrNull() is IllegalStateException)
                store.pruneClosed("s", Retention(maxBytes = 1))
                assertEquals(setOf(13L, 99L), store.bodies.sizes("s").keys)
            }
        }
        open().use { store ->
            store.prune("s", Retention(), 310)
            assertEquals(setOf(13L), store.bodies.sizes("s").keys)
        }
    }
}
