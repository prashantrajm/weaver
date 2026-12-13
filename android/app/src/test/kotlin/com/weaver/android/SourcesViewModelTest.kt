package com.weaver.android

import com.weaver.android.traffic.FirstFlow
import com.weaver.android.traffic.SourceViewModel
import com.weaver.android.traffic.SourcesViewModel
import com.weaver.data.HistoryScope
import com.weaver.model.Connection
import com.weaver.model.ExchangeHint
import com.weaver.traffic.Filter
import com.weaver.traffic.RequestItem
import com.weaver.traffic.SourceKey
import com.weaver.traffic.SourceKind
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SourcesViewModelTest {
    private val rows = MutableStateFlow(sampleConnections)
    private val hints = MutableStateFlow(emptyList<ExchangeHint>())
    private val started = MutableStateFlow<Long?>(null)
    private val cleared = mutableListOf<HistoryScope>()
    private val pins = object : Pins {
        val values = MutableStateFlow(emptySet<SourceKey>())
        override val pins: StateFlow<Set<SourceKey>> = values
        override fun pin(key: SourceKey, pin: Boolean) {
            values.value = if (pin) values.value + key else values.value - key
        }
    }
    private val session = object : InspectorSession {
        override val records = rows
        override val hints = this@SourcesViewModelTest.hints
        override val startedAt = started
        override suspend fun clear(scope: HistoryScope) {
            cleared += scope
            rows.value = if (scope is HistoryScope.App) rows.value.filter { it.owner?.uid != scope.uid } else emptyList()
        }
    }

    @Before fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After fun tearDown() = Dispatchers.resetMain()

    private fun <T> StateFlow<T>.await(predicate: (T) -> Boolean): T = runBlocking { withTimeout(5_000) { first(predicate) } }

    @Test fun homeListsAppsThenDomainsAndFollowsSearch() {
        val model = SourcesViewModel(session, pins)
        val apps = model.state.await { !it.loading }
        assertEquals(setOf("example.reader", "example.weather", "Unknown app"), apps.sources.map { it.title }.toSet())
        assertNull(apps.firstFlow)
        model.show(SourceKind.DOMAIN)
        model.state.await { state -> state.sources.any { it.key.kind == SourceKind.DOMAIN } }
        model.search("images")
        val found = model.state.await { it.sources.size == 1 }
        assertEquals("images.example", found.sources.single().title)
        model.search("")
        model.state.await { it.sources.size == 4 }
    }

    @Test fun pinnedSourcesLeadAndFirstFlowFollowsCapture() {
        val model = SourcesViewModel(session, pins)
        val weather = model.state.await { !it.loading }.sources.single { it.title == "example.weather" }
        model.pin(weather)
        assertEquals("example.weather", model.state.await { it.sources.first().pinned }.sources.first().title)
        started.value = 4_500
        assertEquals(FirstFlow.DETECTED, model.state.await { it.firstFlow != null }.firstFlow)
        started.value = 9_000
        assertEquals(FirstFlow.WAITING, model.state.await { it.firstFlow == FirstFlow.WAITING }.firstFlow)
    }

    @Test fun sourceDetailListsRequestsAndClearsOnlyItsApp() {
        hints.value = listOf(ExchangeHint(70, 4, "GET", "http://images.example/a.png", 200, "Content-Type: image/png", 4_100, 512))
        val model = SourceViewModel(session, SourceKey.app(10101), pins)
        val state = model.state.await { !it.loading }
        assertEquals(listOf("x70", "c1"), state.items.map { it.key })
        assertEquals("image/png", (state.items.first() as RequestItem.Http).contentType)
        model.filter(Filter.IMAGES)
        assertEquals(listOf("x70"), model.state.await { it.items.size == 1 }.items.map { it.key })
        var done = false
        model.clear { done = true }
        assertEquals(listOf<HistoryScope>(HistoryScope.App(10101)), cleared)
        assertTrue(done)
        assertNull(model.state.await { it.summary == null }.summary)
    }

    @Test fun unknownOwnersCannotBeClearedByApp() {
        assertNull(SourceViewModel(session, SourceKey.app(null), pins).clearScope)
        assertEquals(HistoryScope.Domain("news.example"), SourceViewModel(session, SourceKey.domain("news.example"), pins).clearScope)
    }

    @Test fun storageFailureIsReportedNotThrown() {
        val broken = object : InspectorSession {
            override val records = kotlinx.coroutines.flow.flow<List<Connection>> { error("disk") }
            override suspend fun clear(scope: HistoryScope) = Unit
        }
        val model = SourcesViewModel(broken, pins)
        assertTrue(model.state.await { !it.loading }.storageError)
    }
}
