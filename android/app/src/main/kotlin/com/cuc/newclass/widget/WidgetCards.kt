package com.cuc.newclass.widget

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.net.Uri
import android.util.TypedValue
import android.widget.RemoteViews
import com.cuc.newclass.MainActivity
import com.cuc.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import java.time.format.DateTimeFormatter

internal fun Context.openWidget(destination: String) = HomeWidgetLaunchIntent.getActivity(
    this, MainActivity::class.java, Uri.parse("newclass://$destination"),
)

internal fun RemoteViews.card(root: Int, body: Int, photo: Int, theme: WidgetTheme) {
    setInt(root, "setBackgroundResource", when (theme.style.radius) {
        0 -> R.drawable.widget_outline_0
        12 -> R.drawable.widget_outline_12
        32 -> R.drawable.widget_outline_32
        else -> R.drawable.widget_outline
    })
    val bitmap = theme.photo
    show(photo, bitmap != null)
    if (bitmap != null) setImageViewBitmap(photo, bitmap)
    setInt(body, "setBackgroundColor", if (bitmap == null) theme.paper else 0)
}

internal fun RemoteViews.line(id: Int, text: String, color: Int, size: Float) {
    show(id, text.isNotEmpty())
    setTextViewText(id, text)
    setTextColor(id, color)
    setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_SP, size)
}

internal object WidgetCards {
    private val cells = intArrayOf(R.id.week_cell_0, R.id.week_cell_1, R.id.week_cell_2, R.id.week_cell_3,
        R.id.week_cell_4, R.id.week_cell_5, R.id.week_cell_6, R.id.week_cell_7)
    private val time = DateTimeFormatter.ofPattern("HH:mm")

    fun week(context: Context, id: Int, schedule: ScheduleSnapshot, theme: WidgetTheme, width: Int) =
        RemoteViews(context.packageName, R.layout.widget_week).apply {
            card(R.id.widget_week_root, R.id.widget_week_body, R.id.widget_week_photo, theme)
            val click = context.openWidget("schedule")
            setOnClickPendingIntent(R.id.widget_week_root, click)
            setPendingIntentTemplate(android.R.id.list, click)
            val scale = theme.style.scale
            val all = schedule.days.flatten()
            val title = when {
                !schedule.synced -> "尚未同步课表"
                schedule.week == null -> "当前不在教学周"
                else -> "第 ${schedule.week} 周 · " + if (all.isEmpty()) "本周没有课程" else "共 ${all.size} 节"
            }
            val status = if (schedule.failed) "同步失败" else ""
            line(R.id.widget_week_title, listOf(title, status, schedule.rendered).filter { it.isNotEmpty() }
                .joinToString(" · "), theme.ink, 14f * scale)
            val today = schedule.date.dayOfWeek.value
            val font = (if (width >= 340) 11f else 10f) * scale
            cells.forEachIndexed { index, cell ->
                val label = "节一二三四五六日"[index].toString()
                line(cell, label, if (today == index) theme.accent else theme.muted, font)
                setInt(cell, "setBackgroundColor", if (today == index) theme.header else 0)
            }
            // Keep completed lessons, simultaneous courses and empty time slots.
            val slots = if (all.isEmpty()) emptyList() else (schedule.slots + all.map { it.start }).distinct().sorted()
            val rows = slots.mapTo(ArrayList()) { slot ->
                RemoteViews(context.packageName, R.layout.widget_week_row).apply {
                    line(cells[0], if (slot > 0) "$slot" else "—", theme.muted, font)
                    schedule.days.forEachIndexed { day, courses ->
                        val items = courses.filter { it.start == slot }
                        val active = items.any { it.current }
                        val text = items.joinToString("\n\n") { course ->
                            listOf(course.name, course.room, if (course.end > slot) "$slot-${course.end}节" else course.section)
                                .filter { it.isNotBlank() }.joinToString("\n")
                        }
                        val cell = cells[day + 1]
                        line(cell, text.ifEmpty { " " }, if (active) theme.accent else theme.ink, font)
                        setInt(cell, "setBackgroundColor", if (active) theme.header else 0)
                    }
                    setOnClickFillInIntent(R.id.widget_week_row, android.content.Intent())
                }
            }
            val key = "week/${schedule.date}/${schedule.days.hashCode()}/${slots.hashCode()}/$font/${theme.cacheKey}"
            ScheduleWidgetService.bindRows(context, this, id, key, rows)
        }

