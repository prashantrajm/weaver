package com.weaver.android

import android.app.Application
import com.weaver.data.ConnectionStore
import com.weaver.data.record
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
    suspend fun loadSamples()
    suspend fun clearSamples()
}

internal class AppContainer(application: Application) {
    val store by lazy { ConnectionStore.open(application) }

    val capture = CaptureStatus()

    // Keep demo records separate from every user session, including when clearing.
    val demo = object : InspectorSession {
        private val session = "demo"
        override val records = flow { emitAll(store.observe(session)) }.flowOn(Dispatchers.IO)

        override suspend fun loadSamples() = withContext(Dispatchers.IO) {
            store.record(session) { writer ->
                sampleConnections.forEach { check(writer.offer(it)) }
            }
        }

        override suspend fun clearSamples() = withContext(Dispatchers.IO) { store.clear(session) }
    }
}
