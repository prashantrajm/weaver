package com.weaver.android.ui.navigation

import androidx.annotation.DrawableRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.navigation3.runtime.NavKey
import com.weaver.android.R
import com.weaver.traffic.SourceKey
import kotlinx.serialization.Serializable

/**
 * Every screen reachable inside the tab shell. Keys are serializable so each
 * tab's back stack survives process death. Keep arguments to IDs; screens load
 * their own state.
 */
@Serializable
internal sealed interface Route : NavKey

/** Traffic home: apps or domains. */
@Serializable
internal data object Sources : Route

/** One app or domain and its requests. [source] is a [SourceKey.encode] value. */
@Serializable
internal data class Source(val source: String) : Route {
    constructor(key: SourceKey) : this(key.encode())

    val key get() = checkNotNull(SourceKey.decode(source)) { "Invalid source $source" }
}

/** One HTTP exchange. */
@Serializable
internal data class Request(val exchangeId: Long) : Route

/** One connection's metadata, for streams with no readable requests. */
@Serializable
internal data class ConnectionInfo(val connectionId: Long) : Route

@Serializable
internal data object Rules : Route

@Serializable
internal data object Https : Route

@Serializable
internal data object DeveloperGuide : Route

@Serializable
internal data object AppSettings : Route

/** Bottom bar destinations. Each keeps its own back stack. */
internal enum class Tab(
    val root: Route,
    val label: String,
    val selectedIcon: TabIcon,
    val icon: TabIcon,
) {
    TRAFFIC(Sources, "Traffic", TabIcon.Drawable(R.drawable.ic_traffic), TabIcon.Drawable(R.drawable.ic_traffic)),
    RULES(Rules, "Rules", TabIcon.Drawable(R.drawable.ic_rules), TabIcon.Drawable(R.drawable.ic_rules)),
    HTTPS(Https, "HTTPS", TabIcon.Vector(Icons.Filled.Lock), TabIcon.Vector(Icons.Outlined.Lock)),
    SETTINGS(AppSettings, "Settings", TabIcon.Vector(Icons.Filled.Settings), TabIcon.Vector(Icons.Outlined.Settings)),
}

internal sealed interface TabIcon {
    data class Vector(val image: ImageVector) : TabIcon
    data class Drawable(@param:DrawableRes val id: Int) : TabIcon
}
