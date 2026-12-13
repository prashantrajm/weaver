package com.weaver.android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.VpnService
import android.os.Build
import android.os.SystemClock
import bridge.Engine
import bridge.Listener
import com.weaver.data.BodyStore
import com.weaver.data.CaptureWriter
import com.weaver.data.PassthroughPolicy
import com.weaver.data.SocketMessage
import com.weaver.data.record
import com.weaver.model.Connection
import com.weaver.model.ConnectionLabel
import com.weaver.model.Endpoint
import com.weaver.model.Exchange
import com.weaver.model.Owner
import com.weaver.model.Transport
import java.net.InetSocketAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first

internal enum class Phase { IDLE, STARTING, RUNNING, STOPPING, REVOKED, DENIED, STALLED, ERROR }

/** Capture is starting, running or stopping, so history and certificate changes must wait. */
internal val Phase.busy get() = this == Phase.RUNNING || this == Phase.STARTING || this == Phase.STOPPING

internal fun Phase.title() = when (this) {
    Phase.IDLE -> R.string.idle
    Phase.RUNNING -> R.string.capturing
    Phase.STARTING -> R.string.starting
    Phase.STOPPING -> R.string.stopping
    Phase.REVOKED -> R.string.revoked
    Phase.DENIED -> R.string.denied
    Phase.STALLED -> R.string.vpn_stalled
    Phase.ERROR -> R.string.vpn_error
}

internal class CaptureStatus {
    @Volatile var reviewed = false
    val alwaysOn = MutableStateFlow(false)
    val phase = MutableStateFlow(Phase.IDLE)
    val dropped = MutableStateFlow(0L)
    val startedAt = MutableStateFlow<Long?>(null)
    val decrypting = MutableStateFlow(false)
}

internal const val LIVE_SESSION = "device"

/** Distinct hosts an app must reject the CA on before the whole app passes through. */
internal const val APP_WIDE_AFTER = 2

/** Silent closes in a row before a host of an app that trusts user CAs passes through. */
internal const val PINNING_STRIKES = 2

internal fun captureNotice(inspecting: Boolean?) = when (inspecting) {
    null -> R.string.starting
    false -> R.string.vpn_notice
    true -> R.string.vpn_notice_inspecting
}

internal enum class CaptureCommand { START, STOP, IGNORE }

internal fun captureCommand(action: String?, alwaysOn: Boolean, reviewed: Boolean): CaptureCommand = when {
    action == CaptureVpnService.STOP -> if (alwaysOn) CaptureCommand.IGNORE else CaptureCommand.STOP
    action == CaptureVpnService.START -> CaptureCommand.START
    alwaysOn && reviewed && (action == null || action == VpnService.SERVICE_INTERFACE) -> CaptureCommand.START
    else -> CaptureCommand.IGNORE
}

class CaptureVpnService : VpnService() {
    companion object {
        const val START = "com.weaver.android.START"
        const val STOP = "com.weaver.android.STOP"
        private const val CHANNEL = "live-capture"
        private const val NOTIFICATION = 7
    }

