package com.weaver.android

import android.util.Xml
import java.io.StringReader
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class AppTrustTest {
    private fun config(xml: String): TrustConfig {
        val parser = Xml.newPullParser().apply { setInput(StringReader(xml)) }
        return TrustConfig.parse(parser)
    }

    private fun TrustConfig.user(host: String, legacy: Boolean = false, debuggable: Boolean = false) =
        trustsUser(host, legacy, debuggable)

    @Test
    fun noConfigFollowsTheTargetSdkDefault() {
        assertEquals(false, TrustConfig().user("api.example.com"))
        assertEquals(true, TrustConfig().user("api.example.com", legacy = true))
    }

    @Test
    fun baseConfigTrustingUserCasCoversEveryHost() {
        // The shape browsers ship.
        val browser = config(
            """<network-security-config><base-config cleartextTrafficPermitted="true"><trust-anchors>
               <certificates src="user"/><certificates src="system"/></trust-anchors></base-config></network-security-config>""",
        )
        assertEquals(true, browser.user("www.example.com"))
    }

    @Test
    fun baseConfigWithSystemAnchorsOverridesLegacyDefault() {
        val strict = config(
            """<network-security-config><base-config><trust-anchors><certificates src="system"/></trust-anchors>
               </base-config></network-security-config>""",
        )
        assertEquals(false, strict.user("a.example", legacy = true))
        // Without trust-anchors the base keeps the platform default.
        val cleartext = config("""<network-security-config><base-config cleartextTrafficPermitted="false"/></network-security-config>""")
        assertEquals(true, cleartext.user("a.example", legacy = true))
        assertEquals(false, cleartext.user("a.example"))
    }

    @Test
    fun theMostSpecificDomainWins() {
        val trust = config(
            """<network-security-config>
                 <base-config><trust-anchors><certificates src="user"/></trust-anchors></base-config>
                 <domain-config>
                   <domain includeSubdomains="true">example.com</domain>
                   <trust-anchors><certificates src="system"/></trust-anchors>
                   <domain-config><domain>debug.example.com</domain>
                     <trust-anchors><certificates src="user"/></trust-anchors></domain-config>
                   <domain-config><domain>inherits.example.com</domain><pin-set><pin digest="SHA-256">x</pin></pin-set></domain-config>
                 </domain-config>
                 <domain-config><domain>cleartext.test</domain></domain-config>
               </network-security-config>""",
        )
        assertEquals(false, trust.user("api.example.com"))
        assertEquals(false, trust.user("example.com"))
        assertEquals(true, trust.user("debug.example.com"))
        // A nested config without anchors inherits its parent's, not the base's.
        assertEquals(false, trust.user("inherits.example.com"))
        // A top-level config without anchors inherits the base.
        assertEquals(true, trust.user("cleartext.test"))
        // includeSubdomains is off for debug.example.com, so the parent applies.
        assertEquals(false, trust.user("x.debug.example.com"))
        assertEquals(true, trust.user("other.test"))
    }

    @Test
    fun debugOverridesApplyOnlyToDebuggableApps() {
        val trust = config(
            """<network-security-config><debug-overrides><trust-anchors><certificates src="user"/></trust-anchors>
               </debug-overrides></network-security-config>""",
        )
        assertEquals(false, trust.user("a.example"))
        assertEquals(true, trust.user("a.example", debuggable = true))
    }
}
