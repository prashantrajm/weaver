package com.weaver.android

import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import java.net.InetAddress

// Weaver excludes itself from the VPN, so its default is the underlying network.
// Android serializes these callbacks. A late loss for the old network is harmless.
internal class UnderlyingNetwork(
    private val changed: () -> Unit,
    private val resetNames: () -> Unit,
) : ConnectivityManager.NetworkCallback() {
    private data class Resolvers(val servers: List<InetAddress>, val privateDns: Boolean, val provider: String?)
    private var current: Network? = null
    private var resolvers: Resolvers? = null
    private var initialized = false

    override fun onAvailable(network: Network) {
        if (current == network) return
        current = network
        resolvers = null
        if (initialized) changed()
        initialized = true
    }

    override fun onLost(network: Network) {
        if (current != network) return
        current = null
        resolvers = null
        changed()
    }

    override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
        if (current != network) return
        val next = with(linkProperties) { Resolvers(dnsServers.toList(), isPrivateDnsActive, privateDnsServerName) }
        if (resolvers != null && resolvers != next) resetNames()
        resolvers = next
    }
}
