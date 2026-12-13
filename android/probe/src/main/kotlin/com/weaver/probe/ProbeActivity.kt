package com.weaver.probe

import android.app.Activity
import android.os.Bundle
import android.util.Log
import android.widget.TextView
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/** Sends a fixed set of HTTPS requests on launch and shows each result. */
class ProbeActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val view = TextView(this).apply { setPadding(48, 96, 48, 48) }
        setContentView(view)
        thread {
            val lines = REQUESTS.map { (method, url, body) ->
                val result = runCatching { send(method, url, body) }.getOrElse { "failed: $it" }
                "$method $url → $result".also { Log.i(TAG, it) }
            }
            runOnUiThread { view.text = lines.joinToString("\n\n") }
        }
    }

    private fun send(method: String, url: String, body: String?): String {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = TIMEOUT
            connection.readTimeout = TIMEOUT
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(body.toByteArray()) }
            }
            val size = connection.inputStream.use { it.readBytes().size }
            return "${connection.responseCode}, $size bytes"
        } finally {
            connection.disconnect()
        }
    }

    private companion object {
        const val TAG = "WeaverProbe"
        const val TIMEOUT = 15_000
        val REQUESTS = listOf(
            Triple("GET", "https://example.com/", null),
            Triple("GET", "https://www.google.com/generate_204", null),
            Triple("POST", "https://postman-echo.com/post", """{"probe":"weaver"}"""),
        )
    }
}
