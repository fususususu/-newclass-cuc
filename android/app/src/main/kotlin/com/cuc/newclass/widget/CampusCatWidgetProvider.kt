package com.cuc.newclass.widget

import android.content.Context
import android.graphics.BitmapFactory
import android.util.Base64
import android.widget.RemoteViews
import com.cuc.newclass.R
import org.json.JSONObject
import java.time.ZonedDateTime

class CampusCatWidgetProvider : CampusWidgetProvider()

internal class CatWidget(raw: String?) {
    private val data = runCatching { JSONObject(raw.orEmpty()) }.getOrNull()
    val ready = data?.optString("state") == "ready"

    // Match CatScene.forDay. The shared schedule already refreshes at midnight
    // and class boundaries. Add only pose transitions, never a ticking timer.
    fun nextChange(now: ZonedDateTime, schedule: ScheduleSnapshot): Long? {
        if (!ready) return null
        val times = listOf(6, 8, 11, 13, 14, 17, 19, 21).map {
            now.toLocalDate().atTime(it, 0).atZone(now.zone).toInstant().toEpochMilli()
        }
        val offset = if (schedule.inClass) 10 else 60
        val change = schedule.countdownUntil?.takeUnless { schedule.showingTomorrow }?.minus(offset * 60_000L)
        return (times + listOfNotNull(change)).filter { it > now.toInstant().toEpochMilli() }.minOrNull()
    }

    private fun scene(now: ZonedDateTime, schedule: ScheduleSnapshot): String {
        val minute = now.hour * 60 + now.minute
        val activeEnd = schedule.todays.filter { it.current }.mapNotNull { it.endTime }.minOrNull()
        if (activeEnd != null) return if (activeEnd.toSecondOfDay() / 60 - minute <= 10) "desk" else "reading"
        val next = schedule.todays.filter { it.endTime != null }.mapNotNull { it.startTime }
            .filter { it > now.toLocalTime() }.minOrNull()
        if (next != null && next.toSecondOfDay() / 60 - minute <= 60) return "bag"
        if (now.hour >= 21 || now.hour < 6) return "night"
        val today = now.toLocalDate().toString()
        val vacations = data?.optJSONArray("vacations")
        if (next == null && vacations != null) {
            for (i in 0 until vacations.length()) {
                val range = vacations.optJSONArray(i) ?: continue
                if (today in range.optString(0)..range.optString(1)) return "vacation"
            }
        }
        return when (now.hour) {
            6, 7 -> "stretch"
            11, 12, 17, 18 -> "meal"
            14, 15, 16, 19, 20 -> "study"
            else -> "asleep"
        }
    }

    private fun festival(now: ZonedDateTime): String {
        val date = now.toLocalDate().toString()
        val fallback = when (date.takeLast(5)) {
            "01-01" -> "新年小灯笼"
            "09-10" -> "教师节小花"
            "05-01", "10-01" -> "节日蝴蝶结"
            else -> ""
        }
        return data?.optJSONObject("festivals")?.optString(date, fallback) ?: fallback
    }

    fun render(context: Context, theme: WidgetTheme, height: Int, now: ZonedDateTime,
               schedule: ScheduleSnapshot, weather: WidgetWeather?): RemoteViews {
        if (!ready || data == null) return WidgetCards.focus(context, theme, height, "cat", "校园橘猫",
            if (data?.optString("state") == "disabled") "养成已关闭" else "打开猫咪小屋", "点按查看设置")
        val pose = scene(now, schedule)
        val label = data.optJSONObject("labels")?.optString(pose).orEmpty()
        val name = data.optString("nickname", "小橘") + " · Lv." + data.optInt("level", 1)
        val growth = "${data.optString("role")} · 小鱼干 × ${data.optInt("fish")}"
        val decoration = listOf(festival(now), weather?.takeUnless { it.stale }?.catAccessory.orEmpty())
            .filter { it.isNotBlank() }.joinToString(" · ")
        val scale = theme.style.scale
        val room = height / (scale * context.resources.configuration.fontScale)
        val art = if (theme.style.textOnly) null else runCatching {
            val encoded = data?.optJSONObject("art")?.optString(pose).orEmpty()
            if (encoded.length !in 1..65536) return@runCatching null
            val bytes = Base64.decode(encoded, Base64.DEFAULT)
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        }.getOrNull()
        return RemoteViews(context.packageName, R.layout.widget_campus_cat).apply {
            card(R.id.widget_cat_root, R.id.widget_cat_body, R.id.widget_cat_photo, theme)
            setOnClickPendingIntent(R.id.widget_cat_root, context.openWidget("cat"))
            show(R.id.widget_cat_pose, art != null)
            if (art != null) setImageViewBitmap(R.id.widget_cat_pose, art)
            line(R.id.widget_cat_name, name, theme.accent, 13f * scale)
            line(R.id.widget_cat_scene, label, theme.ink, 12f * scale)
            line(R.id.widget_cat_detail, if (room >= 90) decoration else "", theme.muted, 10f * scale)
            line(R.id.widget_cat_growth, if (room >= 120 || (room >= 90 && decoration.isEmpty())) growth else "", theme.muted, 10f * scale)
            setContentDescription(R.id.widget_cat_root, listOf(name, label, decoration, growth, "打开猫咪小屋")
                .filter { it.isNotEmpty() }.joinToString("，"))
        }
    }
}
