package com.cuc.newclass.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.util.TypedValue
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import com.cuc.newclass.MainActivity
import com.cuc.newclass.R
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import java.time.Instant
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

internal enum class WidgetPalette(
    val paper: Int, val header: Int, val ink: Int, val muted: Int, val accent: Int, val error: Int,
) {
    CREAM(0xFFFFFCF3.toInt(), 0xFFFFE6B4.toInt(), 0xFF412C20.toInt(), 0xFF745C47.toInt(), 0xFF994617.toInt(), 0xFFAC3028.toInt()),
    MINT(0xFFF1FBF6.toInt(), 0xFFC8F0DD.toInt(), 0xFF143B32.toInt(), 0xFF44685C.toInt(), 0xFF07694F.toInt(), 0xFFA92E37.toInt()),
    SAKURA(0xFFFFF6F8.toInt(), 0xFFFFD9E3.toInt(), 0xFF492432.toInt(), 0xFF795463.toInt(), 0xFF9C305C.toInt(), 0xFFAA2E27.toInt()),
    DARK(0xFF31291F.toInt(), 0xFF503923.toInt(), 0xFFFFF3DF.toInt(), 0xFFD0BCA6.toInt(), 0xFFFFA958.toInt(), 0xFFFFA59F.toInt()),
    MINT_DARK(0xFF152C25.toInt(), 0xFF20483B.toInt(), 0xFFE1FFF1.toInt(), 0xFFB0D3C4.toInt(), 0xFF7FE0B5.toInt(), 0xFFFFB4AA.toInt()),
    SAKURA_DARK(0xFF321F28.toInt(), 0xFF552D40.toInt(), 0xFFFFEAF1.toInt(), 0xFFE1BACC.toInt(), 0xFFFFA6C6.toInt(), 0xFFFFB4A7.toInt()),
    SKY(0xFFF3F9FF.toInt(), 0xFFD0E8FF.toInt(), 0xFF163451.toInt(), 0xFF425F7B.toInt(), 0xFF185D99.toInt(), 0xFFA73231.toInt()),
    SKY_DARK(0xFF172838.toInt(), 0xFF223F5B.toInt(), 0xFFE1F1FF.toInt(), 0xFFB5CDE3.toInt(), 0xFF91CCFF.toInt(), 0xFFFFB4AB.toInt()),
    LAVENDER(0xFFFAF7FF.toInt(), 0xFFE8DEFF.toInt(), 0xFF35274E.toInt(), 0xFF645578.toInt(), 0xFF66409A.toInt(), 0xFFA82C3B.toInt()),
    LAVENDER_DARK(0xFF272137.toInt(), 0xFF42335E.toInt(), 0xFFF1EAFF.toInt(), 0xFFCEC0E5.toInt(), 0xFFD2AEFF.toInt(), 0xFFFFB3BA.toInt()),
    MONO(0xFFFFFFFF.toInt(), 0xFFE6E6E6.toInt(), 0xFF101010.toInt(), 0xFF565656.toInt(), 0xFF202020.toInt(), 0xFFA52E2A.toInt()),
    MONO_DARK(0xFF191919.toInt(), 0xFF343434.toInt(), 0xFFFFFFFF.toInt(), 0xFFCCCCCC.toInt(), 0xFFF5F5F5.toInt(), 0xFFFFB4AB.toInt());

    companion object {
        private fun named(key: String?, night: Boolean) = when (key) {
            "cream" -> if (night) DARK else CREAM
            "mint" -> if (night) MINT_DARK else MINT
            "sakura" -> if (night) SAKURA_DARK else SAKURA
            "sky" -> if (night) SKY_DARK else SKY
            "lavender" -> if (night) LAVENDER_DARK else LAVENDER
            "mono" -> if (night) MONO_DARK else MONO
            else -> null
        }

        fun resolve(key: String, night: Boolean, app: String? = null): WidgetPalette {
            // Old unprefixed colors stay light, including on a dark system.
            val independent = when {
                key == "dark" -> DARK
                key.startsWith("dark:") -> named(key.substringAfter(':'), true)
                key.startsWith("auto:") -> named(key.substringAfter(':'), night)
                else -> named(key, false)
            }
            return independent ?: named(app, night) ?: if (night) DARK else CREAM
        }
    }
}

