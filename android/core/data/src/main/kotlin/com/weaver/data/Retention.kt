package com.weaver.data

import androidx.room.Dao
import androidx.room.Query
import androidx.room.withTransaction
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Budget for captured content and estimated row sizes, excluding SQLite free pages and indexes. */
data class Retention(val maxBytes: Long = 2_000_000_000L, val maxAgeMillis: Long = 7 * 86_400_000L) {
    init { require(maxBytes > 0 && maxAgeMillis > 0) }
}

sealed interface HistoryScope {
    data object All : HistoryScope
    data class App(val uid: Int) : HistoryScope
    data class Domain(val group: String) : HistoryScope
}

internal data class HistoryRow(val id: Long, val startedAtMillis: Long, val closed: Boolean, val bytes: Long)
internal data class PayloadRow(val id: Long, val connectionId: Long, val bytes: Long)

@Dao
internal interface HistoryDao {
    @Query("""SELECT id, startedAtMillis, durationMillis IS NOT NULL AS closed,
        128 + length(CAST(domainGroup || local_address || remote_address ||
        ifnull(app_packageName,'') || ifnull(serverName,'') || ifnull(dnsName,'') AS BLOB)) AS bytes
        FROM connections WHERE session = :session ORDER BY startedAtMillis, id""")
    suspend fun oldestFirst(session: String): List<HistoryRow>

    @Query("""SELECT id, connectionId, 80 + length(CAST(url || method || protocol ||
        requestHeaders || ifnull(responseHeaders,'') AS BLOB)) AS bytes
        FROM exchanges WHERE session = :session""")
    suspend fun payloads(session: String): List<PayloadRow>

    @Query("SELECT id FROM connections WHERE session = :session AND app_uid = :uid")
    suspend fun byApp(session: String, uid: Int): List<Long>

    @Query("SELECT id FROM connections WHERE session = :session AND domainGroup = :group")
    suspend fun byDomain(session: String, group: String): List<Long>

    @Query("DELETE FROM exchanges WHERE session = :session AND connectionId IN (:ids)")
    suspend fun deletePayloads(session: String, ids: List<Long>)

    @Query("DELETE FROM connections WHERE session = :session AND id IN (:ids)")
    suspend fun deleteConnections(session: String, ids: List<Long>)
}

internal class History(private val db: CaptureDatabase, private val bodies: BodyStore) {
    private val dao get() = db.history()

    suspend fun clear(session: String, scope: HistoryScope, scrub: Boolean) = withContext(Dispatchers.IO) {
        val ids = when (scope) {
            is HistoryScope.App -> dao.byApp(session, scope.uid)
            is HistoryScope.Domain -> dao.byDomain(session, scope.group)
            HistoryScope.All -> null
        }
        if (ids == null) {
            if (scrub) bodies.erase(session, null, true)
            db.withTransaction {
                db.exchanges().clear(session)
                db.connections().clear(session)
            }
            bodies.erase(session, null, false)
        } else {
            remove(session, ids.toSet(), dao.payloads(session), scrub)
        }
    }

    suspend fun prune(session: String, caps: Retention, now: Long, live: Boolean) = withContext(Dispatchers.IO) {
        val rows = dao.oldestFirst(session)
        val payloads = dao.payloads(session)
        val sizes = bodies.sizes(session)
        val byConnection = mutableMapOf<Long, Long>()
        for (p in payloads) {
            val size = p.bytes + (sizes[p.id] ?: 0L)
            byConnection[p.connectionId] = (byConnection[p.connectionId] ?: 0L) + size
        }
        var total = rows.sumOf { it.bytes } + byConnection.values.sum()
        val expired = mutableSetOf<Long>()
        // The connection and exchange writers drain independently. Only reconcile
        // dangling references after both have stopped.
        if (!live) {
            bodies.erase(session, sizes.keys - payloads.map { it.id }.toSet(), false)
            expired.addAll(byConnection.keys - rows.map { it.id }.toSet())
            total -= expired.sumOf { byConnection.getValue(it) }
        }
        for (row in rows) {
            if (row.startedAtMillis > now - caps.maxAgeMillis && total <= caps.maxBytes) break
            if (live && !row.closed) continue
            expired.add(row.id)
            total -= row.bytes + (byConnection[row.id] ?: 0L)
        }
        remove(session, expired, payloads, false)
    }

    private suspend fun remove(session: String, ids: Set<Long>, payloads: List<PayloadRow>, scrub: Boolean) {
        if (ids.isEmpty()) return
        val files = payloads.filter { it.connectionId in ids }.map { it.id }.toSet()
        if (scrub) bodies.erase(session, files, true)
        db.withTransaction {
            for (batch in ids.chunked(500)) {
                dao.deletePayloads(session, batch)
                dao.deleteConnections(session, batch)
            }
        }
        if (!scrub) bodies.erase(session, files, false)
    }
}