    fun focus(
        context: Context, theme: WidgetTheme, height: Int, destination: String,
        title: String, value: String, detail: String = "", status: String = "", timer: Boolean = false,
    ) = RemoteViews(context.packageName, R.layout.widget_focus).apply {
        card(R.id.widget_focus_root, R.id.widget_focus_body, R.id.widget_focus_photo, theme)
        setOnClickPendingIntent(R.id.widget_focus_root, context.openWidget(destination))
        val scale = theme.style.scale
        val room = height / (context.resources.configuration.fontScale * scale) - if (timer) 16 else 0
        line(R.id.focus_title, title, theme.accent, (if (room < 50) 10f else 12f) * scale)
        line(R.id.focus_value, value, theme.ink, (if (room < 50) 13f else if (room < 105) 17f else 21f) * scale)
        line(R.id.focus_detail, if (room >= 62) detail else "", theme.ink, 12f * scale)
        line(R.id.focus_status, if (room >= 82) status else "", theme.muted, 10f * scale)
        setContentDescription(R.id.widget_focus_root, listOf(title, value, detail, status).filter { it.isNotEmpty() }.joinToString("，"))
    }

    fun next(context: Context, schedule: ScheduleSnapshot, theme: WidgetTheme, height: Int): RemoteViews {
        val next = schedule.next ?: return focus(context, theme, height, "schedule", "下一节课",
            if (!schedule.synced) "尚未同步课表" else "暂无后续课程", detail = schedule.rendered)
        val day = when (next.date) {
            schedule.date -> "今天"
            schedule.date.plusDays(1) -> "明天"
            else -> "${next.date.monthValue}/${next.date.dayOfMonth}"
        }
        val course = next.course
        val title = "$day ${course.startTime?.format(time)}" + if (schedule.failed) " · 缓存" else ""
        val detail = listOf(course.room, course.teacher).filter { it.isNotBlank() }.joinToString(" · ")
        val small = height < 78 * theme.style.scale * context.resources.configuration.fontScale
        val name = if (small && course.room.isNotBlank()) "${course.name} · ${course.room}" else course.name
        val status = listOf(schedule.rendered, course.section).filter { it.isNotBlank() }.joinToString(" · ")
        return focus(context, theme, height, "schedule", title, name, detail, status, timer = true)
    }

    fun weather(context: Context, weather: WidgetWeather?, theme: WidgetTheme, height: Int): RemoteViews {
        val expanded = height >= 120 * theme.style.scale * context.resources.configuration.fontScale
        val detail = when {
            weather == null -> "点此打开今日页"
            expanded -> listOf(weather.forecast, weather.detail).filter { it.isNotBlank() }.joinToString("\n")
            else -> weather.forecast
        }
        return focus(context, theme, height, "schedule", if (weather?.stale == true) "校园天气 · 缓存" else "校园天气",
            weather?.summary ?: "暂无天气", detail, weather?.let { "${it.updated} · Open-Meteo" }.orEmpty())
    }

    fun extras(context: Context, views: RemoteViews, weather: WidgetWeather?, tasks: List<PlannerRow>, theme: WidgetTheme) = with(views) {
        card(R.id.widget_extra_root, R.id.widget_extra_body, R.id.widget_extra_photo, theme)
        val sky = weather?.let { "${it.summary}${if (it.stale) " · 缓存" else ""}\n${it.forecast}" } ?: "校园天气\n暂无天气 · 点此查看"
        val task = tasks.firstOrNull()
        val todo = if (task == null) "暂无待办\n点此添加作业" else "待办 ${tasks.size} · ${task.title.take(20)}\n${task.detail}"
        line(R.id.widget_extra_weather, if (theme.style.weather) sky else "", theme.ink, 12f * theme.style.scale)
        line(R.id.widget_extra_tasks, if (theme.style.tasks) todo else "", if (task?.late == true) theme.error else theme.ink, 12f * theme.style.scale)
        setOnClickPendingIntent(R.id.widget_extra_weather, context.openWidget("schedule"))
        setOnClickPendingIntent(R.id.widget_extra_tasks, context.openWidget("tasks"))
    }

    fun chart(values: List<Double>, accent: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(360, 64, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = accent; strokeWidth = 4f; strokeCap = Paint.Cap.ROUND }
        val low = values.minOrNull() ?: 0.0
        val span = ((values.maxOrNull() ?: low) - low).coerceAtLeast(0.01)
        fun x(i: Int) = 6f + 348f * i / values.lastIndex
        fun y(i: Int) = 57f - ((values[i] - low) / span).toFloat() * 50f
        for (i in 1..values.lastIndex) canvas.drawLine(x(i - 1), y(i - 1), x(i), y(i), paint)
        canvas.drawCircle(x(values.lastIndex), y(values.lastIndex), 5f, paint)
        return bitmap
    }
}
