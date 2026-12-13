package com.weaver.android

import android.net.ConnectivityManager
import com.weaver.data.ConnectionStore
import com.weaver.data.record
import com.weaver.model.ConnectionLabel
import com.weaver.model.Transport
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class MetadataListenerTest {
    @Test fun independentConnectionsUpdateAndFinalize() = runBlocking {
        val app = RuntimeEnvironment.getApplication()
        ConnectionStore.open(app).use { store ->
            store.record(LIVE_SESSION) { writer ->
                val listener = MetadataListener(writer, app.getSystemService(ConnectivityManager::class.java), { it == 7 }) {}
                assertTrue(listener.protect(7))
                listener.opened(1, 6, "192.0.2.1", 51000, "192.0.2.5", 443, "api.example")
                listener.opened(2, 17, "2001:db8::1", 51001, "2001:db8::2", 53, "")
                listener.progress(1, 100, 200, false, false)
                listener.progress(2, 0, 0, true, true)
                listener.progress(1, 150, 260, true, false)
                listener.progress(1, 0, 0, true, false)
            }
            val rows = store.observe(LIVE_SESSION).first()
            assertEquals(2, rows.size)
            val tcp = rows.single { it.transport == Transport.TCP }
            assertEquals("api.example", tcp.domainGroup)
            assertEquals(150L, tcp.bytesSent)
            assertEquals(260L, tcp.bytesReceived)
            assertEquals(ConnectionLabel.PASSTHROUGH, tcp.label)
            assertEquals(ConnectionLabel.FAILED, rows.single { it.transport == Transport.UDP }.label)
            assertTrue(rows.all { it.durationMillis != null })
        }
    }

    @Test fun engineClassificationNamesTheServerAndKeepsItsLabel() = runBlocking {
        val app = RuntimeEnvironment.getApplication()
        ConnectionStore.open(app).use { store ->
            store.record(LIVE_SESSION) { writer ->
                val listener = MetadataListener(writer, app.getSystemService(ConnectivityManager::class.java), { true }) {}
                assertEquals(false, listener.decide(1, "api.example"))
                listener.opened(1, 6, "192.0.2.1", 51000, "192.0.2.5", 443, "")
                listener.opened(2, 6, "192.0.2.1", 51001, "192.0.2.6", 443, "")
                listener.classified(1, "api.example", "h2", bridge.Bridge.LabelCARejected)
                listener.classified(2, "", "", 99)
                listener.progress(1, 10, 0, true, true)
                listener.progress(2, 10, 20, true, false)
            }
            val rows = store.observe(LIVE_SESSION).first().associateBy { it.remote.address }
            val rejected = rows.getValue("192.0.2.5")
            assertEquals(ConnectionLabel.CA_REJECTED, rejected.label)
            assertEquals("api.example", rejected.serverName)
            assertEquals("h2", rejected.alpn)
            assertEquals(ConnectionLabel.PASSTHROUGH, rows.getValue("192.0.2.6").label)
            assertEquals(null, rows.getValue("192.0.2.6").serverName)
            assertEquals(ConnectionLabel.QUIC_BLOCKED, engineLabel(bridge.Bridge.LabelQUICBlocked))
            assertEquals(ConnectionLabel.FAILED, engineLabel(bridge.Bridge.LabelUpstreamTLSFailed))
        }
    }

    @Test fun decryptedExchangesGetSessionUniqueIdsAndStoredBodies() = runBlocking {
        val app = RuntimeEnvironment.getApplication()
        ConnectionStore.open(app).use { store ->
            store.clear(LIVE_SESSION)
            var connectionId = 0L
            store.record(LIVE_SESSION) { writer ->
                val listener = MetadataListener(writer, app.getSystemService(ConnectivityManager::class.java), { true }, null, store.bodies) {}
                assertEquals(false, listener.decide(1, "api.example"))
                listener.decrypt = true
                assertEquals(true, listener.decide(1, "api.example"))
                listener.opened(1, 6, "192.0.2.1", 51000, "192.0.2.5", 443, "")
                // Unknown connections and responses without a request are ignored.
                listener.head(9, 1, false, 0, "GET", "https://x/", "HTTP/1.1", "")
                listener.head(1, 2, true, 200, "", "", "HTTP/1.1", "")
                listener.head(1, 1, false, 0, "POST", "https://api.example/v1", "HTTP/2.0", "Content-Type: text/plain\n")
                listener.body(1, 1, false, "ping".toByteArray(), 4, false)
                listener.body(1, 1, false, null, 4, true)
                listener.head(1, 1, true, 201, "", "", "HTTP/2.0", "Server: test\n")
                listener.body(1, 1, true, "po".toByteArray(), 2, false)
                listener.body(1, 1, true, "ng".toByteArray(), 4, false)
                listener.body(1, 1, true, null, 9, true)
                listener.body(1, 1, true, "late".toByteArray(), 13, true)
                listener.progress(1, 10, 20, true, false)
            }
            connectionId = store.observe(LIVE_SESSION).first().single().id
            val exchange = store.observeExchanges(LIVE_SESSION, connectionId).first().single()
            assertEquals("POST", exchange.method)
            assertEquals(201, exchange.status)
            assertEquals("Server: test\n", exchange.responseHeaders)
            assertEquals(4L, exchange.requestBytes)
            assertEquals(9L, exchange.responseBytes)
            assertTrue(exchange.requestComplete && exchange.responseComplete)
            assertTrue(exchange.id != 1L)
            assertEquals("ping", store.bodies.read(LIVE_SESSION, exchange.id, false)!!.decodeToString())
            assertEquals("pong", store.bodies.read(LIVE_SESSION, exchange.id, true)!!.decodeToString())
            store.clear(LIVE_SESSION)
        }
    }
}
