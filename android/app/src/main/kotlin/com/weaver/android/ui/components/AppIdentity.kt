package com.weaver.android.ui.components

import android.content.pm.PackageManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.core.graphics.drawable.toBitmap
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What the launcher shows for a package. Both fields are null for packages Weaver cannot see. */
@Immutable
internal data class AppIdentity(val label: String?, val icon: ImageBitmap?)

/**
 * Labels and icons by package, loaded off the main thread once per process.
 * Lists show hundreds of rows, so composables must never hit PackageManager directly.
 */
internal class AppIdentities(private val packages: PackageManager?) {
    private val cache = ConcurrentHashMap<String, AppIdentity>()

    fun cached(packageName: String): AppIdentity? = cache[packageName]

    suspend fun load(packageName: String): AppIdentity = cache[packageName] ?: withContext(Dispatchers.IO) {
        val identity = runCatching {
            val manager = checkNotNull(packages)
            val info = manager.getApplicationInfo(packageName, 0)
            AppIdentity(
                label = manager.getApplicationLabel(info).toString().takeIf { it.isNotBlank() && it != packageName },
                icon = manager.getApplicationIcon(info).toBitmap(96, 96).asImageBitmap(),
            )
        }.getOrElse { AppIdentity(null, null) }
        cache.putIfAbsent(packageName, identity) ?: identity
    }
}

internal val LocalAppIdentities = staticCompositionLocalOf { AppIdentities(null) }

@Composable
internal fun rememberAppIdentity(packageName: String?): AppIdentity? {
    val identities = LocalAppIdentities.current
    val identity by produceState(packageName?.let(identities::cached), packageName) {
        value = packageName?.let { identities.load(it) }
    }
    return identity
}
