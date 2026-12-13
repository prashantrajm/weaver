package com.weaver.android

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.weaver.model.Connection
import com.weaver.traffic.TrafficGroup
import com.weaver.traffic.TrafficQuery
import com.weaver.traffic.TrafficRow
import com.weaver.traffic.toRow
import com.weaver.traffic.traffic
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.launch

data class TrafficState(
    val query: TrafficQuery = TrafficQuery(),
    val groups: List<TrafficGroup> = emptyList(),
    val selected: TrafficRow? = null,
    val hasRecords: Boolean = false,
    val loading: Boolean = true,
    val storageError: Boolean = false,
)

internal class TrafficViewModel(private val session: InspectorSession) : ViewModel() {
    private var records = emptyList<Connection>()
    private val mutableState = MutableStateFlow(TrafficState())
    val state = mutableState.asStateFlow()
    private var observation: Job? = null

    init {
        observe()
    }

    fun observe() {
        observation?.cancel()
        mutableState.value = state.value.copy(loading = true, storageError = false)
        observation = viewModelScope.launch {
            session.records.catch {
                mutableState.value = state.value.copy(loading = false, storageError = true, selected = null)
            }.collect { rows ->
                records = rows
                val previous = state.value
                val selected = previous.selected?.let { row -> rows.find { it.id == row.id }?.toRow() }
                mutableState.value = TrafficState(
                    query = previous.query,
                    groups = rows.traffic(previous.query),
                    selected = selected,
                    hasRecords = rows.isNotEmpty(),
                    loading = false,
                )
            }
        }
    }

    fun toggleSamples() {
        if (state.value.loading) return
        val clear = state.value.hasRecords
        mutableState.value = TrafficState()
        viewModelScope.launch {
            try {
                if (clear) session.clearSamples() else session.loadSamples()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                mutableState.value = state.value.copy(loading = false, storageError = true)
            }
        }
    }

    fun update(query: TrafficQuery) {
        mutableState.value = state.value.copy(query = query, groups = records.traffic(query), selected = null)
    }

    fun select(row: TrafficRow?) {
        mutableState.value = state.value.copy(selected = row)
    }
}
