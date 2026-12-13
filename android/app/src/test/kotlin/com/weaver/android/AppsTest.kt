package com.weaver.android

import com.weaver.android.rules.appRows
import com.weaver.data.BypassRule
import com.weaver.data.LearnedRule
import com.weaver.model.ConnectionLabel
import org.junit.Assert.*
import org.junit.Test

class AppsTest {
    @Test fun preferenceAndObservedTrustRemainIndependent() {
        val sample = sampleConnections.first().copy(label = ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY)
        val rule = BypassRule(BypassRule.Kind.APP, "example.reader")
        val rows = appRows(listOf(sample), listOf(rule), setOf(LearnedRule(10101, "example.com")))
        assertFalse(rows.single().included)
        assertEquals("App trusts only system certificates", rows.single().evidence)
        assertEquals(listOf("example.com"), rows.single().learned)
        assertTrue(appRows(listOf(sample), emptyList(), emptySet()).single().included)
    }
}
