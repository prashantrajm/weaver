package com.weaver.android.traffic

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.weaver.android.InspectorSession
import com.weaver.android.Pins
import com.weaver.data.HistoryScope
import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.ExchangeHint
import com.weaver.traffic.SourceKind
import com.weaver.traffic.SourceSummary
import com.weaver.traffic.sources
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** What the capture so far has shown, for the first-run "it works" line. */
internal enum class FirstFlow(val text: String) {
    WAITING("Waiting for traffic"),
    DETECTED("Traffic detected"),
    DECRYPTED("HTTPS request decrypted"),
}

internal data class SourcesState(
    val sources: List<SourceSummary> = emptyList(),
    val hasRecords: Boolean = false,
    val loading: Boolean = true,
    val storageError: Boolean = false,
    /** Null when no capture has started in this process. */
    val firstFlow: FirstFlow? = null,
)

/** Loaded records with exchange hints grouped by connection. */
internal data class Snapshot(
    val records: List<Connection>,
    val hints: Map<Long, List<ExchangeHint>>,
    val startedAt: Long?,
)

/** Records and hints as one stream, with storage failures as a failed result rather than a crash. */
internal fun InspectorSession.snapshots(): Flow<Result<Snapshot>> =
    combine(records, hints, startedAt) { rows, hints, start -> Snapshot(rows, hints.groupBy { it.connectionId }, start) }
        .map { Result.success(it) }
        .catch { if (it is CancellationException) throw it else emit(Result.failure(it)) }

/** Full-text exchange hits for [terms], debounced. Empty while a new term is pending. */
@OptIn(ExperimentalCoroutinesApi::class)
internal fun InspectorSession.hits(terms: Flow<String>): Flow<Set<Long>> =
    terms.map { it.trim() }.distinctUntilChanged().flatMapLatest { term ->
        if (term.isEmpty()) flowOf(emptySet()) else flow {
            emit(emptySet())
            delay(150)
            emitAll(matches(term).catch { emit(emptySet()) })
        }
    }

/**
 * The Traffic home: one row per app or domain. Search and grouping are plain
 * state so the text field never waits on list computation.
 */
@OptIn(ExperimentalCoroutinesApi::class)
internal class SourcesViewModel(private val session: InspectorSession, private val pins: Pins) : ViewModel() {
    private val mutableKind = MutableStateFlow(SourceKind.APP)
    val kind: StateFlow<SourceKind> = mutableKind.asStateFlow()

    private val mutableSearch = MutableStateFlow("")
    val search: StateFlow<String> = mutableSearch.asStateFlow()

    private val attempt = MutableStateFlow(0)
    private val failed = MutableStateFlow(false)

    val state: StateFlow<SourcesState> = attempt
        .flatMapLatest { session.snapshots() }
        .let { data ->
            combine(data, mutableKind, mutableSearch, session.hits(mutableSearch), pins.pins) { result, kind, search, hits, pinned ->
                val snapshot = result.getOrNull() ?: return@combine SourcesState(loading = false, storageError = true)
                SourcesState(
                    sources = snapshot.records.sources(kind, snapshot.hints, search, hits, pinned),
                    hasRecords = snapshot.records.isNotEmpty(),
                    loading = false,
                    firstFlow = snapshot.firstFlow(),
                )
            }
        }
        .combine(failed) { state, failed -> if (failed) state.copy(storageError = true) else state }
        .flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), SourcesState())

    fun show(kind: SourceKind) {
        mutableKind.value = kind
    }

    fun search(text: String) {
        mutableSearch.value = text
    }

    fun retry() {
        failed.value = false
        attempt.value++
    }

    fun pin(summary: SourceSummary) = pins.pin(summary.key, !summary.pinned)

    /** Deletes all history. Callers confirm first and allow this only while capture is stopped. */
    fun clearAll() {
        viewModelScope.launch {
            try {
                session.clear(HistoryScope.All)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                failed.value = true
            }
        }
    }
}

private fun Snapshot.firstFlow(): FirstFlow? {
    val start = startedAt ?: return null
    return when {
        records.any { it.startedAtMillis >= start && it.label == ConnectionLabel.DECRYPTED && !hints[it.id].isNullOrEmpty() } -> FirstFlow.DECRYPTED
        records.any { it.startedAtMillis >= start } -> FirstFlow.DETECTED
        else -> FirstFlow.WAITING
    }
}