internal class WidgetTheme(val style: WidgetStyle, val palette: WidgetPalette) {
    val paper = if (style.textOnly) 0 else palette.paper.withOpacity(style.opacity)
    val header = if (style.textOnly) 0 else palette.header.withOpacity(style.opacity)
    val cacheKey = "$palette/${style.opacity}/${style.font}/${style.mode}"
    val photo: Bitmap? by lazy {
        if (style.mode != "image") return@lazy null
        val source = WidgetImages.decode(style.image) ?: return@lazy null
        // Blend before applying the user's opacity, leaving foreground text fully opaque.
        val result = Bitmap.createBitmap(source.width, source.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(result)
        canvas.drawBitmap(source, 0f, 0f, Paint().also { it.alpha = 255 * style.opacity / 100 })
        canvas.drawColor(palette.paper.withOpacity(56 * style.opacity / 100), android.graphics.PorterDuff.Mode.SRC_ATOP)
        result
    }
    val ink = palette.ink
    val muted = palette.muted
    val accent = palette.accent
    val error = palette.error
    val original = style.mode == "card" && style.radius == 23 && style.palette == "system" && style.opacity == 100 &&
        (palette == WidgetPalette.CREAM || palette == WidgetPalette.DARK)
}

internal fun RemoteViews.show(id: Int, visible: Boolean) =
    setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)

internal fun Int.withOpacity(percent: Int) = (this and 0xFFFFFF) or ((percent * 255 / 100) shl 24)

object WidgetRenderer {
    internal fun scheduleAt(raw: String?, now: ZonedDateTime): ScheduleSnapshot =
        WidgetSnapshot.schedule(raw, now)

    internal fun needsClock(scheduleCount: Int, combinedCount: Int) = scheduleCount > 0 || combinedCount > 0

    internal fun themeFor(context: Context, data: Map<String, *> = HomeWidgetPlugin.getData(context).all, id: Int? = null): WidgetTheme {
        val night = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        return themeFor(data, night, id)
    }

    internal fun themeFor(data: Map<String, *>, night: Boolean, id: Int? = null): WidgetTheme {
        val style = WidgetStyle.from(data, id)
        return WidgetTheme(style, WidgetPalette.resolve(style.palette, night, data["app_palette"] as? String))
    }

    // A frozen process cannot stop the launcher's Chronometer at zero. Allow
    // Android's 10-minute alarm window plus a margin for the launcher to redraw.
    private const val CLOCK_WINDOW = 15 * 60_000L

    internal fun fixedClock(target: Long?, now: ZonedDateTime, exact: Boolean, unsafe: Boolean = false): String? {
        if (target == null) return null
        val remaining = target - now.toInstant().toEpochMilli()
        if (!unsafe && remaining > 0 && (exact || remaining > CLOCK_WINDOW)) return null
        return Instant.ofEpochMilli(target).atZone(now.zone).format(DateTimeFormatter.ofPattern("HH:mm"))
    }

    // A launcher may restore a Chronometer base from a previous boot. Keep the
    // default display in wall-clock time, including the actual class boundary.
    internal fun minuteClock(target: Long?, now: ZonedDateTime): String? {
        val remaining = (target ?: return null) - now.toInstant().toEpochMilli()
        if (remaining <= 0) return null
        val time = Instant.ofEpochMilli(target).atZone(now.zone).format(DateTimeFormatter.ofPattern("HH:mm"))
        val minutes = (remaining + 59_999L) / 60_000L
        val distance = when {
            minutes >= 2880 -> "${minutes / 1440}天${minutes % 1440 / 60}时"
            minutes >= 60 -> "${minutes / 60}时${minutes % 60}分"
            else -> "${minutes}分"
        }
        return "$time · 约$distance"
    }

    private data class MinuteTimer(val layout: Int, val target: Long, val ids: IntArray, var text: String?)
    private var minuteTimers = emptyList<MinuteTimer>()
    private var lastRender: WidgetRefresh? = null

