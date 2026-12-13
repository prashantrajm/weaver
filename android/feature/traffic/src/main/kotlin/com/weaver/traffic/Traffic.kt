package com.weaver.traffic

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Transport
import com.weaver.model.ExchangeHint

enum class Filter { ALL, HTTP, HTTPS, WS, JSON, IMAGES, CLIENT_ERROR, SERVER_ERROR, FAILED, PASSTHROUGH, TCP, UDP }

/** Recorded transfer evidence only. Byte counts cannot establish a TLS failure. */
enum class FailureDetail {
    NO_TRANSFER, SENT_ONLY, RECEIVED_DATA, CERTIFICATE_REJECTED,
    POSSIBLE_PINNING, PROTOCOL_ERROR, INVALID_SERVER_CERTIFICATE,
}

internal val Connection.failureDetail: FailureDetail?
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

/** Forwarded without reading its contents, by rule, learned result or app configuration. */
val ConnectionLabel.encrypted
    get() = this == ConnectionLabel.PASSTHROUGH || this == ConnectionLabel.LEARNED_PASSTHROUGH ||
        this == ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY

/** Display model for one connection's metadata. */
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
    val startedAtMillis: Long = 0,
)

private fun Endpoint.display() = if (':' in address) "[$address]:$port" else "$address:$port"

fun Connection.toRow() = TrafficRow(
    id = id,
    domain = domainGroup,
    uid = owner?.uid,
    dnsHint = !dnsName.isNullOrBlank() && serverName.isNullOrBlank(),
    app = owner?.packageName ?: owner?.let { "UID ${it.uid}" } ?: UNKNOWN_APP,
    protocol = listOfNotNull(transport.name, alpn).joinToString(" · "),
    remote = remote.display(),
    local = local.display(),
    label = label,
    failure = failureDetail,
    sent = bytesSent,
    received = bytesReceived,
    durationMillis = durationMillis,
    startedAtMillis = startedAtMillis,
)

const val UNKNOWN_APP = "Unknown app"

/** Whether one exchange passes a content filter. Connection-level filters pass every exchange. */
internal fun ExchangeHint.matches(filter: Filter) = when (filter) {
    Filter.HTTP -> url.startsWith("http://", true)
    Filter.HTTPS -> url.startsWith("https://", true)
    Filter.WS -> status == 101
    Filter.JSON -> headerValue(responseHeaders, "Content-Type")?.substringBefore(';')?.trim()?.lowercase()
        ?.let { it.endsWith("/json") || it.endsWith("+json") } == true
    Filter.IMAGES -> headerValue(responseHeaders, "Content-Type")?.startsWith("image/", true) == true
    Filter.CLIENT_ERROR -> (status ?: 0) in 400..499
    Filter.SERVER_ERROR -> (status ?: 0) in 500..599
    Filter.ALL, Filter.FAILED, Filter.PASSTHROUGH, Filter.TCP, Filter.UDP -> true
}

/** Whether a connection passes a connection-level filter. Content filters need an exchange. */
internal fun Connection.matches(filter: Filter) = when (filter) {
    Filter.HTTP -> label == ConnectionLabel.HTTP
    Filter.HTTPS -> label == ConnectionLabel.DECRYPTED
    Filter.WS, Filter.JSON, Filter.IMAGES, Filter.CLIENT_ERROR, Filter.SERVER_ERROR -> false
    Filter.ALL -> true
    Filter.TCP -> transport == Transport.TCP
    Filter.UDP -> transport == Transport.UDP
    Filter.PASSTHROUGH -> label.encrypted
    Filter.FAILED -> failureDetail != null
}

internal val Filter.needsExchange
    get() = this == Filter.WS || this == Filter.JSON || this == Filter.IMAGES ||
        this == Filter.CLIENT_ERROR || this == Filter.SERVER_ERROR

/** Case-insensitive metadata search over hosts, package, UID, addresses and ALPN. */
internal fun Connection.matchesText(term: String) = term.isEmpty() || listOfNotNull(
    domainGroup, dnsName, owner?.packageName, appGroup?.toString(),
    local.address, remote.address, alpn,
).any { it.contains(term, ignoreCase = true) }
