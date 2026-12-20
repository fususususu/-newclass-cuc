package com.cuc.newclass.widget

import org.json.JSONArray
import org.json.JSONObject
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAdjusters
import java.util.Locale

internal enum class WidgetSize {
    COMPACT, WIDE, LARGE;

    companion object {
        fun fromDp(width: Int, height: Int): WidgetSize = when {
            width < 220 -> COMPACT
            height < 220 -> WIDE
            else -> LARGE
        }
    }
}

data class WidgetCourse(
    val name: String,
    val room: String,
    val start: Int,
    val section: String,
    val startTime: LocalTime?,
    val endTime: LocalTime?,
    val teacher: String = "",
    val current: Boolean = false,
    val color: Int? = null,
    val end: Int = start,
)

data class DatedCourse(val date: LocalDate, val course: WidgetCourse, val at: Long)

data class ScheduleSnapshot(
    val date: LocalDate,
    val synced: Boolean,
    val todays: List<WidgetCourse>,
    val upcoming: List<WidgetCourse>,
    val nextRefresh: Long,
    val tomorrow: List<WidgetCourse> = emptyList(),
    val countdownUntil: Long? = null,
    val updated: String = "",
    val failed: Boolean = false,
    val week: Int? = null,
    val days: List<List<WidgetCourse>> = emptyList(),
    val slots: List<Int> = emptyList(),
    val next: DatedCourse? = null,
    // Local full render time, independent of the schedule's fetchedAt / updated.
    val rendered: String = "",
) {
    val showingTomorrow get() = tomorrow.isNotEmpty()
    val displayDate get() = if (showingTomorrow) date.plusDays(1) else date
    val rows get() = if (showingTomorrow) tomorrow else upcoming
    val inClass get() = upcoming.any { it.current }
}

internal data class ElectricitySnapshot(
    val degree: String = "",
    val build: String = "",
    val room: String = "",
    val updated: String = "",
    val failed: Boolean = false,
    val trend: List<Double> = emptyList(),
) {
    val change: String get() {
        if (trend.size < 2) return ""
        val delta = trend.last() - trend[trend.lastIndex - 1]
        return String.format(Locale.ROOT, "较上次 %+.2f 度", delta)
    }
}

