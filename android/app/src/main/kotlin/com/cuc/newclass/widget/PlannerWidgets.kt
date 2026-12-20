package com.cuc.newclass.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.res.Configuration
import android.net.Uri
import android.widget.RemoteViews
import com.cuc.newclass.MainActivity
import com.cuc.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import android.util.TypedValue
import org.json.JSONArray
import java.time.Instant
import java.time.LocalDate
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

class TasksWidgetProvider : CampusWidgetProvider()
class CountdownWidgetProvider : CampusWidgetProvider()

internal data class PlannerRow(val title: String, val detail: String, val at: Long, val late: Boolean = false)

internal object PlannerWidgets {
    private val clock = DateTimeFormatter.ofPattern("HH:mm")
    private val dateTime = DateTimeFormatter.ofPattern("M/d HH:mm")

    fun rows(raw: String?, tasks: Boolean, now: ZonedDateTime): List<PlannerRow> {
        val array = runCatching { JSONArray(raw ?: "[]") }.getOrNull() ?: return emptyList()
        val today = now.toLocalDate()
        return buildList {
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                val title = item.optString("title").trim().takeIf { it.isNotEmpty() } ?: continue
                if (tasks) {
                    val at = item.optLong("due", 0)
                    if (at <= 0) continue
                    val due = Instant.ofEpochMilli(at).atZone(now.zone)
                    val late = !due.isAfter(now)
                    val detail = when {
                        late -> "已逾期 · ${due.format(dateTime)}"
                        due.toLocalDate() == today -> "今天 ${due.format(clock)} 截止"
                        due.toLocalDate() == today.plusDays(1) -> "明天 ${due.format(clock)} 截止"
                        else -> "${due.format(dateTime)} 截止"
                    }
                    add(PlannerRow(title, detail, at, late))
                } else {
                    val date = runCatching { LocalDate.parse(item.optString("date")) }.getOrNull() ?: continue
                    val end = runCatching { LocalDate.parse(item.optString("end")) }.getOrNull() ?: date
                    if (end < today || end < date) continue
                    val days = ChronoUnit.DAYS.between(today, date)
                    val text = when {
                        days < 0 -> "进行中 · 至 ${end.monthValue}/${end.dayOfMonth}"
                        days == 0L -> "就是今天"
                        else -> "还有 $days 天 · ${date.monthValue}/${date.dayOfMonth}"
                    }
                    val label = if (item.optBoolean("tentative")) "$title（暂定）" else title
                    add(PlannerRow(label, text, date.atStartOfDay(now.zone).toInstant().toEpochMilli()))
                }
            }
        }.sortedBy { it.at }
    }

    fun update(
        context: Context, manager: AppWidgetManager, data: Map<String, *>, now: ZonedDateTime,
        taskIds: IntArray, dateIds: IntArray,
    ): Long? {
        if (taskIds.isEmpty() && dateIds.isEmpty()) return null
        val landscape = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        var refresh = now.toLocalDate().plusDays(1).atStartOfDay(now.zone).toInstant().toEpochMilli()
        for ((tasks, widgets) in listOf(true to taskIds, false to dateIds)) {
            if (widgets.isEmpty()) continue
            val items = rows(data[if (tasks) "planner_tasks" else "planner_countdowns"] as? String, tasks, now)
            if (tasks) items.firstOrNull { !it.late }?.let { refresh = minOf(refresh, it.at) }
            val title = if (tasks) "待办 · ${items.size}" else "倒计时"
            val target = Uri.parse(if (tasks) "newclass://tasks" else "newclass://calendar")
            val click = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, target)
            for (id in widgets) {
                val options = manager.getAppWidgetOptions(id)
                val height = options.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
                val colors = WidgetRenderer.themeFor(context, data, id)
                val scale = colors.style.scale
                if (!tasks && height < 105) {
                    val row = items.firstOrNull()
                    val width = options.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
                    val detail = row?.detail?.substringBefore(" · ") ?: "点此查看校历"
                    val value = if (width >= 100) detail else detail.removePrefix("还有 ").replace(" ", "")
                    val compact = WidgetCards.focus(context, colors, height, "calendar",
                        row?.title ?: "暂无倒计时", value, row?.detail?.substringAfter(" · ", "").orEmpty())
                    if (width in 1..85) {
                        val inset = (context.resources.displayMetrics.density * 3).toInt()
                        compact.setViewPadding(R.id.widget_focus_body, inset, 0, inset, 0)
                        val limit = (width - 6) / (maxOf(3, value.length) * context.resources.configuration.fontScale)
                        compact.setTextViewTextSize(R.id.focus_value, TypedValue.COMPLEX_UNIT_SP,
                            minOf(13f * scale, limit.coerceAtLeast(8f)))
                    }
                    manager.updateAppWidget(id, compact)
                    continue
                }
                val count = ((height - 45) / (52 * context.resources.configuration.fontScale * scale)).toInt().coerceIn(1, 6)
                val views = RemoteViews(context.packageName, R.layout.widget_planner).apply {
                    setOnClickPendingIntent(R.id.planner_root, click)
                    card(R.id.planner_root, R.id.planner_body, R.id.planner_photo, colors)
                    show(R.id.planner_cat, !colors.style.textOnly)
                    setTextViewTextSize(R.id.planner_title, TypedValue.COMPLEX_UNIT_SP, 16f * scale)
                    setInt(R.id.planner_bar, "setBackgroundColor", colors.header)
                    setTextColor(R.id.planner_title, colors.ink)
                    setTextViewText(R.id.planner_title, title)
                    removeAllViews(R.id.planner_list)
                    val empty = if (tasks) PlannerRow("暂无待办", "点此添加作业", 0) else PlannerRow("暂无倒计时", "点此查看校历", 0)
                    for (row in items.take(count).ifEmpty { listOf(empty) }) {
                        addView(R.id.planner_list, RemoteViews(context.packageName, R.layout.widget_planner_row).apply {
                            setTextViewTextSize(R.id.planner_name, TypedValue.COMPLEX_UNIT_SP, 15f * scale)
                            setTextViewTextSize(R.id.planner_detail, TypedValue.COMPLEX_UNIT_SP, 12f * scale)
                            setTextViewText(R.id.planner_name, row.title.take(160))
                            setTextColor(R.id.planner_name, colors.ink)
                            setTextViewText(R.id.planner_detail, row.detail)
                            setTextColor(R.id.planner_detail, if (row.late) colors.error else colors.accent)
                        })
                    }
                }
                manager.updateAppWidget(id, views)
            }
        }
        return refresh
    }
}
