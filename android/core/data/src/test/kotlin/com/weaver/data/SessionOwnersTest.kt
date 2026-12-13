package com.weaver.data

import com.weaver.model.Connection
import com.weaver.model.Endpoint
import com.weaver.model.Owner
import com.weaver.model.Transport
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class SessionOwnersTest {
    private val row = Connection(1, Transport.TCP, Endpoint("::1", 5555), Endpoint("2001:db8::1", 443), 0)

    @Test fun unknownAndExplicitOwnersNeverTriggerLookup() {
        val owners = SessionOwners { error("Unexpected lookup") }
        val supplied = row.copy(owner = Owner(10100, "example.app"))
        assertSame(row, owners.resolve(row))
        assertSame(supplied, owners.resolve(supplied))
    }

    @Test fun unavailableOrSharedPackageRetainsOnlyUid() {
        val owners = SessionOwners { uid ->
            when (uid) {
                1 -> null
                2 -> emptyArray()
                3 -> arrayOf("app.one", "app.two")
                else -> throw SecurityException()
            }
        }
        for (uid in 1..4) {
            val supplied = row.copy(owner = Owner(uid))
            assertEquals(supplied, owners.resolve(supplied))
        }
    }

    @Test fun lookupsAreCachedOnlyForCurrentSession() {
        var queries = 0
        val connection = row.copy(owner = Owner(10100))
        val lookup = { _: Int -> arrayOf("example.app${++queries}") }
        val owners = SessionOwners(lookup)
        repeat(3) { assertEquals("example.app1", owners.resolve(connection).owner?.packageName) }
        assertEquals("example.app2", SessionOwners(lookup).resolve(connection).owner?.packageName)
        assertEquals(2, queries)
    }
}
