package com.weaver.traffic

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Owner
import com.weaver.model.Transport
import org.junit.Assert.assertEquals
import org.junit.Test

class TrafficTest {
    private val first = Connection(
        1, Transport.TCP, Endpoint("::1", 8000), Endpoint("2001:db8::1", 443), 100,
        owner = Owner(10, "example.reader"), serverName = "Api.Example.",
        label = ConnectionLabel.PASSTHROUGH,
    )
    private val second = first.copy(
        id = 2, owner = null, startedAtMillis = 300, transport = Transport.UDP,
        label = ConnectionLabel.FAILED, serverName = "api.example",
    )
    private val third = first.copy(id = 3, startedAtMillis = 200, serverName = "cdn.example")
    private val records = listOf(first, second, third)

    @Test fun appGroupsAndRowsUseNewestFirstOrder() {
        val groups = records.traffic(TrafficQuery())
        assertEquals(listOf("Unknown app", "example.reader"), groups.map { it.title })
        assertEquals(listOf(3L, 1L), groups.last().rows.map { it.id })
    }

    @Test fun domainGroupingUsesCanonicalHostAcrossApps() {
        val groups = records.traffic(TrafficQuery(groupBy = GroupBy.DOMAIN))
        assertEquals(listOf(2L, 1L), groups.first().rows.map { it.id })
    }

    @Test fun filtersAndSearchIntersect() {
        assertEquals(1L, records.traffic(TrafficQuery(" API ", filter = Filter.TCP)).single().rows.single().id)
        assertEquals(2L, records.traffic(TrafficQuery("db8", filter = Filter.FAILED)).single().rows.single().id)
        assertEquals(emptyList<TrafficGroup>(), records.traffic(TrafficQuery("reader", filter = Filter.UDP)))
        assertEquals(2, records.traffic(TrafficQuery(filter = Filter.PASSTHROUGH)).single().rows.size)
    }

    @Test fun conflictingPackagesKeepUidGroup() {
        val other = third.copy(owner = Owner(10, "example.other"))
        assertEquals("UID 10", listOf(first, other).traffic(TrafficQuery()).single().title)
    }

    @Test fun dnsHintNeverReplacesEndpointOrNumericIdentity() {
        val row = first.copy(serverName = null, dnsName = "api.example").toRow()
        assertEquals(true, row.dnsHint)
        assertEquals("api.example", row.domain)
        assertEquals("[2001:db8::1]:443", row.remote)
        assertEquals(10, row.uid)
        assertEquals(false, first.toRow().dnsHint)
    }

    @Test fun ipv6EndpointHasUnambiguousPort() {
        assertEquals("[2001:db8::1]:443", first.toRow().remote)
    }
}
