package com.weaver.model

enum class Transport { TCP, UDP }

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
