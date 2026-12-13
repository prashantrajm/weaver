package com.weaver.android

import android.app.Application
import com.weaver.data.ConnectionStore
import com.weaver.model.Connection
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.withContext

class WeaverApplication : Application() {
    internal val container by lazy { AppContainer(this) }
}

internal interface InspectorSession {
    val records: Flow<List<Connection>>
    suspend fun clear()
}

internal class AppContainer(application: Application) {
    val store by lazy { ConnectionStore.open(application) }

    val capture = CaptureStatus()

    val live = object : InspectorSession {
        override val records = flow { emitAll(store.observe(LIVE_SESSION)) }.flowOn(Dispatchers.IO)

        override suspend fun clear() = withContext(Dispatchers.IO) { store.clear(LIVE_SESSION) }
    }
}
