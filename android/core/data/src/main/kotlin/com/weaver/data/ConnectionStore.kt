package com.weaver.data

import android.content.Context
import android.content.pm.PackageManager
import androidx.room.AutoMigration
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Embedded
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Upsert
import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Exchange
import com.weaver.model.Owner
import com.weaver.model.Transport
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import java.io.Closeable
import kotlinx.coroutines.sync.Mutex

@Entity(
    tableName = "connections",
    primaryKeys = ["session", "id"],
    indices = [
        Index("session", "startedAtMillis", "id"),
        Index("session", "app_uid"),
        Index("session", "domainGroup"),
    ],
)
internal data class StoredConnection(
    val session: String,
    val id: Long,
    val transport: Transport,
    @Embedded(prefix = "local_") val local: Endpoint,
    @Embedded(prefix = "remote_") val remote: Endpoint,
    val startedAtMillis: Long,
    @Embedded(prefix = "app_") val owner: Owner?,
    val serverName: String?,
    val dnsName: String?,
    val domainGroup: String,
    val alpn: String?,
    val label: ConnectionLabel,
    val bytesSent: Long,
    val bytesReceived: Long,
    val durationMillis: Long?,
) {
    fun snapshot() = Connection(
        id, transport, local, remote, startedAtMillis, owner, serverName, dnsName,
        alpn, label, bytesSent, bytesReceived, durationMillis,
    )
}

private fun Connection.stored(session: String) = StoredConnection(
    session, id, transport, local, remote, startedAtMillis, owner, serverName, dnsName,
    domainGroup, alpn, label, bytesSent, bytesReceived, durationMillis,
)

@Dao
internal interface Connections {
    @Upsert
    suspend fun write(rows: List<StoredConnection>)

    @Query("SELECT * FROM connections WHERE session = :session ORDER BY startedAtMillis DESC, id DESC LIMIT :limit")
    fun observe(session: String, limit: Int): Flow<List<StoredConnection>>

    @Query("SELECT * FROM connections WHERE session = :session AND id = :id")
    fun observeOne(session: String, id: Long): Flow<StoredConnection?>

    @Query("DELETE FROM connections WHERE session = :session")
    suspend fun clear(session: String)
}

@Database(
    entities = [StoredConnection::class, StoredExchange::class, ExchangeSearch::class],
    version = 3,
    autoMigrations = [AutoMigration(from = 1, to = 2),
        AutoMigration(from = 2, to = 3, spec = IndexExistingExchanges::class),
    ],
)
internal abstract class CaptureDatabase : RoomDatabase() {
    abstract fun history(): HistoryDao
    abstract fun connections(): Connections
    abstract fun exchanges(): Exchanges
}

/** A connection ID is unique only within its session. */
class ConnectionStore private constructor(
    private val db: CaptureDatabase,
    private val packagesForUid: (Int) -> Array<String>?,
    val bodies: BodyStore,
) : Closeable {
    companion object {
        fun open(context: Context): ConnectionStore = ConnectionStore(
            Room.databaseBuilder(context.applicationContext, CaptureDatabase::class.java, "connections.db").build(),
            context.applicationContext.packageManager::verifiedPackages,
            BodyStore(context.applicationContext.noBackupFilesDir.resolve("bodies")),
        )
    }

    fun observeExchanges(session: String, connectionId: Long): Flow<List<Exchange>> =
        db.exchanges().observe(session, connectionId)
            .map { rows -> rows.map(StoredExchange::snapshot) }
            .distinctUntilChanged()
            .flowOn(Dispatchers.Default)

    suspend fun exchange(session: String, id: Long) = db.exchanges().one(session, id)?.snapshot()

    /** One exchange as it updates. Emits null once it is deleted. */
    fun observeExchange(session: String, id: Long): Flow<Exchange?> =
        db.exchanges().observeOne(session, id).map { it?.snapshot() }.distinctUntilChanged().flowOn(Dispatchers.Default)

    /** One connection as it updates, including connections outside the live window. */
    fun observeConnection(session: String, id: Long): Flow<Connection?> =
        db.connections().observeOne(session, id).map { it?.snapshot() }.distinctUntilChanged().flowOn(Dispatchers.Default)

    suspend fun forEachExchange(session: String, visit: (Exchange) -> Unit) = whileIdle {
        var after = Long.MIN_VALUE
        while (true) {
            val page = db.exchanges().page(session, after)
            if (page.isEmpty()) break
            page.forEach { visit(it.snapshot()) }
            after = page.last().id
        }
    }

    fun hints(session: String, limit: Int) = db.exchanges().hints(session, limit)

    fun matches(session: String, input: String): Flow<Set<Long>> {
        val expression = searchExpression(input)
        if (expression.isBlank()) return kotlinx.coroutines.flow.flowOf(emptySet())
        return db.exchanges().matches(session, expression).map { it.toSet() }.flowOn(Dispatchers.Default)
    }

    fun search(session: String, input: String): Flow<List<Exchange>> {
        val expression = searchExpression(input)
        if (expression.isEmpty()) return kotlinx.coroutines.flow.flowOf(emptyList())
        return db.exchanges().search(session, expression)
            .map { rows -> rows.map(StoredExchange::snapshot) }
            .distinctUntilChanged()
            .flowOn(Dispatchers.Default)
    }

    internal suspend fun writeExchanges(session: String, batch: List<Exchange>) {
        db.exchanges().write(batch.map { it.stored(session) })
    }

    fun observe(session: String, limit: Int = -1): Flow<List<Connection>> = db.connections().observe(session, limit)
        .map { rows -> rows.map(StoredConnection::snapshot) }
        .distinctUntilChanged()
        .flowOn(Dispatchers.Default)

    internal fun sessionOwners() = SessionOwners(packagesForUid)

    internal suspend fun write(session: String, batch: List<Connection>) {
        db.connections().write(batch.map { it.stored(session) })
    }

    private val exclusive = Mutex()
    private val history = History(db, bodies)

    internal suspend fun <T> whileIdle(action: suspend () -> T): T {
        check(exclusive.tryLock()) { "Stop capture before changing history" }
        return try { action() } finally { exclusive.unlock() }
    }

    suspend fun clear(session: String, scope: HistoryScope = HistoryScope.All, scrub: Boolean = false) =
        whileIdle { history.clear(session, scope, scrub) }

    suspend fun prune(session: String, caps: Retention, now: Long = System.currentTimeMillis()) =
        whileIdle { history.prune(session, caps, now, live = false) }

    internal suspend fun pruneDrained(session: String, caps: Retention) {
        history.prune(session, caps, System.currentTimeMillis(), live = false)
    }

    internal suspend fun pruneClosed(session: String, caps: Retention) {
        history.prune(session, caps, System.currentTimeMillis(), live = true)
    }

    override fun close() = db.close()
}

// Android package visibility can hide other members of a shared UID. Confirm
// the visible package still owns the UID and has no shared-user declaration.
@Suppress("DEPRECATION")
private fun PackageManager.verifiedPackages(uid: Int): Array<String>? {
    val packages = getPackagesForUid(uid) ?: return null
    val candidate = packages.singleOrNull() ?: return packages
    val info = try {
        getPackageInfo(candidate, 0)
    } catch (_: PackageManager.NameNotFoundException) {
        return null
    }
    return packages.takeIf { info.applicationInfo?.uid == uid && info.sharedUserId == null }
}
