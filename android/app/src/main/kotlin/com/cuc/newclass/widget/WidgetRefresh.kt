package com.cuc.newclass.widget

import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs

// In-memory only. A new process must reconstruct timers and alarms even if the
// previous process published RemoteViews just a few seconds ago.
internal class WidgetRefresh(
    val wall: Long, val elapsed: Long, val boundary: Long?,
    private val installed: Set<Int>, data: Map<String, *>,
) {
    private val inputs = data - RENDERED_AT

    fun changed(data: Map<String, *>) = inputs != data - RENDERED_AT

    // Broadcast order is unspecified. Only a successful pass covering these IDs,
    // with identical inputs and no intervening boundary, can satisfy another one.
    fun covers(ids: IntArray, data: Map<String, *>, now: Long, uptime: Long): Boolean =
        uptime - elapsed in 0L..1_500L && now / MINUTE == wall / MINUTE &&
            !due(now, uptime, checkAge = false) && ids.all { it in installed } && !changed(data)

    fun clockChanged(now: Long, uptime: Long) = uptime < elapsed ||
        abs((now - wall) - (uptime - elapsed)) > 5_000L

    fun unsafeCountdown(now: Long, uptime: Long) = clockChanged(now, uptime) ||
        (boundary != null && now - boundary >= MINUTE)

    fun due(now: Long, uptime: Long, checkAge: Boolean) = clockChanged(now, uptime) ||
        (boundary != null && (now >= boundary || (checkAge && uptime - elapsed >= 30 * MINUTE)))

    companion object {
        const val RENDERED_AT = "widget_schedule_rendered_at"
        const val MINUTE = 60_000L
        private val clock = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)

        fun stamp(now: ZonedDateTime) = "${now.format(clock)} 刷新"

        // minuteClock rounds up to whole minutes, then truncates to hours for
        // distances >= 48h. At exactly 48h the very next minute changes format.
        fun hourlyChange(target: Long, now: Long): Long? {
            val minutes = (target - now + MINUTE - 1) / MINUTE
            if (minutes < 48 * 60) return null
            return target - (minutes / 60 * 60 - 1) * MINUTE
        }
    }
}