    private val container by lazy { (application as WeaverApplication).container }
    private val status get() = container.capture
    private val stopping = AtomicBoolean()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    @Volatile private var engine: Engine? = null
    private var job: Job? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val managed = isAlwaysOn
        status.alwaysOn.value = managed
        when (captureCommand(intent?.action, managed, container.settings.reviewedCapture)) {
            CaptureCommand.IGNORE -> {
                if (job == null) stopSelf()
                return START_NOT_STICKY
            }
            CaptureCommand.STOP -> {
                requestStop(false)
                if (job == null) stopSelf()
                return START_NOT_STICKY
            }
            CaptureCommand.START -> Unit
        }
        if (job != null) return START_NOT_STICKY
        try {
            if (prepare(this) != null) {
                status.phase.value = Phase.DENIED
                stopSelf()
                return START_NOT_STICKY
            }
            foreground()
            status.reviewed = true
            container.settings.reviewedCapture = true
        } catch (_: RuntimeException) {
            status.phase.value = Phase.ERROR
            stopSelf()
            return START_NOT_STICKY
        }
        status.phase.value = Phase.STARTING
        status.startedAt.value = System.currentTimeMillis()
        status.dropped.value = 0
        val health = if (BuildConfig.DEBUG) CaptureHealth(applicationContext) else null
        job = scope.launch {
            try {
                withContext(Dispatchers.IO) { capture(health) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                if (!stopping.get()) status.phase.value = Phase.ERROR
            } catch (_: LinkageError) {
                status.phase.value = Phase.ERROR
            } finally {
                if (status.phase.value !in setOf(Phase.ERROR, Phase.REVOKED, Phase.STALLED)) status.phase.value = Phase.IDLE
                if (health != null) withContext(NonCancellable + Dispatchers.IO) {
                    health.sample(status.phase.value, status.dropped.value)
                }
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private suspend fun capture(health: CaptureHealth?) {
        val preferences = container.settings.state.value
        container.store.record(LIVE_SESSION, preferences.retention) { writer ->
            coroutineScope {
                val connectivity = getSystemService(ConnectivityManager::class.java)
                val listener = MetadataListener(
                    writer, connectivity, { protect(it) }, health, container.store.bodies,
                    container.passthrough, packageLookup(), container.appTrust(),
                ) { status.phase.compareAndSet(Phase.STARTING, Phase.RUNNING) }
                val stack = Engine(listener)
                stack.setAllowQUIC(!preferences.blockQuic)
                engine = stack
                listener.decrypt = stack.enableInterception(container.decryption.enabled.value, container.authority)
                status.decrypting.value = listener.decrypt
                if (stopping.get()) return@coroutineScope
                foreground(listener.decrypt)
                val drops = launch { writer.droppedCount.collect { status.dropped.value = it } }
                // Room failure must release the VPN even when the native read is blocked.
                val guard = launch(start = CoroutineStart.UNDISPATCHED) {
                    try { awaitCancellation() } finally { stack.stop() }
                }
                val network = UnderlyingNetwork({
                    stack.networkChanged()
                    health?.networkChanges?.incrementAndGet()
                }, stack::resetNames)
                val heartbeat = health?.let {
                    launch {
                        status.phase.first { it == Phase.RUNNING }
                        while (isActive) {
                            health.sample(status.phase.value, writer.droppedCount.value)
                            delay(60_000)
                        }
                    }
                }
                try {
                    connectivity.registerDefaultNetworkCallback(network)
                    val builder = Builder().setSession(getString(R.string.app_name))
                        .setMtu(1500).setBlocking(false)
                        .addAddress("10.111.222.1", 32)
                        .addAddress("fd00:7765:6176::1", 128)
                        .addRoute("0.0.0.0", 0).addRoute("::", 0)
                        .addDisallowedApplication(packageName)
                    // No DNS override. Android selects the underlying network's resolvers.
                    try {
                        checkNotNull(builder.establish()).use { tun -> stack.run(tun.fd.toLong()) }
                    } catch (failure: Exception) {
                        if (!stack.stalled()) throw failure
                        status.phase.compareAndSet(Phase.RUNNING, Phase.STALLED)
                    }
                } finally {
                    runCatching { connectivity.unregisterNetworkCallback(network) }
                    engine = null
                    status.decrypting.value = false
                    guard.cancel()
                    heartbeat?.cancel()
                    drops.cancel()
                    status.dropped.value = writer.droppedCount.value
                }
            }
        }
    }

    /** Cached per run. Package visibility can hide some members of a shared UID. */
    private fun packageLookup(): (Int) -> List<String> {
        val cache = ConcurrentHashMap<Int, List<String>>()
        return { uid -> cache.getOrPut(uid) { packageManager.getPackagesForUid(uid)?.toList().orEmpty() } }
    }

    private fun requestStop(revoked: Boolean) {
        stopping.set(true)
        if (revoked) status.phase.value = Phase.REVOKED
        else if (job != null) status.phase.value = Phase.STOPPING
        engine?.stop()
    }

    override fun onRevoke() {
        status.reviewed = false
        status.alwaysOn.value = false
        container.settings.reviewedCapture = false
        requestStop(true)
        scope.launch { if (job == null) stopSelf() }
    }

    override fun onDestroy() {
        stopping.set(true)
        engine?.stop()
        scope.cancel()
        super.onDestroy()
    }

    private fun foreground(inspecting: Boolean? = null) {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.channel), NotificationManager.IMPORTANCE_LOW))
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), flags)
        val stop = PendingIntent.getService(this, 1, Intent(this, CaptureVpnService::class.java).setAction(STOP), flags)
        val notice = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.weaver_monochrome)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(getString(captureNotice(inspecting)))
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .setOngoing(true)
            .apply {
                if (!status.alwaysOn.value) addAction(Notification.Action.Builder(null, getString(R.string.stop), stop).build())
            }
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
        } else {
            startForeground(NOTIFICATION, notice)
        }
    }
}

