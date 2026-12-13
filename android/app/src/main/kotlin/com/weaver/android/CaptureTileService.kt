package com.weaver.android

import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import androidx.core.service.quicksettings.PendingIntentActivityWrapper
import androidx.core.service.quicksettings.TileServiceCompat
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

internal enum class TileAction { START, STOP, REVIEW, WAIT }

internal fun tileAction(phase: Phase, consent: Boolean) = when (phase) {
    Phase.RUNNING -> TileAction.STOP
    Phase.STARTING, Phase.STOPPING -> TileAction.WAIT
    Phase.REVOKED, Phase.DENIED, Phase.STALLED -> TileAction.REVIEW
    else -> if (consent) TileAction.START else TileAction.REVIEW
}

class CaptureTileService : TileService() {
    private val status get() = (application as WeaverApplication).container.capture
    private var listening: Job? = null

    override fun onStartListening() {
        super.onStartListening()
        listening?.cancel()
        listening = CoroutineScope(Dispatchers.Main.immediate).launch {
            status.phase.collectLatest { phase ->
                qsTile?.apply {
                    state = when (phase) {
                        Phase.STARTING, Phase.STOPPING -> Tile.STATE_UNAVAILABLE
                        Phase.RUNNING -> Tile.STATE_ACTIVE
                        else -> Tile.STATE_INACTIVE
                    }
                    subtitle = getString(phase.title())
                    updateTile()
                }
            }
        }
    }

    override fun onStopListening() {
        listening?.cancel()
        super.onStopListening()
    }

    override fun onDestroy() {
        listening?.cancel()
        super.onDestroy()
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun { toggle() } else toggle()
    }

    private fun toggle() {
        val intent = Intent(this, CaptureVpnService::class.java)
        try {
            when (tileAction(status.phase.value, status.reviewed)) {
                TileAction.STOP -> if (!status.alwaysOn.value) startService(intent.setAction(CaptureVpnService.STOP)) else review()
                TileAction.START -> if (VpnService.prepare(this) == null) {
                    startForegroundService(intent.setAction(CaptureVpnService.START))
                } else review()
                TileAction.REVIEW -> review()
                TileAction.WAIT -> Unit
            }
        } catch (_: RuntimeException) {
            review()
        }
    }

    private fun review() {
        val intent = Intent(this, MainActivity::class.java)
            .setAction(REVIEW_CAPTURE)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntentActivityWrapper(this, 2, intent, PendingIntent.FLAG_UPDATE_CURRENT, false)
        TileServiceCompat.startActivityAndCollapse(this, pending)
    }
}

internal const val REVIEW_CAPTURE = "com.weaver.android.REVIEW_CAPTURE"
