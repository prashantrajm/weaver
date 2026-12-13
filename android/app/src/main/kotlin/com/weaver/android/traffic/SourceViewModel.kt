package com.weaver.android.traffic

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.weaver.android.InspectorSession
import com.weaver.android.Pins
import com.weaver.data.HistoryScope
import com.weaver.traffic.Filter
import com.weaver.traffic.RequestItem
import com.weaver.traffic.SourceKey
import com.weaver.traffic.SourceKind
import com.weaver.traffic.SourceSummary
import com.weaver.traffic.requests
import com.weaver.traffic.summary
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

internal data class SourceState(
    /** Null once the source has no loaded records, for example after clearing it. */
    val summary: SourceSummary? = null,
    val items: List<RequestItem> = emptyList(),
    val loading: Boolean = true,
    val storageError: Boolean = false,
)

/** One app or domain and its requests, newest first. Scoped to its back stack entry. */
internal class SourceViewModel(
    private val session: InspectorSession,
    val key: SourceKey,
    private val pins: Pins,
) : ViewModel() {
    private val mutableFilter = MutableStateFlow(Filter.ALL)
    val filter: StateFlow<Filter> = mutableFilter.asStateFlow()

    private val mutableSearch = MutableStateFlow("")
    val search: StateFlow<String> = mutableSearch.asStateFlow()

    private val failed = MutableStateFlow(false)

    val state: StateFlow<SourceState> =
        combine(session.snapshots(), mutableFilter, mutableSearch, session.hits(mutableSearch), pins.pins) { result, filter, search, hits, pinned ->
            val snapshot = result.getOrNull() ?: return@combine SourceState(loading = false, storageError = true)
            SourceState(
                summary = snapshot.records.summary(key, snapshot.hints, key in pinned),
                items = snapshot.records.requests(key, snapshot.hints, filter, search, hits),
                loading = false,
            )
        }
            .combine(failed) { state, failed -> if (failed) state.copy(storageError = true) else state }
            .flowOn(Dispatchers.Default)
            .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), SourceState())

    /** What clearing this source deletes. Null for connections with no known owner. */
    val clearScope: HistoryScope? = when (key.kind) {
        SourceKind.APP -> key.uid?.let { HistoryScope.App(it) }
        SourceKind.DOMAIN -> HistoryScope.Domain(key.value)
    }

    fun filter(value: Filter) {
        mutableFilter.value = value
    }

    fun search(text: String) {
        mutableSearch.value = text
    }

    fun togglePin() = pins.pin(key, key !in pins.pins.value)

    /** Deletes this source's history. Callers confirm first and allow this only while capture is stopped. */
    fun clear(done: () -> Unit) {
        val scope = clearScope ?: return
        viewModelScope.launch {
            try {
                session.clear(scope)
                done()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                failed.value = true
            }
        }
    }
}
