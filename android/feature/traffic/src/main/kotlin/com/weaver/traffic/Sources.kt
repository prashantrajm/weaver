package com.weaver.traffic

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.ExchangeHint

/** What the Traffic home groups by: the app that opened a connection, or the host it reached. */
enum class SourceKind { APP, DOMAIN }

/**
 * Stable identity of one app (by UID, since packages can share one) or one host.
 * [encode] gives a compact string for navigation keys and saved pins.
 */
data class SourceKey(val kind: SourceKind, val value: String) {
    init {
        require(value.isNotEmpty())
    }

    fun encode() = "${kind.name}:$value"

    companion object {
        private const val UNKNOWN = "unknown"

        fun app(uid: Int?) = SourceKey(SourceKind.APP, uid?.toString() ?: UNKNOWN)
        fun domain(host: String) = SourceKey(SourceKind.DOMAIN, host)

        fun decode(text: String): SourceKey? {
            val kind = SourceKind.entries.find { it.name == text.substringBefore(':') } ?: return null
            return text.substringAfter(':', "").takeIf { it.isNotEmpty() }?.let { SourceKey(kind, it) }
        }
    }

    /** The UID of an app source, or null for an unknown owner or a domain. */
    val uid get() = if (kind == SourceKind.APP) value.toIntOrNull() else null
}

fun Connection.sourceKey(kind: SourceKind) = when (kind) {
    SourceKind.APP -> SourceKey.app(appGroup)
    SourceKind.DOMAIN -> SourceKey.domain(domainGroup)
}

/** One row on the Traffic home. Counts cover the records currently loaded. */
data class SourceSummary(
    val key: SourceKey,
    val title: String,
    /** Distinct packages seen. One for most apps; several for a shared UID or a domain. */
    val packages: List<String>,
    /** Decrypted or cleartext HTTP exchanges. */
    val requests: Int,
    val connections: Int,
    /** Connections whose contents Weaver read: decrypted TLS or cleartext HTTP. */
    val inspected: Int,
    /** Connections forwarded without reading them. */
    val encrypted: Int,
    val failed: Int,
    /** Responses with status 400 or above. */
    val errors: Int,
    /** Distinct hosts for an app, or distinct apps for a host. */
    val related: Int,
    val lastSeenMillis: Long,
    val pinned: Boolean = false,
) {
    /** The single package that names an app source, if there is exactly one. */
    val packageName get() = if (key.kind == SourceKind.APP) packages.singleOrNull() else null
}

private fun appTitle(packages: List<String>, uid: Int?) =
    packages.singleOrNull() ?: uid?.let { "UID $it" } ?: UNKNOWN_APP

private fun ExchangeHint.matchesText(term: String, hits: Set<Long>) =
    id in hits || url.contains(term, ignoreCase = true)

/**
 * Apps or hosts with at least one connection matching [search], pinned first and
 * then most recently active. [hits] are exchange IDs from full-text search.
 */
fun List<Connection>.sources(
    kind: SourceKind,
    hints: Map<Long, List<ExchangeHint>> = emptyMap(),
    search: String = "",
    hits: Set<Long> = emptySet(),
    pinned: Set<SourceKey> = emptySet(),
): List<SourceSummary> {
    val term = search.trim()
    val visible = if (term.isEmpty()) this else filter { c ->
        c.matchesText(term) || hints[c.id].orEmpty().any { it.matchesText(term, hits) }
    }
    return visible.groupBy { it.sourceKey(kind) }
        .map { (key, rows) -> summarize(key, rows, hints, key in pinned) }
        .sortedWith(
            compareByDescending<SourceSummary> { it.pinned }
                .thenByDescending { it.lastSeenMillis }
                .thenBy { it.title },
        )
}

/** The summary for one source, or null when none of its connections are loaded. */
fun List<Connection>.summary(key: SourceKey, hints: Map<Long, List<ExchangeHint>> = emptyMap(), pinned: Boolean = false) =
    filter { it.sourceKey(key.kind) == key }.takeIf { it.isNotEmpty() }?.let { summarize(key, it, hints, pinned) }

