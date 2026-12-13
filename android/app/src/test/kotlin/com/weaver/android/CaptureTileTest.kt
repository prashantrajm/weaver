package com.weaver.android

import org.junit.Assert.assertEquals
import org.junit.Test

class CaptureTileTest {
    @Test fun notificationReportsTheInstalledModeAfterStartup() {
        assertEquals(R.string.starting, captureNotice(null))
        assertEquals(R.string.vpn_notice, captureNotice(false))
        assertEquals(R.string.vpn_notice_inspecting, captureNotice(true))
    }

    @Test fun systemStartRequiresAlwaysOnAndPriorReview() {
        org.junit.Assert.assertEquals(CaptureCommand.IGNORE, captureCommand(null, true, false))
        org.junit.Assert.assertEquals(CaptureCommand.IGNORE, captureCommand(null, false, true))
        org.junit.Assert.assertEquals(CaptureCommand.START, captureCommand(null, true, true))
        org.junit.Assert.assertEquals(CaptureCommand.IGNORE, captureCommand(CaptureVpnService.STOP, true, true))
        org.junit.Assert.assertEquals(CaptureCommand.STOP, captureCommand(CaptureVpnService.STOP, false, true))
    }
    @Test fun firstUseAndRevocationRequireReview() {
        assertEquals(TileAction.REVIEW, tileAction(Phase.IDLE, false))
        assertEquals(TileAction.REVIEW, tileAction(Phase.REVOKED, true))
        assertEquals(TileAction.REVIEW, tileAction(Phase.DENIED, true))
        assertEquals(TileAction.REVIEW, tileAction(Phase.STALLED, true))
        assertEquals(TileAction.START, tileAction(Phase.IDLE, true))
    }

    @Test fun preventsDuplicateActionsWhileChangingState() {
        assertEquals(TileAction.WAIT, tileAction(Phase.STARTING, true))
        assertEquals(TileAction.WAIT, tileAction(Phase.STOPPING, true))
        assertEquals(TileAction.STOP, tileAction(Phase.RUNNING, false))
    }
}
