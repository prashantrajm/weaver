package com.weaver.traffic

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Transport
import com.weaver.model.ExchangeHint

enum class GroupBy { APP, DOMAIN }

enum class Filter { ALL, HTTP, HTTPS, WS, JSON, IMAGES, CLIENT_ERROR, SERVER_ERROR, FAILED, PASSTHROUGH, TCP, UDP }

/** Recorded transfer evidence only. Byte counts cannot establish a TLS failure. */
enum class FailureDetail {
    NO_TRANSFER, SENT_ONLY, RECEIVED_DATA, CERTIFICATE_REJECTED,
    POSSIBLE_PINNING, PROTOCOL_ERROR, INVALID_SERVER_CERTIFICATE,
}

private val Connection.failureDetail: FailureDetail?
    get() = when (label) {
        ConnectionLabel.FAILED -> when {
            bytesReceived > 0 -> FailureDetail.RECEIVED_DATA
            bytesSent > 0 -> FailureDetail.SENT_ONLY
            else -> FailureDetail.NO_TRANSFER
        }
        ConnectionLabel.CA_REJECTED -> FailureDetail.CERTIFICATE_REJECTED
        ConnectionLabel.SUSPECTED_PINNING -> FailureDetail.POSSIBLE_PINNING
        ConnectionLabel.PROTOCOL_ERROR -> FailureDetail.PROTOCOL_ERROR
        ConnectionLabel.UPSTREAM_CERT_INVALID -> FailureDetail.INVALID_SERVER_CERTIFICATE
        ConnectionLabel.IN_PROGRESS, ConnectionLabel.HTTP,
        ConnectionLabel.DECRYPTED, ConnectionLabel.PASSTHROUGH, ConnectionLabel.QUIC_BLOCKED,
        ConnectionLabel.LEARNED_PASSTHROUGH, ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY -> null
    }

data class TrafficQuery(
    val search: String = "",
    val groupBy: GroupBy = GroupBy.APP,
    val filter: Filter = Filter.ALL,
)

data class TrafficGroup(val title: String, val rows: List<TrafficRow>)

data class TrafficRow(
    val id: Long,
    val domain: String,
    val app: String,
    val uid: Int?,
    val dnsHint: Boolean,
    val protocol: String,
    val remote: String,
    val local: String,
    val label: ConnectionLabel,
    val failure: FailureDetail?,
    val sent: Long,
    val received: Long,
    val durationMillis: Long?,
    val summary: String? = null,
)

private fun Endpoint.display() = if (':' in address) "[$address]:$port" else "$address:$port"

fun Connection.toRow() = TrafficRow(
    id = id,
    domain = domainGroup,
    uid = owner?.uid,
    dnsHint = !dnsName.isNullOrBlank() && serverName.isNullOrBlank(),
    app = owner?.packageName ?: owner?.let { "UID ${it.uid}" } ?: "Unknown app",
    protocol = listOfNotNull(transport.name, alpn).joinToString(" · "),
    remote = remote.display(),
    local = local.display(),
    label = label,
    failure = failureDetail,
    sent = bytesSent,
    received = bytesReceived,
    durationMillis = durationMillis,
)

private fun ExchangeHint.matches(filter: Filter) = when (filter) {
    Filter.HTTP -> url.startsWith("http://", true)
    Filter.HTTPS -> url.startsWith("https://", true)
    Filter.WS -> status == 101
    Filter.JSON -> headerValue(responseHeaders, "Content-Type")?.substringBefore(';')?.trim()?.lowercase()
        ?.let { it.endsWith("/json") || it.endsWith("+json") } == true
    Filter.IMAGES -> headerValue(responseHeaders, "Content-Type")?.startsWith("image/", true) == true
    Filter.CLIENT_ERROR -> (status ?: 0) in 400..499
    Filter.SERVER_ERROR -> (status ?: 0) in 500..599
    else -> true
}

private fun Connection.matches(filter: Filter) = when (filter) {
    Filter.HTTP -> label == ConnectionLabel.HTTP
    Filter.HTTPS -> label == ConnectionLabel.DECRYPTED
    Filter.WS, Filter.JSON, Filter.IMAGES, Filter.CLIENT_ERROR, Filter.SERVER_ERROR -> false
    Filter.ALL -> true
    Filter.TCP -> transport == Transport.TCP
    Filter.UDP -> transport == Transport.UDP
    Filter.PASSTHROUGH -> label == ConnectionLabel.PASSTHROUGH || label == ConnectionLabel.LEARNED_PASSTHROUGH ||
        label == ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY
    Filter.FAILED -> failureDetail != null
}

/** Preserve newest-first order both between groups and within each group. */
fun List<Connection>.traffic(
    query: TrafficQuery,
    hints: Map<Long, List<ExchangeHint>> = emptyMap(),
    hits: Set<Long> = emptySet(),
): List<TrafficGroup> {
    val summaries = mutableMapOf<Long, String>()
    fun Connection.present() = toRow().copy(summary = summaries[id])
    val term = query.search.trim()
    val rows = asSequence()
        .filter { c ->
            val metadata = term.isEmpty() || listOfNotNull(
                c.domainGroup, c.dnsName, c.owner?.packageName, c.appGroup?.toString(),
                c.local.address, c.remote.address, c.alpn,
            ).any { it.contains(term, ignoreCase = true) }
            val exchanges = hints[c.id].orEmpty()
            val match = exchanges.firstOrNull { (metadata || it.id in hits) && it.matches(query.filter) }
            if (match != null) summaries[c.id] = "${match.method} · ${match.status ?: "…"} · ${match.url.substringAfter("://").substringAfter('/', "").take(100)}"
            when (query.filter) {
                Filter.WS, Filter.JSON, Filter.IMAGES, Filter.CLIENT_ERROR, Filter.SERVER_ERROR -> match != null
                Filter.HTTP, Filter.HTTPS -> match != null || (metadata && exchanges.isEmpty() && c.matches(query.filter))
                else -> c.matches(query.filter) && (metadata || match != null)
            }
        }
        .sortedWith(compareByDescending<Connection> { it.startedAtMillis }.thenByDescending { it.id })
        .toList()
    return when (query.groupBy) {
        GroupBy.DOMAIN -> rows.groupBy { it.domainGroup }.map { (domain, items) ->
            TrafficGroup(domain, items.map { it.present() })
        }
        GroupBy.APP -> rows.groupBy { it.appGroup }.map { (uid, items) ->
            val packages = items.mapNotNull { it.owner?.packageName }.distinct()
            val title = packages.singleOrNull() ?: uid?.let { "UID $it" } ?: "Unknown app"
            TrafficGroup(title, items.map { it.present() })
        }
    }
}
