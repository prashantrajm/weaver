package com.weaver.android

import androidx.lifecycle.ViewModel
import com.weaver.model.Connection
import com.weaver.traffic.TrafficGroup
import com.weaver.traffic.TrafficQuery
import com.weaver.traffic.TrafficRow
import com.weaver.traffic.traffic
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

data class TrafficState(
    val query: TrafficQuery,
    val groups: List<TrafficGroup>,
    val selected: TrafficRow? = null,
)

class TrafficViewModel(private val records: List<Connection> = sampleConnections) : ViewModel() {
    private val mutableState = MutableStateFlow(listState(TrafficQuery()))
    val state = mutableState.asStateFlow()

    private fun listState(query: TrafficQuery) = TrafficState(query, records.traffic(query))

    fun update(query: TrafficQuery) {
        mutableState.value = listState(query)
    }

    fun select(row: TrafficRow?) {
        mutableState.value = state.value.copy(selected = row)
    }
}
