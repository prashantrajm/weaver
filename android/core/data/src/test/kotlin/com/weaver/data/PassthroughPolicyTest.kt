package com.weaver.data

import com.weaver.data.BypassRule.Kind.APP
import com.weaver.data.BypassRule.Kind.HOST
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

private class MemoryStorage : RuleStorage {
    val values = mutableMapOf<String, Set<String>>()
    override fun read(key: String) = values[key]
    override fun write(key: String, values: Set<String>) {
        this.values[key] = values
    }
}

class PassthroughPolicyTest {
    private val storage = MemoryStorage()

    @Test fun parsesHostsAndPackagesStrictly() {
        assertEquals(BypassRule(HOST, "api.example.com"), BypassRule.parse(HOST, " API.Example.com. "))
        assertEquals(BypassRule(HOST, "*.bank.example"), BypassRule.parse(HOST, "*.bank.example"))
        for (bad in listOf("", "*", "*.", "a..b", "-a.example", "a.example-", "exa mple.com", "*.*.x", "https://x.example")) {
            assertNull(bad, BypassRule.parse(HOST, bad))
        }
        assertEquals(BypassRule(APP, "com.example.app"), BypassRule.parse(APP, "com.example.app"))
        for (bad in listOf("example", "com..x", "1com.x", "com.x/y")) assertNull(bad, BypassRule.parse(APP, bad))
    }

    @Test fun wildcardsCoverTheBaseAndSubdomainsOnly() {
        val rule = BypassRule(HOST, "*.bank.example")
        assertEquals(true, rule.matches("bank.example", emptyList()))
        assertEquals(true, rule.matches("api.eu.bank.example", emptyList()))
        assertEquals(false, rule.matches("notbank.example", emptyList()))
        assertEquals(false, BypassRule(HOST, "bank.example").matches("api.bank.example", emptyList()))
    }

    @Test fun defaultsApplyUntilTheUserChangesThem() {
        val policy = PassthroughPolicy(storage)
        assertEquals(PassthroughPolicy.Reason.BYPASS, policy.reason(10010, listOf("com.android.vending"), "play.googleapis.com"))
        assertNull(policy.reason(10011, listOf("com.example.browser"), "play.googleapis.com"))
        policy.remove(PassthroughPolicy.DEFAULTS.first())
        assertNull(PassthroughPolicy(storage).reason(10010, listOf("com.android.vending"), "x.example"))
        assertEquals(2, PassthroughPolicy(storage).rules.value.size)
    }

    @Test fun userRulesPersistInOrderAndMatchHostsAndApps() {
        val policy = PassthroughPolicy(storage)
        policy.add(BypassRule(HOST, "*.bank.example"))
        policy.add(BypassRule(APP, "com.example.wallet"))
        policy.add(BypassRule(HOST, "*.bank.example"))
        val reloaded = PassthroughPolicy(storage)
        assertEquals(PassthroughPolicy.DEFAULTS + listOf(BypassRule(HOST, "*.bank.example"), BypassRule(APP, "com.example.wallet")), reloaded.rules.value)
        assertEquals(PassthroughPolicy.Reason.BYPASS, reloaded.reason(1, emptyList(), "LOGIN.bank.example."))
        assertEquals(PassthroughPolicy.Reason.BYPASS, reloaded.reason(2, listOf("com.example.wallet"), "cdn.example"))
        assertNull(reloaded.reason(3, listOf("com.example.news"), "cdn.example"))
    }

    @Test fun learnedRulesArePerAppAndHostAndCanBeCleared() {
        val policy = PassthroughPolicy(storage)
        policy.learn(10123, "Pinned.Example.")
        policy.learn(null, "unknown-owner.example")
        policy.learn(10123, "")
        val reloaded = PassthroughPolicy(storage)
        assertEquals(PassthroughPolicy.Reason.LEARNED, reloaded.reason(10123, emptyList(), "pinned.example"))
        assertNull(reloaded.reason(10124, emptyList(), "pinned.example"))
        assertEquals(PassthroughPolicy.Reason.LEARNED, reloaded.reason(null, emptyList(), "unknown-owner.example"))
        assertEquals(2, reloaded.learned.value.size)
        reloaded.forget()
        assertNull(PassthroughPolicy(storage).reason(10123, emptyList(), "pinned.example"))
    }

    @Test fun learnedRulesAreCappedOldestFirst() {
        val policy = PassthroughPolicy(storage)
        repeat(PassthroughPolicy.MAX_LEARNED + 5) { policy.learn(it, "h$it.example") }
        val reloaded = PassthroughPolicy(storage)
        assertEquals(PassthroughPolicy.MAX_LEARNED, reloaded.learned.value.size)
        assertNull(reloaded.reason(0, emptyList(), "h0.example"))
        assertEquals(PassthroughPolicy.Reason.LEARNED, reloaded.reason(504, emptyList(), "h504.example"))
    }

    @Test fun ignoresCorruptStoredEntries() {
        storage.values["bypass"] = setOf("000000|HOST|ok.example", "000001|NOPE|x", "000002|HOST|bad host", "garbage")
        storage.values["learned"] = setOf("000000|12|a.example", "000001|x|b.example", "000002|5|")
        val policy = PassthroughPolicy(storage)
        assertEquals(listOf(BypassRule(HOST, "ok.example")), policy.rules.value)
        assertEquals(setOf(LearnedRule(12, "a.example")), policy.learned.value)
    }
}
