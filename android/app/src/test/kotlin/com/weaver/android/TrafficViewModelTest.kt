package com.weaver.android

import com.weaver.traffic.Filter
import com.weaver.traffic.GroupBy
import com.weaver.traffic.TrafficQuery
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TrafficViewModelTest {
    private val model = TrafficViewModel()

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
