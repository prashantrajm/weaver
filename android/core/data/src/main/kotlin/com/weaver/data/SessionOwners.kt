package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.Owner

/** Used serially by the writer. Resolve only supplied UIDs, never historical rows on read. */
internal class SessionOwners(private val packagesForUid: (Int) -> Array<String>?) {
    private val cache = mutableMapOf<Int, Owner>()

    fun resolve(row: Connection): Connection {
        val owner = row.owner ?: return row
        if (owner.packageName != null) return row
        val resolved = cache.getOrPut(owner.uid) {
            val name = try {
                packagesForUid(owner.uid)?.singleOrNull()?.takeIf { it.isNotBlank() }
            } catch (_: SecurityException) {
                null
            }
            // Multiple visible packages share the same UID. Keep just the UID in that case.
            Owner(owner.uid, name)
        }
        return if (resolved == owner) row else row.copy(owner = resolved)
    }
}
