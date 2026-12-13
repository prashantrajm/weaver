package com.weaver.android

import android.content.Context
import android.os.PowerManager
import android.os.SystemClock
import android.util.AtomicFile
import java.io.File
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONObject

/** Debug builds keep one local aggregate snapshot per run. No endpoints or app identifiers. */
internal class CaptureHealth(private val context: Context) {
    private val opened = AtomicLong()
    private val knownUid = AtomicLong()
    private val names = AtomicLong()
    private val closed = AtomicLong()
    private val failures = AtomicLong()
    private val ipv4Replies = AtomicLong()
    private val ipv6Replies = AtomicLong()
    val networkChanges = AtomicLong()
    private var screenOffSamples = 0L
    private val start = SystemClock.elapsedRealtime()
    private val startedAt = System.currentTimeMillis()

    fun open(known: Boolean, named: Boolean) {
        opened.incrementAndGet()
        if (known) knownUid.incrementAndGet()
        if (named) names.incrementAndGet()
    }

    fun close(ipv6: Boolean, received: Long, failed: Boolean) {
        closed.incrementAndGet()
        if (failed) failures.incrementAndGet()
        if (received > 0) (if (ipv6) ipv6Replies else ipv4Replies).incrementAndGet()
    }

    // One IO coroutine owns the file. A failed diagnostic write must never stop forwarding.
    fun sample(phase: Phase, dropped: Long) {
        try {
            if (!context.getSystemService(PowerManager::class.java).isInteractive) screenOffSamples++
            val data = JSONObject()
                .put("startedAtMillis", startedAt)
                .put("sampledAtMillis", System.currentTimeMillis())
                .put("elapsedMillis", SystemClock.elapsedRealtime() - start)
                .put("phase", phase.name)
                .put("opened", opened.get())
                .put("knownUid", knownUid.get())
                .put("dnsHints", names.get())
                .put("closed", closed.get())
                .put("failed", failures.get())
                .put("ipv4ClosedWithReply", ipv4Replies.get())
                .put("ipv6ClosedWithReply", ipv6Replies.get())
                .put("networkChanges", networkChanges.get())
                .put("screenOffSamples", screenOffSamples)
                .put("droppedSnapshots", dropped)
            val file = AtomicFile(File(context.noBackupFilesDir, "capture-health.json"))
            val output = file.startWrite()
            try {
                output.write(data.toString().toByteArray())
                file.finishWrite(output)
            } catch (failure: Exception) {
                file.failWrite(output)
            }
        } catch (_: Exception) {
            // Try again at the next sample.
        }
    }
}