    // Screen/unlock/resume, TIME_TICK and the backup RTC can all arrive together.
    internal fun checkLocal(context: Context, checkAge: Boolean = true) {
        val now = ZonedDateTime.now()
        val wall = now.toInstant().toEpochMilli()
        val elapsed = SystemClock.elapsedRealtime()
        val last = lastRender
        if (last == null || last.due(wall, elapsed, checkAge) ||
            (checkAge && last.changed(HomeWidgetPlugin.getData(context).all))) return updateAll(context)
        if (minuteTimers.isEmpty()) return
        val manager = AppWidgetManager.getInstance(context)
        for (timer in minuteTimers) {
            val text = minuteClock(timer.target, now) ?: return updateAll(context)
            if (timer.text == text) continue
            val views = RemoteViews(context.packageName, timer.layout)
            views.setTextViewText(R.id.widget_schedule_clock, text)
            try {
                manager.partiallyUpdateAppWidget(timer.ids, views)
                timer.text = text
            } catch (_: RuntimeException) {
                // A launcher may have dropped the full view used by partial updates.
                return updateAll(context)
            }
        }
    }

    private fun size(manager: AppWidgetManager, id: Int, landscape: Boolean): Pair<Int, Int> {
        val options = manager.getAppWidgetOptions(id)
        val width = options.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
        val height = options.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
        return width to height
    }

    fun needsWeather(context: Context): Boolean = runCatching {
        val manager = AppWidgetManager.getInstance(context)
        fun ids(type: Class<*>) = manager.getAppWidgetIds(ComponentName(context, type))
        if (ids(CampusWeatherWidgetProvider::class.java).isNotEmpty()) return@runCatching true
        val combined = ids(CombinedWidgetProvider::class.java)
        if (ids(CampusCatWidgetProvider::class.java).isNotEmpty() &&
            CatWidget(HomeWidgetPlugin.getData(context).getString("campus_cat_v1", null)).ready) return@runCatching true
        if (combined.isEmpty()) return@runCatching false
        val data = HomeWidgetPlugin.getData(context).all
        val landscape = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        combined.any {
            val (width, height) = size(manager, it, landscape)
            WidgetSize.fromDp(width, height) == WidgetSize.LARGE && WidgetStyle.from(data, it).weather
        }
    }.getOrDefault(false)

    internal fun providerUpdate(context: Context, ids: IntArray) {
        val last = lastRender
        if (last != null && last.covers(ids, HomeWidgetPlugin.getData(context).all,
                System.currentTimeMillis(), SystemClock.elapsedRealtime())) return
        updateAll(context)
    }

    internal fun updateAll(context: Context) {
        val previous = lastRender
        lastRender = null
        try {
            renderAll(context, previous)
        } catch (error: RuntimeException) {
            // A rejected RemoteViews must not mark this batch fresh. Let the next
            // broadcast rebuild from the cache even if it arrives immediately.
            android.util.Log.w("WidgetRenderer", "Widget refresh failed", error)
        }
    }

