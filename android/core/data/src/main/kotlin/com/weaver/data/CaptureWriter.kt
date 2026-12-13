package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.Exchange
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.selects.onTimeout
import kotlinx.coroutines.selects.select
import kotlin.time.TimeSource

/** One producer scope per session. Returning normally drains all accepted snapshots. */
suspend fun ConnectionStore.record(session: String, retention: Retention? = null, produce: suspend (CaptureWriter) -> Unit) = whileIdle {
    require(session.isNotBlank())
    val owners = sessionOwners()
    retention?.let { pruneDrained(session, it) }
    CaptureWriter().run(
        { writer ->
            coroutineScope {
                val maintenance = retention?.let { caps ->
                    launch(Dispatchers.IO) {
                        while (true) {
                            kotlinx.coroutines.delay(60_000)
                            pruneClosed(session, caps)
                        }
                    }
                }
                try { produce(writer) } finally { maintenance?.cancel() }
            }
        },
        { batch -> write(session, batch.map(owners::resolve)) },
        { batch -> writeExchanges(session, batch) },
    )
    if (retention != null) pruneDrained(session, retention)
}

class CaptureWriter internal constructor(capacity: Int = 1024) {
    private val queue = Channel<Connection>(capacity)
    private val exchanges = Channel<Exchange>(capacity)
    private val dropped = MutableStateFlow(0L)
    val droppedCount = dropped.asStateFlow()

    /** Never wait for SQLite. A full queue drops metadata and reports the loss. */
    fun offer(snapshot: Connection): Boolean {
        val result = queue.trySend(snapshot)
        if (result.isFailure && !result.isClosed) dropped.update { it + 1 }
        return result.isSuccess
    }

    /** Same policy as connections: drop and count rather than wait. */
    fun offer(exchange: Exchange): Boolean {
        val result = exchanges.trySend(exchange)
        if (result.isFailure && !result.isClosed) dropped.update { it + 1 }
        return result.isSuccess
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun <T> batch(channel: Channel<T>, first: T, key: (T) -> Long): List<T> {
        val start = TimeSource.Monotonic.markNow()
        val latest = linkedMapOf(key(first) to first)
        // Select between the deadline and receiving. Never cancel an in-flight receive at flush time.
        for (index in 1 until 128) {
            val remaining = 100L - start.elapsedNow().inWholeMilliseconds
            if (remaining <= 0) break
            val next = select<T?> {
                channel.onReceiveCatching { it.getOrNull() }
                onTimeout(remaining) { null }
            } ?: break
            latest[key(next)] = next
        }
        return latest.values.toList()
    }

    internal suspend fun run(
        produce: suspend (CaptureWriter) -> Unit,
        persist: suspend (List<Connection>) -> Unit,
        persistExchanges: suspend (List<Exchange>) -> Unit = {},
    ) = coroutineScope {
        launch(Dispatchers.IO) {
            for (first in queue) persist(batch(queue, first, Connection::id))
        }
        launch(Dispatchers.IO) {
            for (first in exchanges) persistExchanges(batch(exchanges, first, Exchange::id))
        }
        try {
            produce(this@CaptureWriter)
        } finally {
            queue.close()
            exchanges.close()
        }
    }
}
