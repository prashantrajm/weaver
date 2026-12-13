package com.weaver.model

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ConnectionTest {
    private val opened = Connection(
        id = 1,
        transport = Transport.TCP,
        local = Endpoint("::1", 50000),
        remote = Endpoint("2001:db8::1", 443),
        startedAtMillis = 1000,
    )

    @Test fun hostEvidenceUpdatesGroupingWithoutChangingEarlierSnapshots() {
        val resolved = opened.copy(dnsName = "DNS.Example.")
        val named = resolved.copy(serverName = "API.Example.")
        assertEquals("api.example", named.domainGroup)
        assertEquals("dns.example", resolved.domainGroup)
        assertEquals("dns.example", named.copy(serverName = " ").domainGroup)
        assertEquals("2001:db8::1", opened.domainGroup)
    }

    @Test fun sharedUidStaysDistinctFromUnknown() {
        val shared = opened.copy(owner = Owner(1000))
        val identified = shared.copy(owner = Owner(1000, "example.app"))
        assertEquals(1000, shared.appGroup)
        assertEquals(shared.appGroup, identified.appGroup)
        assertNull(opened.appGroup)
    }

    @Test fun zeroDurationIsDistinctFromInFlight() {
        val closed = opened.copy(durationMillis = 0, label = ConnectionLabel.PASSTHROUGH)
        assertEquals(0L, closed.durationMillis)
        assertNull(opened.durationMillis)
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsNegativeDuration() {
        opened.copy(durationMillis = -1)
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsInvalidPorts() {
        Endpoint("::1", 65536)
    }
}
