package com.weaver.data

import com.weaver.model.Connection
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
suspend fun ConnectionStore.record(session: String, produce: suspend (CaptureWriter) -> Unit) {
    require(session.isNotBlank())
    val owners = sessionOwners()
    CaptureWriter().run(produce) { batch -> write(session, batch.map(owners::resolve)) }
}

class CaptureWriter internal constructor(capacity: Int = 1024) {
    private val queue = Channel<Connection>(capacity)
    private val dropped = MutableStateFlow(0L)
    val droppedCount = dropped.asStateFlow()

    /** Never wait for SQLite. A full queue drops metadata and reports the loss. */
    fun offer(snapshot: Connection): Boolean {
        val result = queue.trySend(snapshot)
        if (result.isFailure && !result.isClosed) dropped.update { it + 1 }
        return result.isSuccess
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun batch(first: Connection): List<Connection> {
        val start = TimeSource.Monotonic.markNow()
        val latest = linkedMapOf(first.id to first)
        // Select between the deadline and receiving. Never cancel an in-flight receive at flush time.
        for (index in 1 until 128) {
            val remaining = 100L - start.elapsedNow().inWholeMilliseconds
            if (remaining <= 0) break
            val next = select<Connection?> {
                queue.onReceiveCatching { it.getOrNull() }
                onTimeout(remaining) { null }
            } ?: break
            latest[next.id] = next
        }
        return latest.values.toList()
    }

    internal suspend fun run(
        produce: suspend (CaptureWriter) -> Unit,
        persist: suspend (List<Connection>) -> Unit,
    ) = coroutineScope {
        launch(Dispatchers.IO) {
            for (first in queue) persist(batch(first))
        }
        try {
            produce(this@CaptureWriter)
        } finally {
            queue.close()
        }
    }
}
