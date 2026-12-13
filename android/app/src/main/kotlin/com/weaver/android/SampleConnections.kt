package com.weaver.android

import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Owner
import com.weaver.model.Transport

private val reader = Owner(10101, "example.reader")
private val weather = Owner(10102, "example.weather")

// Documentation-only IP ranges and reserved domains. No device data is read.
internal val sampleConnections = listOf(
    Connection(
        1, Transport.TCP, Endpoint("192.0.2.1", 52001), Endpoint("198.51.100.10", 443), 1000,
        reader, "news.example", alpn = "h2", label = ConnectionLabel.PASSTHROUGH,
        bytesSent = 824, bytesReceived = 12418, durationMillis = 142,
    ),
    Connection(
        2, Transport.UDP, Endpoint("192.0.2.1", 52002), Endpoint("192.0.2.53", 53), 2000,
        label = ConnectionLabel.PASSTHROUGH, bytesSent = 48, bytesReceived = 128, durationMillis = 9,
    ),
    Connection(
        3, Transport.TCP, Endpoint("2001:db8::1", 52003), Endpoint("2001:db8::10", 443), 3000,
        weather, "forecast.example", label = ConnectionLabel.FAILED, durationMillis = 3000,
    ),
    Connection(
        4, Transport.TCP, Endpoint("192.0.2.1", 52004), Endpoint("203.0.113.5", 80), 4000,
        reader, dnsName = "images.example", label = ConnectionLabel.HTTP,
        bytesSent = 284, bytesReceived = 48012, durationMillis = 76,
    ),
    Connection(
        5, Transport.TCP, Endpoint("192.0.2.1", 52005), Endpoint("203.0.113.5", 443), 5000,
        weather, "images.example", alpn = "h2", label = ConnectionLabel.PASSTHROUGH,
        bytesSent = 529, bytesReceived = 6720, durationMillis = 58,
    ),
)
