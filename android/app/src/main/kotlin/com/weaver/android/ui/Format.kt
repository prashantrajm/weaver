package com.weaver.android.ui

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Short human sizes: 512 B, 4.2 KB, 1.3 MB. Decimal units, like Android's file sizes. */
internal fun formatBytes(bytes: Long): String = when {
    bytes < 1_000 -> "$bytes B"
    bytes < 1_000_000 -> String.format(Locale.US, "%.1f KB", bytes / 1_000.0)
    bytes < 1_000_000_000 -> String.format(Locale.US, "%.1f MB", bytes / 1_000_000.0)
    else -> String.format(Locale.US, "%.1f GB", bytes / 1_000_000_000.0)
}

private val clock = DateTimeFormatter.ofPattern("HH:mm:ss", Locale.US)
private val dated = DateTimeFormatter.ofPattern("d MMM HH:mm", Locale.US)

/** Wall-clock time, with the date only when it is not today. */
internal fun formatTime(millis: Long, zone: ZoneId = ZoneId.systemDefault(), today: LocalDate = LocalDate.now(zone)): String {
    val time = Instant.ofEpochMilli(millis).atZone(zone)
    return if (time.toLocalDate() == today) clock.format(time) else dated.format(time)
}

/** Coarse age for list rows: now, 42s, 5m, 3h, 2d. */
internal fun formatAge(millis: Long, now: Long = System.currentTimeMillis()): String {
    val seconds = ((now - millis) / 1000).coerceAtLeast(0)
    return when {
        seconds < 5 -> "now"
        seconds < 60 -> "${seconds}s ago"
        seconds < 3_600 -> "${seconds / 60}m ago"
        seconds < 86_400 -> "${seconds / 3_600}h ago"
        else -> "${seconds / 86_400}d ago"
    }
}

/** "1 request" / "3 requests". English only, like the rest of the UI copy. */
internal fun plural(count: Int, one: String, many: String = one + "s") = "$count ${if (count == 1) one else many}"

/** The bare host for an avatar letter: drops a leading "www." and IP brackets. */
internal fun avatarLetter(title: String): String =
    title.removePrefix("www.").trimStart('[').firstOrNull { it.isLetterOrDigit() }?.uppercase() ?: "?"
