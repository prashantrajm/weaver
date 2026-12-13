package com.weaver.model

enum class Transport { TCP, UDP }

/** The slice of an [Exchange] that lists and filters need, without bodies or request headers. */
data class ExchangeHint(
    val id: Long, val connectionId: Long, val method: String, val url: String,
    val status: Int?, val responseHeaders: String?,
    val startedAtMillis: Long = 0, val responseBytes: Long = 0,
)

data class Endpoint(val address: String, val port: Int) {
    init {
        require(address.isNotBlank())
        require(port in 0..65535)
    }
}

/** A shared UID may identify several packages. Never pick one arbitrarily. */
data class Owner(val uid: Int, val packageName: String? = null) {
    init {
        require(uid >= 0)
        require(packageName == null || packageName.isNotBlank())
    }
}

enum class ConnectionLabel {
    IN_PROGRESS, HTTP, DECRYPTED, PASSTHROUGH, CA_REJECTED, SUSPECTED_PINNING,
    PROTOCOL_ERROR, UPSTREAM_CERT_INVALID, FAILED,
    /** UDP 443 held back while decrypting so the app falls back to TCP. */
    QUIC_BLOCKED,
    /** Passed through because this app rejected Weaver's CA for this host before. */
    LEARNED_PASSTHROUGH,
    /** Passed through because the app's network security config trusts only system CAs. */
    APP_TRUSTS_SYSTEM_ONLY,
}

/** Immutable snapshot. Elapsed times use the same monotonic clock within a session. */
data class Connection(
    val id: Long,
    val transport: Transport,
    val local: Endpoint,
    val remote: Endpoint,
    val startedAtMillis: Long,
    val owner: Owner? = null,
    val serverName: String? = null,
    val dnsName: String? = null,
    val alpn: String? = null,
    val label: ConnectionLabel = ConnectionLabel.IN_PROGRESS,
    val bytesSent: Long = 0,
    val bytesReceived: Long = 0,
    val durationMillis: Long? = null,
) {
    init {
        require(bytesSent >= 0 && bytesReceived >= 0)
        require(durationMillis == null || durationMillis >= 0)
    }

    // Null is one unknown group. Labels and package visibility can change mid-session.
    val appGroup: Int? = owner?.uid
    val domainGroup: String = serverName.normalizedHost() ?: dnsName.normalizedHost() ?: remote.address
}

private fun String?.normalizedHost(): String? =
    this?.trim()?.trimEnd('.')?.lowercase()?.takeIf { it.isNotEmpty() }

/**
 * One HTTP request and its response on a decrypted or cleartext connection.
 * Byte counts are full sizes. Stored bodies may be shorter, up to the capture limit.
 */
data class Exchange(
    val connectionId: Long,
    val id: Long,
    val startedAtMillis: Long,
    val method: String,
    val url: String,
    val protocol: String,
    val requestHeaders: String,
    val status: Int? = null,
    val responseHeaders: String? = null,
    val requestBytes: Long = 0,
    val responseBytes: Long = 0,
    val requestComplete: Boolean = false,
    val responseComplete: Boolean = false,
) {
    init {
        require(requestBytes >= 0 && responseBytes >= 0)
        require(status == null || status in 100..999)
    }
}
