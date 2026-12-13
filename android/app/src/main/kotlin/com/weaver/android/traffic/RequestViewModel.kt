package com.weaver.android.traffic

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.weaver.android.InspectorSession
import com.weaver.data.SocketMessage
import com.weaver.model.Connection
import com.weaver.model.Exchange
import com.weaver.traffic.ExchangeRow
import com.weaver.traffic.TrafficRow
import com.weaver.traffic.headerValue
import com.weaver.traffic.toRow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn

internal data class RequestState(
    val exchange: ExchangeRow? = null,
    val connection: TrafficRow? = null,
    /** Response media type without parameters, when known. */
    val contentType: String? = null,
    val loading: Boolean = true,
)

/** One exchange and the connection it travelled on, live while the response arrives. */
@OptIn(ExperimentalCoroutinesApi::class)
internal class RequestViewModel(private val session: InspectorSession, val exchangeId: Long) : ViewModel() {
    val state: StateFlow<RequestState> = session.exchange(exchangeId)
        .flatMapLatest { exchange ->
            if (exchange == null) flowOf(RequestState(loading = false))
            else session.connection(exchange.connectionId).map { connection -> exchange.state(connection) }
        }
        .catch { if (it is CancellationException) throw it else emit(RequestState(loading = false)) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), RequestState())

    suspend fun body(response: Boolean): ByteArray? = session.body(exchangeId, response)

    suspend fun messages(): List<SocketMessage> = session.messages(exchangeId)
}

private fun Exchange.state(connection: Connection?) = RequestState(
    exchange = toRow(),
    connection = connection?.toRow(),
    contentType = headerValue(responseHeaders, "Content-Type")?.substringBefore(';')?.trim()?.ifEmpty { null },
    loading = false,
)

internal data class ConnectionState(
    val connection: TrafficRow? = null,
    val exchanges: List<ExchangeRow> = emptyList(),
    val loading: Boolean = true,
)

/** One connection's metadata and any requests on it. */
@OptIn(ExperimentalCoroutinesApi::class)
internal class ConnectionViewModel(session: InspectorSession, connectionId: Long) : ViewModel() {
    val state: StateFlow<ConnectionState> = session.connection(connectionId)
        .flatMapLatest { connection ->
            if (connection == null) flowOf(ConnectionState(loading = false))
            else session.exchanges(connectionId).catch { emit(emptyList()) }
                .map { rows -> ConnectionState(connection.toRow(), rows.map(Exchange::toRow), loading = false) }
        }
        .catch { if (it is CancellationException) throw it else emit(ConnectionState(loading = false)) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), ConnectionState())
}
