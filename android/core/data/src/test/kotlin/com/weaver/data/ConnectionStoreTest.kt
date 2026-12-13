package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Owner
import com.weaver.model.Transport
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ConnectionStoreTest {
    private fun open() = ConnectionStore.open(RuntimeEnvironment.getApplication())

    private val initial = Connection(
        1, Transport.TCP, Endpoint("::1", 50123), Endpoint("2001:db8::1", 443), 100,
        owner = Owner(10100, "example.reader"), serverName = "API.Example.", alpn = "h2",
    )

    @Test fun updatesSurviveReopenWithoutDuplicates() = runBlocking {
        val closed = initial.copy(label = ConnectionLabel.PASSTHROUGH, durationMillis = 0, bytesReceived = 5_000_000_000)
        open().use { store ->
            store.write("first", listOf(initial))
            assertEquals(listOf(initial), store.observe("first").first())
            store.write("first", listOf(closed))
        }
        open().use { store ->
            assertEquals(listOf(closed), store.observe("first").first())
        }
    }

    @Test fun resolvesOwnPackageBeforePersistence() = runBlocking {
        val app = RuntimeEnvironment.getApplication()
        val uid = app.applicationInfo.uid
        open().use { store ->
            store.record("own") { writer -> writer.offer(initial.copy(owner = Owner(uid))) }
        }
        open().use { store ->
            assertEquals(Owner(uid, app.packageName), store.observe("own").first().single().owner)
        }
    }

    @Test fun burstWritesPreserveLatestSnapshotForEveryId() = runBlocking {
        open().use { store ->
            store.record("burst") { writer ->
                repeat(1000) { index ->
                    writer.offer(initial.copy(id = index % 200L, bytesReceived = index.toLong()))
                }
                assertEquals(0L, writer.droppedCount.value)
            }
            val rows = store.observe("burst").first()
            assertEquals(200, rows.size)
            assertEquals((999L downTo 800L).toList(), rows.map { it.bytesReceived })
        }
    }

    @Test fun liveWindowBoundsUpdatesWithoutTrimmingHistory() = runBlocking {
        open().use { store ->
            repeat(50) { batch ->
                store.write("day", List(100) { initial.copy(id = 100L * batch + it) })
            }
            store.write("day", listOf(initial.copy(bytesReceived = 42)))
            val recent = store.observe("day", 1000).first()
            assertEquals((4999L downTo 4000L).toList(), recent.map { it.id })
        }
        open().use { store ->
            val saved = store.observe("day").first()
            assertEquals(5000, saved.size)
            assertEquals(42L, saved.single { it.id == 1L }.bytesReceived)
        }
    }

    @Test fun sessionsIsolateIdsAndClearing() = runBlocking {
        open().use { store ->
            val unknown = initial.copy(owner = null, serverName = null, transport = Transport.UDP)
            val later = initial.copy(id = 2, startedAtMillis = 101, owner = Owner(1000))
            store.write("first", listOf(initial))
            store.write("second", listOf(unknown, later))
            store.clear("first")
            assertEquals(emptyList<Connection>(), store.observe("first").first())
            assertEquals(listOf(later, unknown), store.observe("second").first())
        }
    }
}
