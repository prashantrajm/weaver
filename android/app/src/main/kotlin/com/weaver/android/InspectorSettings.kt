package com.weaver.android

import android.content.Context
import androidx.core.content.edit
import com.weaver.data.Retention
import com.weaver.traffic.SourceKey
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

internal enum class Appearance { System, Light, Dark }
internal data class Preferences(
    val appearance: Appearance = Appearance.System,
    val blockQuic: Boolean = true,
    val days: Int = 7,
    val megabytes: Int = 2000,
) {
    val retention get() = Retention(megabytes * 1_000_000L, days * 86_400_000L)
}

/** Apps and domains kept at the top of Traffic. */
internal interface Pins {
    val pins: StateFlow<Set<SourceKey>>
    fun pin(key: SourceKey, pin: Boolean)
}

internal class InspectorSettings(context: Context) : Pins {
    private val prefs = context.getSharedPreferences("inspector", Context.MODE_PRIVATE)
    var lockEnabled: Boolean
        get() = prefs.getBoolean("lock", false)
        set(value) = prefs.edit { putBoolean("lock", value) }

    var reviewedCapture: Boolean
        get() = prefs.getBoolean("reviewedCapture", false)
        set(value) = prefs.edit { putBoolean("reviewedCapture", value) }

    private val current = MutableStateFlow(Preferences(
        appearance = Appearance.entries.find { it.name == prefs.getString("appearance", null) } ?: Appearance.System,
        blockQuic = prefs.getBoolean("blockQuic", true),
        days = prefs.getInt("days", 7),
        megabytes = prefs.getInt("megabytes", 2000),
    ))
    val state = current.asStateFlow()

    private val pinned = MutableStateFlow(
        prefs.getStringSet("pins", emptySet()).orEmpty().mapNotNull(SourceKey::decode).toSet(),
    )

    override val pins = pinned.asStateFlow()

    override fun pin(key: SourceKey, pin: Boolean) {
        val next = if (pin) pinned.value + key else pinned.value - key
        prefs.edit { putStringSet("pins", next.map(SourceKey::encode).toSet()) }
        pinned.value = next
    }

    fun save(value: Preferences) {
        prefs.edit {
            putString("appearance", value.appearance.name)
            putBoolean("blockQuic", value.blockQuic)
            putInt("days", value.days)
            putInt("megabytes", value.megabytes)
        }
        current.value = value
    }
}
