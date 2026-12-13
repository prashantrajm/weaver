package com.weaver.android

import com.weaver.android.https.DEBUG_MANIFEST
import com.weaver.android.https.DEBUG_TRUST
import com.weaver.android.https.DebugTarget
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.*
import org.junit.Test

class DeveloperHelperTest {
    @Test fun snippetsRestrictUserTrustToDebugOverrides() {
        val builder = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }.newDocumentBuilder()
        val xml = builder.parse(DEBUG_TRUST.byteInputStream())
        val sources = xml.getElementsByTagName("certificates")
        assertEquals(1, sources.length)
        assertEquals("user", sources.item(0).attributes.getNamedItem("src").nodeValue)
        assertEquals("debug-overrides", sources.item(0).parentNode.parentNode.nodeName)
        val manifest = builder.parse(DEBUG_MANIFEST.byteInputStream())
        val app = manifest.getElementsByTagName("application").item(0)
        assertEquals("@xml/debug_trust", app.attributes.getNamedItemNS(
            "http://schemas.android.com/apk/res/android", "networkSecurityConfig").nodeValue)
        assertTrue(DebugTarget.entries.all { "src/debug" in it.instructions })
    }
}
