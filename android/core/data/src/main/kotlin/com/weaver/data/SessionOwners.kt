package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.Owner

/** Used serially by the writer. Resolve only supplied UIDs, never historical rows on read. */
internal class SessionOwners(private val packagesForUid: (Int) -> Array<String>?) {
    private data class Entry(val owner: Owner, val created: Long)
    private val cache = mutableMapOf<Int, Entry>()

    fun resolve(row: Connection): Connection {
        val owner = row.owner ?: return row
        if (owner.packageName != null) return row
        val now = System.nanoTime()
        val resolved = cache[owner.uid]?.takeIf { now - it.created < 60_000_000_000L }?.owner ?: run {
            val name = try {
                packagesForUid(owner.uid)?.singleOrNull()?.takeIf { it.isNotBlank() }
            } catch (_: SecurityException) {
                null
            }
            // Multiple visible packages share the same UID. Keep just the UID in that case.
            Owner(owner.uid, name).also { cache[owner.uid] = Entry(it, now) }
        }
        return if (resolved == owner) row else row.copy(owner = resolved)
    }
}