private fun summarize(key: SourceKey, rows: List<Connection>, hints: Map<Long, List<ExchangeHint>>, pinned: Boolean): SourceSummary {
    val exchanges = rows.flatMap { hints[it.id].orEmpty() }
    val packages = rows.mapNotNull { it.owner?.packageName }.distinct()
    return SourceSummary(
        key = key,
        title = if (key.kind == SourceKind.APP) appTitle(packages, rows.first().appGroup) else key.value,
        packages = packages,
        requests = exchanges.size,
        connections = rows.size,
        inspected = rows.count { it.label == ConnectionLabel.DECRYPTED || it.label == ConnectionLabel.HTTP },
        encrypted = rows.count { it.label.encrypted },
        failed = rows.count { it.failureDetail != null },
        errors = exchanges.count { (it.status ?: 0) >= 400 },
        related = if (key.kind == SourceKind.APP) rows.distinctBy { it.domainGroup }.size else rows.distinctBy { it.appGroup }.size,
        lastSeenMillis = maxOf(rows.maxOf { it.startedAtMillis }, exchanges.maxOfOrNull { it.startedAtMillis } ?: 0),
        pinned = pinned,
    )
}

/** One row in a source's request list. */
sealed interface RequestItem {
    /** Unique across both kinds, for list keys. */
    val key: String
    val startedAtMillis: Long

    /** A decrypted or cleartext HTTP exchange. */
    data class Http(
        val exchangeId: Long,
        val connectionId: Long,
        val method: String,
        val url: String,
        val host: String,
        val path: String,
        /** Null while the response has not arrived. */
        val status: Int?,
        val contentType: String?,
        val responseBytes: Long,
        val app: String,
        override val startedAtMillis: Long,
    ) : RequestItem {
        override val key get() = "x$exchangeId"
    }

    /** A connection with no readable requests: encrypted, failed, non-HTTP or still open. */
    data class Stream(val connection: TrafficRow) : RequestItem {
        override val key get() = "c${connection.id}"
        override val startedAtMillis get() = connection.startedAtMillis
    }
}

/**
 * Requests for one source, newest first. Connections with exchanges appear as their
 * exchanges; the rest appear once as streams. Content filters (JSON, 4xx…) need an
 * exchange, so they hide streams.
 */
fun List<Connection>.requests(
    source: SourceKey,
    hints: Map<Long, List<ExchangeHint>> = emptyMap(),
    filter: Filter = Filter.ALL,
    search: String = "",
    hits: Set<Long> = emptySet(),
): List<RequestItem> {
    val term = search.trim()
    val items = mutableListOf<RequestItem>()
    for (c in this) {
        if (c.sourceKey(source.kind) != source) continue
        val exchanges = hints[c.id].orEmpty()
        val metadata = c.matchesText(term)
        if (exchanges.isEmpty()) {
            if (!filter.needsExchange && c.matches(filter) && metadata) items += RequestItem.Stream(c.toRow())
            continue
        }
        // URL-based filters judge each exchange; connection-based ones judge its connection.
        val byExchange = filter.needsExchange || filter == Filter.ALL || filter == Filter.HTTP || filter == Filter.HTTPS
        if (!byExchange && !c.matches(filter)) continue
        val app = c.owner?.packageName ?: c.owner?.let { "UID ${it.uid}" } ?: UNKNOWN_APP
        for (hint in exchanges) {
            if (!hint.matches(filter)) continue
            if (term.isNotEmpty() && !metadata && !hint.matchesText(term, hits)) continue
            items += RequestItem.Http(
                exchangeId = hint.id,
                connectionId = c.id,
                method = hint.method,
                url = hint.url,
                host = urlHost(hint.url) ?: c.domainGroup,
                path = urlPath(hint.url),
                status = hint.status,
                contentType = headerValue(hint.responseHeaders, "Content-Type")?.substringBefore(';')?.trim()?.ifEmpty { null },
                responseBytes = hint.responseBytes,
                app = app,
                startedAtMillis = hint.startedAtMillis.takeIf { it > 0 } ?: c.startedAtMillis,
            )
        }
    }
    return items.sortedWith(compareByDescending<RequestItem> { it.startedAtMillis }.thenByDescending { it.key })
}
