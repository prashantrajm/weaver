package com.weaver.data

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** A user rule that keeps matching traffic end-to-end encrypted. */
data class BypassRule(val kind: Kind, val value: String) {
    enum class Kind { HOST, APP }

    /** `*.example.com` covers example.com and every subdomain. */
    fun matches(host: String, packages: Collection<String>): Boolean = when (kind) {
        Kind.APP -> value in packages
        Kind.HOST -> value.removePrefix("*.").let { base ->
            host == value || (value.startsWith("*.") && (host == base || host.endsWith(".$base")))
        }
    }

    companion object {
        private val hostPattern = Regex("^(\\*\\.)?[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?(\\.[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?)*$")
        private val packagePattern = Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$")

        /** Null when the text is not a usable host pattern or package name. */
        fun parse(kind: Kind, text: String): BypassRule? {
            val value = text.trim().let { if (kind == Kind.HOST) normalizeHost(it) else it }
            val ok = when (kind) {
                Kind.HOST -> value.length <= 253 && hostPattern.matches(value)
                Kind.APP -> value.length <= 255 && packagePattern.matches(value)
            }
            return if (ok) BypassRule(kind, value) else null
        }
    }
}

/** Learned after an app rejected Weaver's CA or hung up right after the handshake. */
data class LearnedRule(val uid: Int?, val host: String)

internal fun normalizeHost(host: String) = host.trim().trimEnd('.').lowercase()

/** Persists rule sets. The default implementation uses SharedPreferences. */
interface RuleStorage {
    fun read(key: String): Set<String>?
    fun write(key: String, values: Set<String>)
}

/**
 * Decides which connections may be decrypted. Called on the engine's
 * connection path, so lookups read in-memory snapshots only.
 */
class PassthroughPolicy(private val storage: RuleStorage) {
    private val bypass = MutableStateFlow(load(BYPASS, DEFAULTS) { decodeRule(it) })
    private val learnedRules = MutableStateFlow(load(LEARNED, emptyList()) { decodeLearned(it) }.toSet())
    val rules: StateFlow<List<BypassRule>> = bypass.asStateFlow()
    val learned: StateFlow<Set<LearnedRule>> = learnedRules.asStateFlow()

    fun reason(uid: Int?, packages: Collection<String>, host: String): Reason? {
        val name = normalizeHost(host)
        return when {
            bypass.value.any { it.matches(name, packages) } -> Reason.BYPASS
            LearnedRule(uid, name) in learnedRules.value -> Reason.LEARNED
            else -> null
        }
    }

    enum class Reason { BYPASS, LEARNED }

    /** How many distinct hosts this app has rejected Weaver's CA for. */
    fun learnedHosts(uid: Int): Int = learnedRules.value.count { it.uid == uid }

    @Synchronized
    fun learn(uid: Int?, host: String) {
        val rule = LearnedRule(uid, normalizeHost(host).ifEmpty { return })
        if (rule in learnedRules.value) return
        // Oldest entries go first once the cap is reached.
        val next = (learnedRules.value + rule).toList().takeLast(MAX_LEARNED).toSet()
        saveLearned(next)
    }

    @Synchronized
    fun forget() {
        saveLearned(emptySet())
    }

    @Synchronized
    fun forgetApp(uid: Int) = saveLearned(learnedRules.value.filterNot { it.uid == uid }.toSet())

    private fun saveLearned(next: Set<LearnedRule>) {
        learnedRules.value = next
        storage.write(LEARNED, next.mapIndexed { i, r -> "%06d|%s|%s".format(i, r.uid ?: "", r.host) }.toSet())
    }

    @Synchronized
    fun add(rule: BypassRule) {
        if (rule in bypass.value) return
        save(bypass.value + rule)
    }

    @Synchronized
    fun remove(rule: BypassRule) = save(bypass.value - rule)

    private fun save(rules: List<BypassRule>) {
        bypass.value = rules
        storage.write(BYPASS, rules.mapIndexed { i, r -> "%06d|%s|%s".format(i, r.kind, r.value) }.toSet())
    }

    private fun <T> load(key: String, fallback: List<T>, decode: (String) -> T?): List<T> =
        storage.read(key)?.sorted()?.mapNotNull { decode(it.substringAfter('|')) } ?: fallback

    private fun decodeRule(text: String): BypassRule? {
        val kind = BypassRule.Kind.entries.find { it.name == text.substringBefore('|') } ?: return null
        return BypassRule.parse(kind, text.substringAfter('|'))
    }

    private fun decodeLearned(text: String): LearnedRule? {
        val uid = text.substringBefore('|')
        val host = text.substringAfter('|').ifEmpty { return null }
        return LearnedRule(uid.toIntOrNull()?.takeIf { it >= 0 } ?: if (uid.isEmpty()) null else return null, host)
    }

    companion object {
        private const val BYPASS = "bypass"
        private const val LEARNED = "learned"
        const val MAX_LEARNED = 500

        /** Known not to trust user CAs. Visible and removable in Setup. */
        val DEFAULTS = listOf(
            BypassRule(BypassRule.Kind.APP, "com.android.vending"),
            BypassRule(BypassRule.Kind.APP, "com.google.android.gms"),
            BypassRule(BypassRule.Kind.APP, "com.google.android.gsf"),
        )
    }
}