internal class MetadataListener(
    private val writer: CaptureWriter,
    private val connectivity: ConnectivityManager,
    private val protectSocket: (Int) -> Boolean,
    private val health: CaptureHealth? = null,
    private val bodies: BodyStore? = null,
    private val policy: PassthroughPolicy? = null,
    private val packagesFor: (Int) -> List<String> = { emptyList() },
    /** Whether a package accepts user CAs for a host; null when unknown. */
    private val trustsUser: (packageName: String, host: String) -> Boolean? = { _, _ -> null },
    private val ownerUid: (Int, InetSocketAddress, InetSocketAddress) -> Int = connectivity::getConnectionOwnerUid,
    private val onReady: () -> Unit,
) : Listener {
    private data class Active(val row: Connection, val started: Long, val label: ConnectionLabel? = null)
    private val active = ConcurrentHashMap<Long, Active>()
    private val exchanges = ConcurrentHashMap<Long, Exchange>()
    private val sequence = AtomicLong(System.currentTimeMillis() * 1_000_000L)
    private val suspicions = ConcurrentHashMap<Pair<Int?, String>, Int>()

    /** True only after interception was installed for this run. */
    @Volatile var decrypt = false

    override fun protect(fd: Long) = protectSocket(fd.toInt())
    override fun ready() = onReady()

    override fun opened(id: Long, protocol: Long, source: String, sourcePort: Long, destination: String, destinationPort: Long, dnsHint: String) {
        val local = Endpoint(source, sourcePort.toInt())
        val remote = Endpoint(destination, destinationPort.toInt())
        val uid = try {
            ownerUid(protocol.toInt(), InetSocketAddress(source, local.port), InetSocketAddress(destination, remote.port))
        } catch (_: RuntimeException) { -1 }
        val row = Connection(
            sequence.incrementAndGet(), if (protocol == 6L) Transport.TCP else Transport.UDP,
            local, remote, System.currentTimeMillis(), owner = uid.takeIf { it >= 0 }?.let { Owner(it) },
            dnsName = dnsHint.ifBlank { null },
        )
        health?.open(uid >= 0, dnsHint.isNotBlank())
        active[id] = Active(row, SystemClock.elapsedRealtime())
        writer.offer(row)
    }

    override fun decide(id: Long, host: String): Boolean {
        if (!decrypt) return false
        val flow = active[id] ?: return false
        val uid = flow.row.owner?.uid
        val reason = policy?.reason(uid, uid?.let(packagesFor).orEmpty(), host)
        if (reason == PassthroughPolicy.Reason.BYPASS) return false
        // The app's own config is the most specific answer, so it labels the row.
        val trust = appTrust(uid, host)
        if (trust == false) return passThrough(id, flow, ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY)
        if (reason == PassthroughPolicy.Reason.LEARNED) return passThrough(id, flow, ConnectionLabel.LEARNED_PASSTHROUGH)
        // Config unknown: an app that rejected the CA on two hosts will reject it on the rest.
        if (trust == null && uid != null && (policy?.learnedHosts(uid) ?: 0) >= APP_WIDE_AFTER) {
            return passThrough(id, flow, ConnectionLabel.LEARNED_PASSTHROUGH)
        }
        return true
    }

    /** True if a package on this UID accepts user CAs for [host], false if none do, null if unknown. */
    private fun appTrust(uid: Int?, host: String): Boolean? {
        val trust = uid?.let(packagesFor).orEmpty().map { trustsUser(it, host) }
        return when {
            trust.any { it == true } -> true
            trust.isNotEmpty() && trust.all { it == false } -> false
            else -> null
        }
    }

    private fun hostKey(row: Connection) =
        row.owner?.uid to (row.serverName ?: row.remote.address).trimEnd('.').lowercase()

    private fun passThrough(id: Long, flow: Active, label: ConnectionLabel): Boolean {
        active[id] = flow.copy(label = label)
        return false
    }

    override fun classified(id: Long, serverName: String, alpn: String, label: Long) {
        val flow = active[id] ?: return
        val mapped = engineLabel(label)
        // Same host key the engine passes to decide: SNI, else the address.
        val host = serverName.ifBlank { flow.row.remote.address }
        val uid = flow.row.owner?.uid
        when (mapped) {
            ConnectionLabel.CA_REJECTED -> policy?.learn(uid, host)
            ConnectionLabel.SUSPECTED_PINNING -> {
                // Apps that trust user CAs (browsers) also close spare connections
                // unused, so they need a second silent close before passing through.
                val key = uid to host.trimEnd('.').lowercase()
                if (appTrust(uid, host) != true || suspicions.merge(key, 1, Int::plus)!! >= PINNING_STRIKES) {
                    suspicions.remove(key)
                    policy?.learn(uid, host)
                }
            }
            else -> Unit
        }
        val updated = flow.copy(
            row = flow.row.copy(serverName = serverName.ifBlank { null }, alpn = alpn.ifBlank { null }),
            // Keep the reason decide() recorded for a pass-through.
            label = if (flow.label != null && mapped == ConnectionLabel.PASSTHROUGH) flow.label else mapped,
        )
        active[id] = updated
        writer.offer(updated.row.copy(label = updated.label ?: ConnectionLabel.IN_PROGRESS))
    }

    // Engine exchange numbers restart each run. Rows need IDs unique within the session.
    override fun head(id: Long, exchange: Long, response: Boolean, status: Long, method: String, url: String, protocol: String, headers: String) {
        val row = if (response) {
            exchanges.computeIfPresent(exchange) { _, e ->
                e.copy(status = status.toInt().takeIf { it in 100..999 }, responseHeaders = headers)
            }
        } else {
            val connection = active[id]?.row ?: return
            // A request on this host clears earlier suspicion of pinning.
            suspicions.remove(hostKey(connection))
            Exchange(connection.id, sequence.incrementAndGet(), System.currentTimeMillis(), method, url, protocol, headers)
                .also { exchanges[exchange] = it }
        }
        row?.let(writer::offer)
    }

    override fun body(id: Long, exchange: Long, response: Boolean, chunk: ByteArray?, total: Long, end: Boolean) {
        val current = exchanges[exchange] ?: return
        if (chunk != null && chunk.isNotEmpty()) bodies?.append(LIVE_SESSION, current.id, response, chunk)
        if (!end) return
        val updated = exchanges.computeIfPresent(exchange) { _, e ->
            if (response) e.copy(responseBytes = total, responseComplete = true)
            else e.copy(requestBytes = total, requestComplete = true)
        } ?: return
        if (updated.responseComplete && updated.status != 101) exchanges.remove(exchange)
        writer.offer(updated)
    }

    override fun message(id: Long, exchange: Long, fromApp: Boolean, opcode: Long, payload: ByteArray?, size: Long) {
        val current = exchanges[exchange] ?: return
        bodies?.appendMessage(LIVE_SESSION, current.id, SocketMessage(fromApp, opcode.toInt(), payload ?: ByteArray(0), size))
    }

    override fun progress(id: Long, sent: Long, received: Long, closed: Boolean, failed: Boolean) {
        val flow = (if (closed) active.remove(id) else active[id]) ?: return
        if (closed) {
            health?.close(':' in flow.row.remote.address, received, failed)
            exchanges.values.removeIf { it.connectionId == flow.row.id }
        }
        writer.offer(flow.row.copy(
            bytesSent = sent,
            bytesReceived = received,
            // The engine's classification explains a failure better than FAILED alone.
            label = flow.label ?: when {
                failed -> ConnectionLabel.FAILED
                closed -> ConnectionLabel.PASSTHROUGH
                else -> ConnectionLabel.IN_PROGRESS
            },
            durationMillis = if (closed) SystemClock.elapsedRealtime() - flow.started else null,
        ))
    }
}

/** Maps bridge label constants. Unknown values stay unlabelled. */
internal fun engineLabel(value: Long): ConnectionLabel? = when (value) {
    bridge.Bridge.LabelDecrypted -> ConnectionLabel.DECRYPTED
    bridge.Bridge.LabelHTTP -> ConnectionLabel.HTTP
    bridge.Bridge.LabelPassthrough -> ConnectionLabel.PASSTHROUGH
    bridge.Bridge.LabelCARejected -> ConnectionLabel.CA_REJECTED
    bridge.Bridge.LabelSuspectedPinning -> ConnectionLabel.SUSPECTED_PINNING
    bridge.Bridge.LabelProtocolError -> ConnectionLabel.PROTOCOL_ERROR
    bridge.Bridge.LabelUpstreamCertInvalid -> ConnectionLabel.UPSTREAM_CERT_INVALID
    bridge.Bridge.LabelUpstreamTLSFailed -> ConnectionLabel.FAILED
    bridge.Bridge.LabelQUICBlocked -> ConnectionLabel.QUIC_BLOCKED
    else -> null
}
