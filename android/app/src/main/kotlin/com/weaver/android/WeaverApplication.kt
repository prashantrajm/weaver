package com.weaver.android

import android.app.Application
import android.os.Build
import com.weaver.data.AndroidCaKeyStore
import com.weaver.data.CaKeyStore
import com.weaver.data.CertificateAuthority
import com.weaver.data.PassthroughPolicy
import com.weaver.data.ConnectionStore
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
    val records: Flow<List<Connection>>
    suspend fun clear()
    fun exchanges(connectionId: Long): Flow<List<Exchange>> = kotlinx.coroutines.flow.flowOf(emptyList())
    suspend fun body(exchange: Long, response: Boolean): ByteArray? = null
    suspend fun messages(exchange: Long): List<com.weaver.data.SocketMessage> = emptyList()
}

internal const val LIVE_LIMIT = 1000

internal class AppContainer(application: Application) {
    val store by lazy { ConnectionStore.open(application) }

    val capture = CaptureStatus()

    val certificateFile = application.noBackupFilesDir.resolve("public.der")

    /** Tests replace this before first use of [authority]; Robolectric has no AndroidKeyStore. */
    var caKeys: CaKeyStore = AndroidCaKeyStore()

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
        override val records = capture.phase
            .map { if (it == Phase.RUNNING || it == Phase.STARTING || it == Phase.STOPPING) LIVE_LIMIT else -1 }
            .distinctUntilChanged()
            .flatMapLatest { limit -> store.observe(LIVE_SESSION, limit) }
            .flowOn(Dispatchers.IO)

        override suspend fun clear() = withContext(Dispatchers.IO) { store.clear(LIVE_SESSION) }

        override fun exchanges(connectionId: Long) = store.observeExchanges(LIVE_SESSION, connectionId)

        override suspend fun body(exchange: Long, response: Boolean) =
            withContext(Dispatchers.IO) { store.bodies.read(LIVE_SESSION, exchange, response) }

        override suspend fun messages(exchange: Long) =
            withContext(Dispatchers.IO) { store.bodies.readMessages(LIVE_SESSION, exchange) }
    }
}
