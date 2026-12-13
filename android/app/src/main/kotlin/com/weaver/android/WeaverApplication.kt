package com.weaver.android

import android.app.Application
import android.os.Build
import com.weaver.data.AndroidCaKeyStore
import com.weaver.data.CaKeyStore
import com.weaver.data.CertificateAuthority
import com.weaver.data.PassthroughPolicy
import com.weaver.data.ConnectionStore
import com.weaver.data.HistoryScope
import com.weaver.android.ui.components.AppIdentities
import com.weaver.model.Connection
import com.weaver.model.Exchange
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.withContext

class WeaverApplication : Application() {
    internal val container by lazy { AppContainer(this) }
}

internal interface InspectorSession {
    val startedAt: Flow<Long?> get() = kotlinx.coroutines.flow.flowOf(null)
    val records: Flow<List<Connection>>
    val hints: Flow<List<com.weaver.model.ExchangeHint>> get() = kotlinx.coroutines.flow.flowOf(emptyList())
    fun matches(input: String): Flow<Set<Long>> = kotlinx.coroutines.flow.flowOf(emptySet())
    suspend fun clear(scope: HistoryScope = HistoryScope.All)
    fun exchanges(connectionId: Long): Flow<List<Exchange>> = kotlinx.coroutines.flow.flowOf(emptyList())
    fun exchange(id: Long): Flow<Exchange?> = kotlinx.coroutines.flow.flowOf(null)
    fun connection(id: Long): Flow<Connection?> = kotlinx.coroutines.flow.flowOf(null)
    suspend fun body(exchange: Long, response: Boolean): ByteArray? = null
    suspend fun messages(exchange: Long): List<com.weaver.data.SocketMessage> = emptyList()
}

internal const val LIVE_LIMIT = 1000

internal class AppContainer(application: Application) {
    val store by lazy { ConnectionStore.open(application) }

    val settings = InspectorSettings(application)
    val apps = AppIdentities(application.packageManager)
    val capture = CaptureStatus()

    val certificateFile = application.noBackupFilesDir.resolve("public.der")

    /** Tests replace this before first use of [authority]; Robolectric has no AndroidKeyStore. */
    var caKeys: CaKeyStore = AndroidCaKeyStore()

    var prepareVpn: (android.content.Context) -> android.content.Intent? = android.net.VpnService::prepare
    val decryption = DecryptionSetting(application)

    /** Tests replace these; the native engine and Android trust store are unavailable on the JVM. */
    var pipeline = PipelineRunner { ca, signer, roots, address, host -> bridge.Bridge.selfTest(ca, signer, roots, address, host) }
    var chainTrust: ChainTrust = PlatformChainTrust
    var serverRoots: () -> ByteArray = ::systemRootsPem
    var resolveHost: (String) -> java.net.InetAddress = java.net.InetAddress::getByName

    val passthrough by lazy { PassthroughPolicy(PrefsRuleStorage(application)) }
    /** A fresh reader per capture, so app updates are seen on the next start. */
    var appTrust: () -> (String, String) -> Boolean? = { InstalledAppTrust(application)::trustsUser }

    var downloads: DownloadsWriter = MediaStoreDownloads(application.contentResolver)

    val authority by lazy { CertificateAuthority(certificateFile, caKeys, Build.MODEL) }

    val live = object : InspectorSession {
        @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
        override val startedAt = capture.startedAt
        private val limit = capture.phase
            .map { if (it == Phase.RUNNING || it == Phase.STARTING || it == Phase.STOPPING) LIVE_LIMIT else -1 }
            .distinctUntilChanged()
        @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
        override val hints = limit.flatMapLatest { store.hints(LIVE_SESSION, it) }
        override fun matches(input: String) = store.matches(LIVE_SESSION, input)
        @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
        override val records = limit.flatMapLatest { limit -> store.observe(LIVE_SESSION, limit) }
            .flowOn(Dispatchers.IO)

        override suspend fun clear(scope: HistoryScope) = withContext(Dispatchers.IO) { store.clear(LIVE_SESSION, scope) }

        override fun exchanges(connectionId: Long) = store.observeExchanges(LIVE_SESSION, connectionId)

        override fun exchange(id: Long) = store.observeExchange(LIVE_SESSION, id)

        override fun connection(id: Long) = store.observeConnection(LIVE_SESSION, id)

        override suspend fun body(exchange: Long, response: Boolean) =
            withContext(Dispatchers.IO) { store.bodies.read(LIVE_SESSION, exchange, response) }

        override suspend fun messages(exchange: Long) =
            withContext(Dispatchers.IO) { store.bodies.readMessages(LIVE_SESSION, exchange) }
    }
}
