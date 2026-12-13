package com.weaver.android

import android.app.Application
import android.os.Build
import com.weaver.data.AndroidCaKeyStore
import com.weaver.data.CaKeyStore
import com.weaver.data.CertificateAuthority
import com.weaver.data.ConnectionStore
import com.weaver.model.Connection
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
}

internal const val LIVE_LIMIT = 1000

internal class AppContainer(application: Application) {
    val store by lazy { ConnectionStore.open(application) }

    val capture = CaptureStatus()

    val certificateFile = application.noBackupFilesDir.resolve("public.der")

    /** Tests replace this before first use of [authority]; Robolectric has no AndroidKeyStore. */
    var caKeys: CaKeyStore = AndroidCaKeyStore()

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
    }
}
