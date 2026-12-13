package com.weaver.traffic

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Transport

enum class GroupBy { APP, DOMAIN }

enum class Filter { ALL, TCP, UDP, PASSTHROUGH, FAILED }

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
    val sent: Long,
    val received: Long,
    val durationMillis: Long?,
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
    sent = bytesSent,
    received = bytesReceived,
    durationMillis = durationMillis,
)

private fun Connection.matches(filter: Filter) = when (filter) {
    Filter.ALL -> true
    Filter.TCP -> transport == Transport.TCP
    Filter.UDP -> transport == Transport.UDP
    Filter.PASSTHROUGH -> label == ConnectionLabel.PASSTHROUGH
    Filter.FAILED -> when (label) {
        ConnectionLabel.FAILED, ConnectionLabel.PROTOCOL_ERROR, ConnectionLabel.UPSTREAM_CERT_INVALID,
        ConnectionLabel.CA_REJECTED, ConnectionLabel.SUSPECTED_PINNING -> true
        else -> false
    }
}

/** Preserve newest-first order both between groups and within each group. */
fun List<Connection>.traffic(query: TrafficQuery): List<TrafficGroup> {
    val term = query.search.trim()
    val rows = asSequence()
        .filter { it.matches(query.filter) }
        .filter { c ->
            term.isEmpty() || listOfNotNull(
                c.domainGroup, c.dnsName, c.owner?.packageName, c.appGroup?.toString(),
                c.local.address, c.remote.address, c.alpn,
            ).any { it.contains(term, ignoreCase = true) }
        }
        .sortedWith(compareByDescending<Connection> { it.startedAtMillis }.thenByDescending { it.id })
        .toList()
    return when (query.groupBy) {
        GroupBy.DOMAIN -> rows.groupBy { it.domainGroup }.map { (domain, items) ->
            TrafficGroup(domain, items.map { it.toRow() })
        }
        GroupBy.APP -> rows.groupBy { it.appGroup }.map { (uid, items) ->
            val packages = items.mapNotNull { it.owner?.packageName }.distinct()
            val title = packages.singleOrNull() ?: uid?.let { "UID $it" } ?: "Unknown app"
            TrafficGroup(title, items.map { it.toRow() })
        }
    }
}
