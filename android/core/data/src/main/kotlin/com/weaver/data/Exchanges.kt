package com.weaver.data

import androidx.room.Dao
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Query
import androidx.room.Upsert
import com.weaver.model.Exchange
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import kotlinx.coroutines.flow.Flow

@Entity(
    tableName = "exchanges",
    primaryKeys = ["session", "id"],
    indices = [Index("session", "connectionId", "id")],
)
internal data class StoredExchange(
    val session: String,
    val id: Long,
    val connectionId: Long,
    val startedAtMillis: Long,
    val method: String,
    val url: String,
    val protocol: String,
    val requestHeaders: String,
    val status: Int?,
    val responseHeaders: String?,
    val requestBytes: Long,
    val responseBytes: Long,
    val requestComplete: Boolean,
    val responseComplete: Boolean,
) {
    fun snapshot() = Exchange(
        connectionId, id, startedAtMillis, method, url, protocol, requestHeaders, status,
        responseHeaders, requestBytes, responseBytes, requestComplete, responseComplete,
    )
}

internal fun Exchange.stored(session: String) = StoredExchange(
    session, id, connectionId, startedAtMillis, method, url, protocol, requestHeaders, status,
    responseHeaders, requestBytes, responseBytes, requestComplete, responseComplete,
)

@Dao
internal interface Exchanges {
    @Upsert
    suspend fun write(rows: List<StoredExchange>)

    @Query("SELECT * FROM exchanges WHERE session = :session AND connectionId = :connectionId ORDER BY id")
    fun observe(session: String, connectionId: Long): Flow<List<StoredExchange>>

    @Query("""
        SELECT e.* FROM exchanges e JOIN exchange_search ON exchange_search.rowid = e.rowid
        WHERE e.session = :session AND exchange_search MATCH :expression
        ORDER BY e.startedAtMillis DESC, e.id DESC
    """)
    fun search(session: String, expression: String): Flow<List<StoredExchange>>

    @Query("""SELECT id, connectionId, method, url, status, responseHeaders, startedAtMillis, responseBytes FROM exchanges
        WHERE session = :session AND connectionId IN (SELECT id FROM connections WHERE session = :session
        ORDER BY startedAtMillis DESC, id DESC LIMIT :limit) ORDER BY id DESC""")
    fun hints(session: String, limit: Int): Flow<List<com.weaver.model.ExchangeHint>>

    @Query("""SELECT e.id FROM exchanges e JOIN exchange_search ON exchange_search.rowid = e.rowid
        WHERE e.session = :session AND exchange_search MATCH :expression""")
    fun matches(session: String, expression: String): Flow<List<Long>>

    @Query("SELECT * FROM exchanges WHERE session = :session AND id > :after ORDER BY id LIMIT 32")
    suspend fun page(session: String, after: Long): List<StoredExchange>

    @Query("SELECT * FROM exchanges WHERE session = :session AND id = :id")
    suspend fun one(session: String, id: Long): StoredExchange?

    @Query("SELECT * FROM exchanges WHERE session = :session AND id = :id")
    fun observeOne(session: String, id: Long): Flow<StoredExchange?>

    @Query("DELETE FROM exchanges WHERE session = :session")
    suspend fun clear(session: String)
}

/** One WebSocket message. [payload] may be shorter than [size]. Opcode 1 text, 2 binary, 8 close. */
class SocketMessage(val fromApp: Boolean, val opcode: Int, val payload: ByteArray, val size: Long)

/**
 * Captured bodies in app-private, never-backed-up storage. The engine already
 * caps each body, and [append] enforces the same cap in case of a bug.
 */
class BodyStore(private val root: File, private val limit: Long = 1L shl 20) {
    private fun dir(session: String) = root.resolve(session.hashCode().toUInt().toString(16))
    private fun file(session: String, exchange: Long, response: Boolean) =
        dir(session).resolve("$exchange.${if (response) "res" else "req"}")

    /** Blocking. Returns false when the chunk could not be stored. */
    @Synchronized
    fun append(session: String, exchange: Long, response: Boolean, chunk: ByteArray): Boolean = try {
        val target = file(session, exchange, response)
        target.parentFile?.mkdirs()
        val room = (limit - target.length()).coerceAtLeast(0)
        if (room > 0) FileOutputStream(target, true).use { it.write(chunk, 0, minOf(room, chunk.size.toLong()).toInt()) }
        room >= chunk.size
    } catch (_: IOException) {
        false
    }

    /** Blocking. Null when nothing was stored. */
    fun read(session: String, exchange: Long, response: Boolean): ByteArray? = try {
        file(session, exchange, response).takeIf { it.isFile }?.readBytes()
    } catch (_: IOException) {
        null
    }

    /** Blocking. Appends a whole record or nothing, within the same per-exchange limit. */
    @Synchronized
    fun appendMessage(session: String, exchange: Long, message: SocketMessage): Boolean = try {
        val target = dir(session).resolve("$exchange.ws")
        target.parentFile?.mkdirs()
        val record = java.nio.ByteBuffer.allocate(14 + message.payload.size)
            .put(if (message.fromApp) 1 else 0).put(message.opcode.toByte())
            .putLong(message.size).putInt(message.payload.size).put(message.payload).array()
        if (target.length() + record.size > limit) false
        else {
            FileOutputStream(target, true).use { it.write(record) }
            true
        }
    } catch (_: IOException) {
        false
    }

    /** Blocking. Stops at the first damaged record. */
    fun readMessages(session: String, exchange: Long): List<SocketMessage> {
        val bytes = try {
            dir(session).resolve("$exchange.ws").takeIf { it.isFile }?.readBytes()
        } catch (_: IOException) {
            null
        } ?: return emptyList()
        val buffer = java.nio.ByteBuffer.wrap(bytes)
        val out = mutableListOf<SocketMessage>()
        while (buffer.remaining() >= 14) {
            val fromApp = buffer.get() == 1.toByte()
            val opcode = buffer.get().toInt()
            val size = buffer.getLong()
            val length = buffer.getInt()
            if (length < 0 || length > buffer.remaining()) break
            out += SocketMessage(fromApp, opcode, ByteArray(length).also { buffer.get(it) }, size)
        }
        return out
    }

    internal fun sizes(session: String): Map<Long, Long> {
        val sizes = mutableMapOf<Long, Long>()
        for (file in dir(session).listFiles().orEmpty()) {
            val id = file.nameWithoutExtension.toLongOrNull() ?: continue
            sizes[id] = (sizes[id] ?: 0L) + file.length()
        }
        return sizes
    }

    // Best effort on flash storage. Overwrite and sync before unlinking.
    internal fun erase(session: String, ids: Set<Long>?, scrub: Boolean) {
        if (ids?.isEmpty() == true) return
        val directory = dir(session)
        if (!directory.exists()) return
        val files = directory.listFiles() ?: throw IOException("Cannot read captured files")
        val zeros = ByteArray(8192)
        for (file in files) {
            if (ids != null && file.nameWithoutExtension.toLongOrNull() !in ids) continue
            if (scrub) java.io.RandomAccessFile(file, "rw").use { output ->
                var remaining = output.length()
                while (remaining > 0) {
                    val count = minOf(remaining, zeros.size.toLong()).toInt()
                    output.write(zeros, 0, count)
                    remaining -= count
                }
                output.fd.sync()
            }
            if (!file.delete() && file.exists()) throw IOException("Cannot delete captured file")
        }
        if (ids == null) directory.delete()
    }

    @Synchronized
    fun clear(session: String) {
        erase(session, null, false)
    }
}