    private fun renderAll(context: Context, previous: WidgetRefresh?) {
        val manager = AppWidgetManager.getInstance(context)
        val installed = mutableSetOf<Int>()
        fun ids(provider: Class<*>) = manager.getAppWidgetIds(ComponentName(context, provider))
            .also { it.toCollection(installed) }
        val schedules = ids(TodayScheduleWidgetProvider::class.java)
        val powers = ids(ElectricityWidgetProvider::class.java)
        val combined = ids(CombinedWidgetProvider::class.java)
        val nextIds = ids(NextClassWidgetProvider::class.java)
        val weeks = ids(WeekScheduleWidgetProvider::class.java)
        val skies = ids(CampusWeatherWidgetProvider::class.java)
        val cats = ids(CampusCatWidgetProvider::class.java)
        val prefs = HomeWidgetPlugin.getData(context)
        val data = prefs.all
        val now = ZonedDateTime.now()
        val wall = now.toInstant().toEpochMilli()
        val elapsed = SystemClock.elapsedRealtime()
        minuteTimers = emptyList()
        val plannerRefresh = PlannerWidgets.update(context, manager, data, now,
            ids(TasksWidgetProvider::class.java), ids(CountdownWidgetProvider::class.java))
        val cat = if (cats.isEmpty()) null else CatWidget(data["campus_cat_v1"] as? String)
        val hasScheduleWidget = needsClock(schedules.size, combined.size) || nextIds.isNotEmpty() || weeks.isNotEmpty()
        val hasSchedule = hasScheduleWidget || cat?.ready == true
        if (!hasSchedule && powers.isEmpty() && skies.isEmpty() && cats.isEmpty()) {
            TodayScheduleWidgetProvider.scheduleRefresh(context, plannerRefresh)
            lastRender = WidgetRefresh(wall, elapsed, plannerRefresh, installed, data)
            return
        }
        val landscape = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        val sizes = combined.associateWith { size(manager, it, landscape) }
        val extras = combined.filter { id ->
            val (width, height) = sizes.getValue(id)
            WidgetSize.fromDp(width, height) == WidgetSize.LARGE
        }.map { WidgetStyle.from(data, it) }
        val schedule = WidgetSnapshot.schedule(if (hasSchedule) data["today_schedule_json"] as? String else null,
            now, failed = data["schedule_error"] == true).copy(rendered = WidgetRefresh.stamp(now))
        val power = if (powers.isNotEmpty() || combined.isNotEmpty())
            WidgetSnapshot.electricity(data["electricity_json"] as? String, now, data["electricity_error"] == true)
            else ElectricitySnapshot()
        val weather = if (skies.isNotEmpty() || cat?.ready == true || extras.any { it.weather })
            WidgetWeather.from(data["campus_weather_v1"] as? String, now) else null
        val tasks = if (extras.any { it.tasks })
            PlannerWidgets.rows(data["planner_tasks"] as? String, true, now) else emptyList()
        val seconds = data["widget_countdown_seconds"] == true
        val elapsedOffset = elapsed - wall
        val boundary = listOfNotNull(schedule.nextRefresh.takeIf { hasSchedule || power.updated.isNotEmpty() || weather != null },
            cat?.nextChange(now, schedule), plannerRefresh, weather?.refreshAt, tasks.firstOrNull { !it.late }?.at).minOrNull()
        // After a clock jump or a missed boundary, avoid a stale launcher base
        // for this render. The next healthy refresh restores the chosen mode.
        val unsafe = previous?.unsafeCountdown(wall, elapsed) == true
        val switch = if (seconds && !unsafe) listOfNotNull(
            schedule.countdownUntil?.takeIf { needsClock(schedules.size, combined.size) &&
                (!schedule.showingTomorrow || (schedules + combined).any { WidgetStyle.from(data, it).showTomorrow }) },
            schedule.next?.at?.takeIf { nextIds.isNotEmpty() },
        ).map { it - CLOCK_WINDOW }.filter { it > wall }.minOrNull() else null
        val timers = mutableMapOf<Pair<Int, Long>, MutableList<Int>>()
        fun register(layout: Int, id: Int, target: Long?) {
            if (!seconds && target != null) timers.getOrPut(layout to target) { mutableListOf() }.add(id)
        }
        // Only the seconds display needs to know the alarm precision before rendering.
        val exact = seconds && TodayScheduleWidgetProvider.scheduleRefresh(context, boundary, switch)
        fun clock(target: Long?) = if (seconds) fixedClock(target, now, exact, unsafe) else minuteClock(target, now)
        val themes = mutableMapOf<String?, WidgetTheme>()
        for (id in schedules + powers + combined + weeks + nextIds + skies + cats) {
            val theme = themes.getOrPut(data[WidgetStyle.key(id)] as? String) { themeFor(context, data, id) }
            val (width, height) = sizes[id] ?: size(manager, id, landscape)
            val views = when (id) {
                in weeks -> WidgetCards.week(context, id, schedule, theme, width)
                in cats -> requireNotNull(cat).render(context, theme, height, now, schedule, weather)
                in skies -> WidgetCards.weather(context, weather, theme, height)
                in nextIds -> WidgetCards.next(context, schedule, theme, height).apply {
                    val target = schedule.next?.at
                    register(R.layout.widget_focus, id, target)
                    renderTimer(context, this, target, false, theme, elapsedOffset, clock(target), true)
                }
                else -> {
                    val snapshot = if (!theme.style.showTomorrow && schedule.showingTomorrow)
                        schedule.copy(tomorrow = emptyList(), countdownUntil = null) else schedule
                    if (id in schedules || id in combined) {
                        register(if (id in combined) R.layout.widget_combined else R.layout.widget_today_schedule,
                            id, snapshot.countdownUntil)
                    }
                    renderPanels(context, id, id in schedules || id in combined, id in powers || id in combined,
                        width, height, theme, snapshot, power, weather, tasks, elapsedOffset, clock(snapshot.countdownUntil))
                }
            }
            manager.updateAppWidget(id, views)
        }
        var nextCheck = boundary
        if (!seconds) {
            minuteTimers = timers.map { (key, ids) ->
                MinuteTimer(key.first, key.second, ids.toIntArray(), minuteClock(key.second, now))
            }
            val changes = minuteTimers.map { WidgetRefresh.hourlyChange(it.target, wall) }
            val watchMinutes = changes.any { it == null }
            val hourlyAt = changes.filterNotNull().minOrNull()?.takeIf { !watchMinutes && boundary != null && it < boundary }
            TodayScheduleWidgetProvider.scheduleRefresh(context, boundary, watchMinutes = watchMinutes, hourlyAt = hourlyAt)
            nextCheck = hourlyAt ?: boundary
        } else if (!exact && switch != null && boundary != null && switch < boundary) {
            nextCheck = switch
        }
        if (hasScheduleWidget) prefs.edit().putLong(WidgetRefresh.RENDERED_AT, wall).apply()
        lastRender = WidgetRefresh(wall, elapsed, nextCheck, installed, data)
    }

