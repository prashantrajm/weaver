package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.Endpoint
import com.weaver.model.Transport
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class CaptureWriterTest {
    private val row = Connection(1, Transport.TCP, Endpoint("::1", 5555), Endpoint("2001:db8::1", 443), 0)

    @Test fun finishingDrainsAndRejectsLateEvents() = runBlocking {
        val batches = mutableListOf<List<Connection>>()
        val writer = CaptureWriter()
        writer.run({ sink ->
            repeat(300) { assertTrue(sink.offer(row.copy(id = it.toLong()))) }
        }, { batches.add(it) })
        assertEquals((0L until 300L).toList(), batches.flatten().map { it.id })
        assertTrue(batches.all { it.size <= 128 })
        assertFalse(writer.offer(row))
        assertEquals(0L, writer.droppedCount.value)
    }

    @Test fun slowDiskDoesNotBlockOffersAndOverflowIsCounted() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        val persisted = mutableListOf<Connection>()
        val writer = CaptureWriter(capacity = 2)
        withTimeout(5000) {
            writer.run({ sink ->
                assertTrue(sink.offer(row))
                started.await()
                assertTrue(sink.offer(row.copy(bytesSent = 10)))
                assertTrue(sink.offer(row.copy(bytesSent = 20)))
                assertFalse(sink.offer(row.copy(id = 2)))
                resume.complete(Unit)
            }, { batch ->
                started.complete(Unit)
                resume.await()
                persisted.addAll(batch)
            })
        }
        assertEquals(1L, writer.droppedCount.value)
        assertEquals(listOf(row, row.copy(bytesSent = 20)), persisted)
    }

    @Test(expected = IOException::class)
    fun databaseFailureReachesCaller() = runBlocking {
        CaptureWriter().run({ it.offer(row) }, { throw IOException("disk unavailable") })
    }
}
