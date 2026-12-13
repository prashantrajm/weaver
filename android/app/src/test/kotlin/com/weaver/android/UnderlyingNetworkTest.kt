package com.weaver.android

import android.net.LinkProperties
import android.net.Network
import java.net.InetAddress
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetwork

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class UnderlyingNetworkTest {
    private val wifi: Network = ShadowNetwork.newInstance(10)
    private val mobile: Network = ShadowNetwork.newInstance(20)
    private var changes = 0
    private var resets = 0
    private val callback = UnderlyingNetwork({ changes++ }, { resets++ })

    @Test fun replacementIgnoresLateLossAndDuplicateAvailability() {
        callback.onAvailable(wifi)
        callback.onAvailable(mobile)
        callback.onLost(wifi)
        callback.onAvailable(mobile)
        assertEquals(1, changes)
        callback.onAvailable(wifi)
        assertEquals(2, changes)
    }

    @Test fun lossAndReturnDiscardWorkFromOfflineInterval() {
        callback.onAvailable(mobile)
        callback.onLost(mobile)
        callback.onLost(mobile)
        callback.onAvailable(wifi)
        assertEquals(2, changes)
    }

    @Test fun resolverChangeInvalidatesOnlyNames() {
        callback.onAvailable(wifi)
        val links = LinkProperties()
        callback.onLinkPropertiesChanged(wifi, links)
        links.setDnsServers(listOf(InetAddress.getByName("2001:db8::53")))
        callback.onLinkPropertiesChanged(mobile, links)
        callback.onLinkPropertiesChanged(wifi, links)
        callback.onLinkPropertiesChanged(wifi, links)
        assertEquals(1, resets)
        assertEquals(0, changes)
    }
}
