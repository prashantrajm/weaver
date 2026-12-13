package com.weaver.traffic

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.ExchangeHint
import com.weaver.model.Owner
import com.weaver.model.Transport
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SourcesTest {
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

    @Test fun appSourcesAreNewestFirstAndCountTheirConnections() {
        val sources = records.sources(SourceKind.APP)
        assertEquals(listOf("Unknown app", "example.reader"), sources.map { it.title })
        assertEquals(2, sources.last().connections)
        assertEquals(2, sources.last().related)
        assertEquals("example.reader", sources.last().packageName)
        assertEquals(2, sources.last().encrypted)
    }

    @Test fun domainSourcesUseTheCanonicalHostAcrossApps() {
        val api = records.sources(SourceKind.DOMAIN).first()
        assertEquals(SourceKey.domain("api.example"), api.key)
        assertEquals(2, api.connections)
        assertEquals(2, api.related)
        assertNull(api.packageName)
        assertEquals(listOf(2L, 1L), records.requests(api.key).map { (it as RequestItem.Stream).connection.id })
    }

    @Test fun pinnedSourcesComeFirst() {
        val pinned = setOf(SourceKey.app(10))
        val sources = records.sources(SourceKind.APP, pinned = pinned)
        assertEquals("example.reader", sources.first().title)
        assertEquals(true, sources.first().pinned)
    }

    @Test fun conflictingPackagesKeepTheUidTitle() {
        val other = third.copy(owner = Owner(10, "example.other"))
        val source = listOf(first, other).sources(SourceKind.APP).single()
        assertEquals("UID 10", source.title)
        assertNull(source.packageName)
        assertEquals(10, source.key.uid)
    }

    @Test fun searchMatchesMetadataUrlsOrFullTextHits() {
        val hint = ExchangeHint(8, 3, "GET", "https://cdn.example/needle.png", 200, null)
        val hints = mapOf(3L to listOf(hint))
        assertEquals(listOf("example.reader"), records.sources(SourceKind.APP, hints, " READER ").map { it.title })
        assertEquals(listOf("cdn.example"), records.sources(SourceKind.DOMAIN, hints, "needle").map { it.title })
        assertEquals(listOf("cdn.example"), records.sources(SourceKind.DOMAIN, hints, "header-only", setOf(8L)).map { it.title })
        assertEquals(emptyList<SourceSummary>(), records.sources(SourceKind.DOMAIN, hints, "missing"))
    }

    @Test fun connectionsWithExchangesListTheirRequestsInstead() {
        val decrypted = first.copy(label = ConnectionLabel.DECRYPTED)
        val hints = mapOf(1L to listOf(
            ExchangeHint(8, 1, "GET", "https://api.example/items?page=2", 200, "Content-Type: application/json; charset=utf-8", 500, 42),
            ExchangeHint(9, 1, "POST", "https://api.example/items", null, null, 600),
        ))
        val items = listOf(decrypted, third).requests(SourceKey.app(10), hints)
        assertEquals(listOf("x9", "c3", "x8").sorted(), items.map { it.key }.sorted())
        assertEquals("x9", items.first().key)
        val get = items.filterIsInstance<RequestItem.Http>().single { it.exchangeId == 8L }
        assertEquals("/items?page=2", get.path)
        assertEquals("api.example", get.host)
        assertEquals("application/json", get.contentType)
        assertEquals(42L, get.responseBytes)
        assertEquals("example.reader", get.app)
    }

    @Test fun filtersAndSearchMustMatchTheSameExchange() {
        val json = ExchangeHint(8, 1, "GET", "https://api.example/items", 404,
            "Content-Type: application/problem+json; charset=utf-8")
        val image = json.copy(id = 9, status = 503, responseHeaders = "Content-Type: image/png")
        val hints = mapOf(1L to listOf(json, image))
        val source = SourceKey.app(10)
        fun matches(filter: Filter, hit: Long) =
            records.requests(source, hints, filter, "needle", setOf(hit)).map { it.key }
        assertEquals(listOf("x8"), matches(Filter.JSON, 8))
        assertEquals(emptyList<String>(), matches(Filter.IMAGES, 8))
        assertEquals(listOf("x9"), matches(Filter.IMAGES, 9))
        assertEquals(emptyList<String>(), matches(Filter.CLIENT_ERROR, 9))
        assertEquals(listOf("x9"), matches(Filter.SERVER_ERROR, 9))
        assertEquals(listOf("x8"), matches(Filter.HTTPS, 8))
        assertEquals(emptyList<String>(), matches(Filter.WS, 8))
    }

    @Test fun connectionFiltersApplyToStreams() {
        assertEquals(listOf("c1"), records.requests(SourceKey.domain("api.example"), filter = Filter.TCP).map { it.key })
        assertEquals(listOf("c2"), records.requests(SourceKey.domain("api.example"), filter = Filter.FAILED).map { it.key })
        assertEquals(emptyList<RequestItem>(), records.requests(SourceKey.app(10), filter = Filter.UDP))
        assertEquals(2, records.requests(SourceKey.app(10), filter = Filter.PASSTHROUGH).size)
        assertEquals(emptyList<RequestItem>(), records.requests(SourceKey.app(10), filter = Filter.JSON))
    }

    @Test fun keysRoundTripThroughText() {
        for (key in listOf(SourceKey.app(10), SourceKey.app(null), SourceKey.domain("[2001:db8::1]"))) {
            assertEquals(key, SourceKey.decode(key.encode()))
        }
        assertNull(SourceKey.decode("APP:"))
        assertNull(SourceKey.decode("OTHER:x"))
        assertNull(SourceKey.app(null).uid)
    }
}