// Parse once at a single local instant. Neither an adapter bind nor a second widget
// should advance the day independently of the date, countdown and alarm.
internal object WidgetSnapshot {
    private val parseClock = DateTimeFormatter.ofPattern("H:mm", Locale.ROOT)
        .withResolverStyle(ResolverStyle.STRICT)
    private val clock = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)
    private val stamp = DateTimeFormatter.ofPattern("M/d HH:mm", Locale.ROOT)

    private fun String.asTime() = runCatching { LocalTime.parse(this, parseClock) }.getOrNull()
    private fun String?.asJson() = this?.let { runCatching { JSONObject(it) }.getOrNull() }
    private fun JSONObject.text(key: String) = if (isNull(key)) "" else optString(key).trim()

    private fun JSONObject.updated(now: ZonedDateTime): String {
        val millis = optLong("fetchedAt", 0L)
        if (millis <= 0) return text("updated")
        val time = Instant.ofEpochMilli(millis).atZone(now.zone)
        return time.format(if (time.toLocalDate() == now.toLocalDate()) clock else stamp)
    }

    fun electricity(raw: String?, now: ZonedDateTime, failed: Boolean): ElectricitySnapshot {
        val data = raw.asJson()
        if (data == null || data.text("state") != "ok") {
            return ElectricitySnapshot(failed = failed || (raw != null && data?.text("state") != "none"))
        }
        val parts = data.text("room").split('·').map { it.trim() }
        val building = data.text("build").ifEmpty { if (parts.size > 1) parts.first() else "" }
        val floor = data.text("floor").ifEmpty { if (parts.size > 2) parts[1] else "" }
        val room = data.text("roomName").ifEmpty { parts.last() }
        val degree = data.text("degree")
        val trend = data.optJSONArray("trend")?.let { readings ->
            (maxOf(0, readings.length() - 12) until readings.length()).mapNotNull {
                (readings.opt(it) as? Number)?.toDouble()?.takeIf { value -> value.isFinite() }
            }.takeIf { it.lastOrNull() == degree.toDoubleOrNull() && it.size >= 2 }
        }.orEmpty()
        return ElectricitySnapshot(
            degree, building, listOf(floor, room).filter { it.isNotBlank() }.joinToString(" · "),
            data.updated(now), failed || degree.isBlank(), trend,
        )
    }

    fun schedule(
        raw: String?,
        now: ZonedDateTime,
        showTomorrow: Boolean = true,
        failed: Boolean = false,
    ): ScheduleSnapshot {
        val today = now.toLocalDate()
        val midnight = today.plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
        val data = raw.asJson()
        val courses = data?.optJSONArray("courses")
        if (data == null || data.text("state") != "synced" || courses == null) {
            return ScheduleSnapshot(
                today, false, emptyList(), emptyList(), midnight,
                failed = failed || (raw != null && data?.text("state") != "unsynced"),
            )
        }
        val monday = today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
        val firstMonday = runCatching {
            LocalDate.parse(data.text("semesterStart"))
                .with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
        }.getOrNull()
        val week = if (firstMonday != null) ChronoUnit.WEEKS.between(firstMonday, monday).toInt() + 1
            else data.optInt("week", 1)
        val maxWeek = data.optInt("maxWeek", 52).coerceAtMost(104)
        val days = List(7) { mutableListOf<WidgetCourse>() }
        val nextMonday = mutableListOf<WidgetCourse>()
        var next: DatedCourse? = null
        fun boundary(date: LocalDate, time: LocalTime) = date.atTime(time).atZone(now.zone).toInstant().toEpochMilli()
        for (index in 0 until courses.length()) {
            val item = courses.optJSONObject(index) ?: continue
            val day = item.optInt("day")
            if (day !in 1..7) continue
            val weeks = item.optJSONArray("weeks")
            val from = item.text("startTime").asTime()
            val to = item.text("endTime").asTime()
            val reversed = from != null && to != null && from >= to
            val start = if (reversed) null else from
            val end = if (reversed) null else to
            val course = WidgetCourse(
                name = item.text("name"), room = item.text("room"), start = item.optInt("start"),
                end = item.optInt("end", item.optInt("start")),
                section = item.text("section").ifEmpty { item.text("time") },
                startTime = start, endTime = end, teacher = item.text("teacher"),
                color = (item.opt("color") as? Number)?.toInt(),
            )
            if (week in 1..maxWeek && matchesWeek(weeks, week)) {
                val current = day == today.dayOfWeek.value && start != null && end != null &&
                    now.toLocalTime() >= start && now.toLocalTime() < end
                days[day - 1].add(course.copy(current = current))
            }
            if (day == 1 && week + 1 in 1..maxWeek && matchesWeek(weeks, week + 1)) nextMonday.add(course)
            if (start == null) continue
            // A weekend or a gap in an alternating-week course can span more than one day.
            val passed = day < today.dayOfWeek.value || (day == today.dayOfWeek.value && start <= now.toLocalTime())
            val earliest = maxOf(1, if (passed) week + 1 else week)
            val candidate = if (weeks == null || weeks.length() == 0) earliest else
                (0 until weeks.length()).map { weeks.optInt(it) }.filter { it >= earliest }.minOrNull() ?: continue
            if (candidate > maxWeek) continue
            val date = monday.plusWeeks((candidate - week).toLong()).plusDays(day - 1L)
            val at = boundary(date, start)
            if (at > now.toInstant().toEpochMilli() && (next == null || at < next.at)) next = DatedCourse(date, course, at)
        }
        days.forEach { it.sortBy(WidgetCourse::start) }
        val todays = days[today.dayOfWeek.value - 1]
        val upcoming = todays.filter { it.endTime == null || now.toLocalTime() < it.endTime }
        val tomorrow = if (!showTomorrow || upcoming.isNotEmpty()) emptyList()
            else days.getOrNull(today.dayOfWeek.value) ?: nextMonday.sortedBy(WidgetCourse::start)
        val slots = data.optJSONArray("slotStarts")?.let { values ->
            (0 until values.length()).map { values.optInt(it) }.filter { it > 0 }
        }.orEmpty()
        val starts = upcoming.mapNotNull { it.startTime }.filter { it > now.toLocalTime() }
        val ends = upcoming.mapNotNull { it.endTime }
        val nextRefresh = (starts + ends).map { boundary(today, it) }
            .filter { it > now.toInstant().toEpochMilli() && it < midnight }.minOrNull() ?: midnight
        val currentEnd = upcoming.filter { it.current }.mapNotNull { it.endTime }.minOrNull()
        val countdown = (currentEnd ?: starts.minOrNull())?.let { boundary(today, it) }
            ?: tomorrow.mapNotNull { it.startTime }.minOrNull()?.let { boundary(today.plusDays(1), it) }
        return ScheduleSnapshot(
            today, true, todays, upcoming, nextRefresh, tomorrow,
            countdown?.takeIf { it > now.toInstant().toEpochMilli() }, data.updated(now), failed,
            week.takeIf { it in 1..maxWeek }, days, slots, next,
        )
    }

    private fun matchesWeek(weeks: JSONArray?, week: Int): Boolean =
        weeks == null || weeks.length() == 0 || (0 until weeks.length()).any { weeks.optInt(it) == week }
}