    private fun renderPanels(
        context: Context, id: Int, withSchedule: Boolean, withPower: Boolean,
        width: Int, height: Int, theme: WidgetTheme, schedule: ScheduleSnapshot,
        power: ElectricitySnapshot, weather: WidgetWeather?, tasks: List<PlannerRow>,
        elapsedOffset: Long, clock: String?,
    ): RemoteViews {
        val combined = withPower && withSchedule
        val layout = when {
            combined -> R.layout.widget_combined
            withSchedule -> R.layout.widget_today_schedule
            else -> R.layout.widget_electricity
        }
        val views = RemoteViews(context.packageName, layout)
        val extras = combined && WidgetSize.fromDp(width, height) == WidgetSize.LARGE &&
            (theme.style.tasks || theme.style.weather)
        if (combined) views.show(R.id.widget_extra_root, extras)
        if (extras) WidgetCards.extras(context, views, weather, tasks, theme)
        val panelHeight = if (extras) height - 75 else height
        if (withSchedule) {
            val size = WidgetSize.fromDp(if (combined) (width - 5) * 11 / 20 else width, panelHeight)
            ScheduleWidgetService.bind(context, views, id, schedule, size, theme)
            renderSchedule(context, views, schedule, theme, elapsedOffset, clock)
        }
        if (withPower) {
            val size = WidgetSize.fromDp(if (combined) (width - 5) * 9 / 20 else width, panelHeight)
            renderElectricity(context, views, power, theme, size, panelHeight)
        }
        return views
    }

