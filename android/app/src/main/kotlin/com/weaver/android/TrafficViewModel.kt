package com.weaver.android

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.weaver.model.Connection
import com.weaver.traffic.ExchangeRow
import com.weaver.traffic.TrafficGroup
import com.weaver.traffic.TrafficQuery
import com.weaver.traffic.TrafficRow
import com.weaver.traffic.toRow
import com.weaver.model.Exchange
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
    val firstFlow: String? = null,
    val hasRecords: Boolean = false,
    val loading: Boolean = true,
    val storageError: Boolean = false,
    /** Requests on the selected connection, oldest first. */
    val exchanges: List<ExchangeRow> = emptyList(),
)

internal class TrafficViewModel(private val session: InspectorSession) : ViewModel() {
    private var records = emptyList<Connection>()
    private val mutableState = MutableStateFlow(TrafficState())
    val state = mutableState.asStateFlow()
    private var hints = emptyMap<Long, List<com.weaver.model.ExchangeHint>>()
    private var hits = emptySet<Long>()
    private var searchJob: Job? = null
    private var observation: Job? = null
    private var exchangeObservation: Job? = null

    init {
        observe()
    }

    fun observe() {
        observation?.cancel()
        mutableState.value = state.value.copy(loading = true, storageError = false)
        observation = viewModelScope.launch {
            kotlinx.coroutines.flow.combine(session.records, session.hints, session.startedAt) { rows, details, start ->
                Triple(rows, details.groupBy { it.connectionId }, start)
            }.catch {
                mutableState.value = state.value.copy(loading = false, storageError = true, selected = null)
            }.collect { (rows, details, start) ->
                hints = details
                records = rows
                val previous = state.value
                val selected = previous.selected?.let { row -> rows.find { it.id == row.id }?.toRow() }
                mutableState.value = TrafficState(
                    query = previous.query,
                    groups = rows.traffic(previous.query, hints, hits),
                    selected = selected,
                    firstFlow = when {
                        start == null -> null
                        rows.any { it.startedAtMillis >= start && it.label == com.weaver.model.ConnectionLabel.DECRYPTED && !details[it.id].isNullOrEmpty() } -> "HTTPS request decrypted"
                        rows.any { it.startedAtMillis >= start } -> "Traffic detected"
                        else -> "Waiting for traffic"
                    },
                    hasRecords = rows.isNotEmpty(),
                    loading = false,
                    exchanges = if (selected != null) previous.exchanges else emptyList(),
                )
                if (selected == null) observeExchanges(null)
            }
        }
    }

    fun clear() {
        if (state.value.loading || !state.value.hasRecords) return
        mutableState.value = TrafficState()
        viewModelScope.launch {
            try {
                session.clear()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                mutableState.value = state.value.copy(loading = false, storageError = true)
            }
        }
    }

    fun update(query: TrafficQuery) {
        val changed = query.search != state.value.query.search
        if (changed) {
            searchJob?.cancel()
            hits = emptySet()
        }
        mutableState.value = state.value.copy(query = query, groups = records.traffic(query, hints, hits), selected = null)
        if (changed && query.search.isNotBlank()) searchJob = viewModelScope.launch {
            kotlinx.coroutines.delay(150)
            session.matches(query.search).catch { emit(emptySet()) }.collect {
                hits = it
                val current = state.value
                mutableState.value = current.copy(groups = records.traffic(current.query, hints, hits))
            }
        }
        observeExchanges(null)
    }

    fun select(row: TrafficRow?) {
        val changed = row?.id != state.value.selected?.id
        mutableState.value = state.value.copy(selected = row, exchanges = if (changed) emptyList() else state.value.exchanges)
        if (changed) observeExchanges(row?.id)
    }

    private fun observeExchanges(connectionId: Long?) {
        exchangeObservation?.cancel()
        exchangeObservation = null
        if (connectionId == null) {
            if (state.value.exchanges.isNotEmpty()) mutableState.value = state.value.copy(exchanges = emptyList())
            return
        }
        exchangeObservation = viewModelScope.launch {
            session.exchanges(connectionId).catch { emit(emptyList()) }.collect { rows ->
                if (state.value.selected?.id == connectionId) {
                    mutableState.value = state.value.copy(exchanges = rows.map(Exchange::toRow))
                }
            }
        }
    }

    suspend fun body(exchange: Long, response: Boolean): ByteArray? = session.body(exchange, response)

    suspend fun messages(exchange: Long) = session.messages(exchange)
}
