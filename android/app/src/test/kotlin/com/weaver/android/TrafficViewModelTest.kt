package com.weaver.android

import com.weaver.model.Connection
import com.weaver.traffic.Filter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Before
import com.weaver.traffic.GroupBy
import com.weaver.traffic.TrafficQuery
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class TrafficViewModelTest {
    private val rows = MutableStateFlow(sampleConnections)
    private lateinit var model: TrafficViewModel

    @Before fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        model = TrafficViewModel(object : InspectorSession {
            override val records = rows
            override suspend fun loadSamples() { rows.value = sampleConnections }
            override suspend fun clearSamples() { rows.value = emptyList() }
        })
    }

    @After fun tearDown() {
        Dispatchers.resetMain()
    }

    @Test fun selectedDetailsFollowUpdatesAndDisappearOnDelete() {
        val row = model.state.value.groups.first().rows.first()
        model.select(row)
        rows.value = listOf(sampleConnections.single { it.id == row.id }.copy(bytesReceived = 12345))
        assertEquals(12345L, model.state.value.selected?.received)
        rows.value = emptyList<Connection>()
        assertNull(model.state.value.selected)
        assertEquals(false, model.state.value.hasRecords)
    }

    @Test fun backPreservesFilteredDomainList() {
        model.update(TrafficQuery("images", GroupBy.DOMAIN, Filter.TCP))
        val list = model.state.value
        val row = list.groups.single().rows.last()
        model.select(row)
        assertEquals(row, model.state.value.selected)
        model.select(null)
        assertEquals(list, model.state.value)
    }

    @Test fun clearingEmptySearchReturnsAllSamples() {
        model.update(TrafficQuery("missing.example"))
        assertEquals(emptyList<Any>(), model.state.value.groups)
        model.update(TrafficQuery())
        assertEquals(sampleConnections.size, model.state.value.groups.sumOf { it.rows.size })
        assertNull(model.state.value.selected)
    }
}
