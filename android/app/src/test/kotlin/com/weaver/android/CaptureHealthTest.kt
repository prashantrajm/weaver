package com.weaver.android

import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class CaptureHealthTest {
    @Test fun recordsAggregateOutcomesAndReplacesPreviousRun() {
        val app = RuntimeEnvironment.getApplication()
        val file = File(app.noBackupFilesDir, "capture-health.json")
        val health = CaptureHealth(app)
        health.open(known = true, named = false)
        health.close(ipv6 = true, received = 42, failed = false)
        health.sample(Phase.RUNNING, 2)
        val sample = JSONObject(file.readText())
        assertEquals(1, sample.getInt("ipv6ClosedWithReply"))
        assertEquals(1, sample.getInt("knownUid"))
        assertEquals(2, sample.getInt("droppedSnapshots"))
        health.sample(Phase.STALLED, 2)
        assertEquals("STALLED", JSONObject(file.readText()).getString("phase"))
        CaptureHealth(app).sample(Phase.RUNNING, 0)
        assertEquals(0, JSONObject(file.readText()).getInt("opened"))
    }
}
