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

    @Query("DELETE FROM exchanges WHERE session = :session")
    suspend fun clear(session: String)
}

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

    @Synchronized
    fun clear(session: String) {
        dir(session).deleteRecursively()
    }
}