    private fun renderTimer(
        context: Context, views: RemoteViews, target: Long?, inClass: Boolean,
        palette: WidgetTheme, elapsedOffset: Long, clock: String?, compact: Boolean = false,
    ) = with(views) {
        val timer = R.id.widget_schedule_countdown
        // Some launchers display a Chronometer format literally. Keep the label out of it.
        val label = R.id.widget_schedule_countdown_label
        show(R.id.widget_schedule_timer_row, target != null)
        setTextViewText(label, context.getString(when {
            clock != null && inClass -> R.string.widget_schedule_end
            clock != null -> R.string.widget_schedule_start
            inClass -> R.string.widget_schedule_until_end
            else -> R.string.widget_schedule_until_start
        }))
        setTextColor(label, palette.accent)
        val fixed = R.id.widget_schedule_clock
        show(fixed, clock != null)
        setTextViewText(fixed, clock.orEmpty())
        setTextColor(fixed, palette.accent)
        val running = target != null && clock == null
        show(timer, running)
        setTextColor(timer, palette.accent)
        if (running) {
            setChronometerCountDown(timer, true)
            // Round remaining fractional seconds up, so zero starts at the boundary.
            setChronometer(timer, requireNotNull(target) + elapsedOffset + 999L, null, true)
        } else {
            setBoolean(timer, "setStarted", false)
        }

        if (compact) for (id in listOf(timer, label, fixed)) {
            setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_SP, 11f * palette.style.scale)
        }
    }

    private fun RemoteViews.styleIcon(id: Int, theme: WidgetTheme) {
        setInt(id, "setColorFilter", theme.accent)
        if (theme.original) {
            setInt(id, "setBackgroundResource", R.drawable.widget_icon_soft)
        } else {
            setInt(id, "setBackgroundColor", theme.header)
        }
    }

    private fun renderSchedule(
        context: Context, views: RemoteViews, snapshot: ScheduleSnapshot, palette: WidgetTheme,
        elapsedOffset: Long, clock: String?,
    ) = with(views) {
        card(R.id.widget_schedule_root, R.id.widget_schedule_content, R.id.widget_schedule_photo, palette)
        show(R.id.widget_schedule_refresh, !palette.style.textOnly)
        show(R.id.widget_schedule_empty_icon, !palette.style.textOnly)
        setTextViewTextSize(R.id.widget_schedule_title, TypedValue.COMPLEX_UNIT_SP, 14f * palette.style.scale)
        setTextViewTextSize(R.id.widget_schedule_empty_text, TypedValue.COMPLEX_UNIT_SP, 11f * palette.style.scale)
        if (palette.original) {
            setInt(R.id.widget_schedule_header, "setBackgroundResource", R.drawable.widget_header_bg)
        } else {
            setInt(R.id.widget_schedule_header, "setBackgroundColor", palette.header)
        }
        show(R.id.widget_schedule_wave, palette.original)
        styleIcon(R.id.widget_schedule_empty_icon, palette)
        val tomorrow = snapshot.showingTomorrow
        val date = snapshot.displayDate.format(DateTimeFormatter.ofPattern(
            context.getString(R.string.widget_schedule_date), context.resources.configuration.locales[0],
        ))
        // Keep TextClock as the delayed-alarm fallback only for today's date.
        show(R.id.widget_schedule_date, !tomorrow)
        show(R.id.widget_schedule_tomorrow_date, tomorrow)
        val dateView = if (tomorrow) R.id.widget_schedule_tomorrow_date else R.id.widget_schedule_date
        setTextViewText(dateView, date)
        setContentDescription(dateView, date)
        setTextColor(dateView, palette.muted)
        setTextViewText(R.id.widget_schedule_title, context.getString(
            if (tomorrow) R.string.widget_schedule_tomorrow else R.string.widget_schedule_title,
        ))
        setTextColor(R.id.widget_schedule_title, palette.ink)
        setTextViewText(R.id.widget_schedule_remaining, context.getString(
            if (tomorrow) R.string.widget_schedule_total else R.string.widget_schedule_remaining, snapshot.rows.size,
        ))
        setTextColor(R.id.widget_schedule_remaining, palette.accent)
        show(R.id.widget_schedule_remaining, snapshot.synced)

        renderTimer(context, views, snapshot.countdownUntil, snapshot.inClass, palette, elapsedOffset, clock)

        val empty = snapshot.rows.isEmpty()
        show(android.R.id.list, !empty)
        show(R.id.widget_schedule_empty, empty)
        setTextColor(R.id.widget_schedule_empty_text, palette.muted)
        setTextViewText(R.id.widget_schedule_empty_text, context.getString(when {
            !snapshot.synced -> R.string.widget_schedule_unsynced
            snapshot.todays.isEmpty() -> R.string.widget_schedule_empty
            else -> R.string.widget_schedule_ended
        }))
        val source = when {
            snapshot.failed && snapshot.updated.isNotEmpty() -> "同步失败 · ${snapshot.updated} 缓存"
            snapshot.failed -> "同步失败"
            snapshot.updated.isNotEmpty() -> context.getString(R.string.widget_schedule_updated, snapshot.updated)
            else -> ""
        }
        val status = listOf(snapshot.rendered, source).filter { it.isNotEmpty() }.joinToString(" · ")
        show(R.id.widget_schedule_updated, status.isNotEmpty())
        setTextViewText(R.id.widget_schedule_updated, status)
        setTextColor(R.id.widget_schedule_updated, if (snapshot.failed) palette.error else palette.muted)

        val open = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("newclass://schedule"))
        setOnClickPendingIntent(R.id.widget_schedule_root, open)
        setPendingIntentTemplate(android.R.id.list, open)
        setOnClickPendingIntent(R.id.widget_schedule_refresh, PendingIntent.getBroadcast(
            context, 0, TodayScheduleWidgetProvider.manualIntent(context), PendingIntent.FLAG_IMMUTABLE,
        ))
    }

    private fun renderElectricity(
        context: Context, views: RemoteViews, power: ElectricitySnapshot, palette: WidgetTheme,
        size: WidgetSize, height: Int,
    ) = with(views) {
        card(R.id.widget_electricity_root, R.id.widget_electricity_content, R.id.widget_electricity_photo, palette)
        if (palette.original) setInt(R.id.widget_electricity_content, "setBackgroundResource", R.drawable.widget_power_bg)
        val decorated = !palette.style.textOnly
        show(R.id.widget_electricity_refresh, decorated)
        show(R.id.widget_electricity_bolt, decorated)
        val change = if (palette.style.trend) power.change else ""
        line(R.id.widget_power_change, change, palette.accent, 10f * palette.style.scale)
        val chart = decorated && change.isNotEmpty() && height >= 175
        show(R.id.widget_power_trend, chart)
        if (chart) {
            setImageViewBitmap(R.id.widget_power_trend, WidgetCards.chart(power.trend, palette.accent))
            setContentDescription(R.id.widget_power_trend, "最近 ${power.trend.size} 次不同读数，$change")
        }
        val title = context.getString(R.string.widget_electricity_balance_title)
        val compact = size == WidgetSize.COMPACT && decorated
        setTextViewText(R.id.widget_electricity_title, if (compact) "电量" else title)
        setContentDescription(R.id.widget_electricity_title, title)
        setTextViewTextSize(R.id.widget_electricity_title, TypedValue.COMPLEX_UNIT_SP, 13f * palette.style.scale)
        styleIcon(R.id.widget_electricity_refresh_icon, palette)
        setInt(R.id.widget_electricity_bolt, "setColorFilter", palette.accent)
        show(R.id.widget_electricity_wave, palette.original && size != WidgetSize.WIDE)
        show(R.id.widget_electricity_side_cat, decorated && size == WidgetSize.WIDE)
        show(R.id.widget_electricity_cat, decorated && size != WidgetSize.WIDE)
        val inset = if (size == WidgetSize.LARGE) (context.resources.displayMetrics.density * 12).toInt() else 0
        setViewPadding(R.id.widget_electricity_content, inset, inset, inset, 0)
        val placeholder = context.getString(R.string.widget_value_placeholder)
        setTextViewText(R.id.widget_electricity_degree, power.degree.ifEmpty { placeholder })
        setTextViewText(R.id.widget_electricity_build, power.build.ifEmpty { placeholder })
        setTextViewText(R.id.widget_electricity_room, power.room.ifEmpty { placeholder })
        setTextColor(R.id.widget_electricity_title, palette.ink)
        setTextColor(R.id.widget_electricity_build, palette.ink)
        setTextColor(R.id.widget_electricity_room, palette.muted)
        setTextColor(R.id.widget_electricity_unit, palette.accent)
        setTextColor(R.id.widget_electricity_degree, palette.ink)
        setTextColor(R.id.widget_electricity_updated, if (power.failed) palette.error else palette.muted)
        setTextViewText(R.id.widget_electricity_updated, status(context, power.updated, power.failed, R.string.widget_electricity_updated)
            .ifEmpty { if (power.degree.isEmpty()) context.getString(R.string.widget_electricity_none) else "" })
        setOnClickPendingIntent(R.id.widget_electricity_root, HomeWidgetLaunchIntent.getActivity(
            context, MainActivity::class.java, Uri.parse("newclass://electricity"),
        ))
        val refresh = Intent(context, ElectricityWidgetProvider::class.java).setAction(ElectricityWidgetProvider.ACTION_REFRESH)
        setOnClickPendingIntent(R.id.widget_electricity_refresh, PendingIntent.getBroadcast(
            context, 2002, refresh, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        ))
    }

    private fun status(context: Context, updated: String, failed: Boolean, label: Int) = when {
        failed && updated.isNotEmpty() -> context.getString(R.string.widget_cached_after_error, updated)
        failed -> context.getString(R.string.widget_refresh_failed)
        updated.isNotEmpty() -> context.getString(label, updated)
        else -> ""
    }
}
