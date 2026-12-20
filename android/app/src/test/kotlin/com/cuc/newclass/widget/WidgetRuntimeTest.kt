package com.cuc.newclass.widget

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetRuntimeTest {
    private val monday = ZonedDateTime.of(2026, 12, 14, 0, 0, 0, 0, ZoneId.of("Asia/Shanghai"))
    private fun ZonedDateTime.ms() = toInstant().toEpochMilli()
    private val raw = """
        {"state":"synced","semesterStart":"2026-12-09","week":1,"maxWeek":2,
         "fetchedAt":${monday.minusMinutes(1).ms()},"courses":[
           {"day":1,"name":"数学","teacher":"李老师","room":"101","start":1,"color":4294967295,
            "weeks":[2],"startTime":"8:00","endTime":"09:30"},
           {"day":1,"name":"英语","start":3,"weeks":[2],"startTime":"10:00","endTime":"11:00"},
           {"day":2,"name":"物理","start":2,"weeks":[],"startTime":"09:00","endTime":"10:00"}
         ]}
    """.trimIndent()

    @Test
    fun resizeRulesCoverSmallWideTallAndMissingHostOptions() {
        assertEquals(WidgetSize.COMPACT, WidgetSize.fromDp(0, 0))
        assertEquals(WidgetSize.COMPACT, WidgetSize.fromDp(130, 130))
        assertEquals(WidgetSize.COMPACT, WidgetSize.fromDp(219, 260))
        assertEquals(WidgetSize.WIDE, WidgetSize.fromDp(220, 219))
        assertEquals(WidgetSize.WIDE, WidgetSize.fromDp(280, 130))
        assertEquals(WidgetSize.LARGE, WidgetSize.fromDp(260, 260))
    }

    @Test
    fun removingLastScheduleKeepsAlarmForCombinedOnly() {
        assertTrue(WidgetRenderer.needsClock(1, 0))
        assertTrue(WidgetRenderer.needsClock(0, 1))
        assertTrue(WidgetRenderer.needsClock(2, 2))
        assertFalse(WidgetRenderer.needsClock(0, 0))
    }

    @Test
    fun providerBurstOnlyReusesSuccessfulInputsAndCoveredInstances() {
        val data = mapOf("today_schedule_json" to raw, "schedule_error" to false)
        val at = monday.ms()
        val last = WidgetRefresh(at, 1000L, at + 900L, setOf(42), data)
        // The diagnostic write must not invalidate the batch, including an empty
        // HomeWidget ID array for a combined-only installation.
        val marked = data + (WidgetRefresh.RENDERED_AT to at)
        assertTrue(last.covers(intArrayOf(), marked, at + 100, 1100))
        assertTrue(last.covers(intArrayOf(42), marked, at + 200, 1200))
        assertFalse(last.covers(intArrayOf(43), marked, at + 200, 1200))
        assertFalse(last.covers(intArrayOf(), marked + ("schedule_error" to true), at + 200, 1200))
        assertFalse(last.covers(intArrayOf(), marked + ("electricity_json" to "new"), at + 200, 1200))
        assertFalse(last.covers(intArrayOf(), marked, at + 900, 1900))
        assertFalse(last.covers(intArrayOf(), marked, at + 10, 1))
        val later = WidgetRefresh(at, 0L, null, setOf(42), marked)
        assertFalse(later.covers(intArrayOf(42), marked, at + 1501, 1501))
        val beforeMidnight = WidgetRefresh(at - 1, 0L, null, setOf(42), marked)
        assertFalse(beforeMidnight.covers(intArrayOf(42), marked, at, 1))
    }

    @Test
    fun localChecksUseRenderAgeAndBoundariesInsteadOfDataAge() {
        val at = monday.ms()
        val snapshot = WidgetSnapshot.schedule(raw, monday, failed = true).copy(rendered = WidgetRefresh.stamp(monday))
        assertEquals("12/13 23:59", snapshot.updated)
        assertEquals("00:00 刷新", snapshot.rendered)
        val last = WidgetRefresh(at, 0, snapshot.nextRefresh, setOf(1), mapOf("today_schedule_json" to raw))
        fun due(minutes: Long, checkAge: Boolean) = last.due(at + minutes * 60_000, minutes * 60_000, checkAge)
        assertFalse(due(29, true))
        assertTrue(due(30, true))
        assertFalse(due(30, false))
        assertTrue(due(8L * 60, false))
        assertFalse(last.unsafeCountdown(snapshot.nextRefresh, 8 * 3600_000L))
        assertTrue(last.unsafeCountdown(snapshot.nextRefresh + 60_000, 8 * 3600_000L + 60_000))
        assertTrue(last.due(at - 60_000, 1, false))
        assertTrue(last.unsafeCountdown(at - 60_000, 1))
        assertEquals("08:00", WidgetRenderer.fixedClock(snapshot.countdownUntil, monday, exact = true, unsafe = true))
        assertEquals("00:00", WidgetRenderer.fixedClock(at, monday, exact = true))
    }

    @Test
    fun distantClockOnlyNeedsAnAlarmWhenItsDisplayedHourOrFormatChanges() {
        val target = monday.plusHours(50).plusMinutes(12).ms()
        val change = monday.plusMinutes(13)
        assertEquals(change.ms(), WidgetRefresh.hourlyChange(target, monday.ms()))
        assertEquals(WidgetRenderer.minuteClock(target, monday), WidgetRenderer.minuteClock(target, change.minusSeconds(1)))
        assertEquals("02:12 · 约2天1时", WidgetRenderer.minuteClock(target, change))
        val at48 = monday.plusHours(2).plusMinutes(12)
        assertEquals(at48.plusMinutes(1).ms(), WidgetRefresh.hourlyChange(target, at48.ms()))
        assertNull(WidgetRefresh.hourlyChange(target, at48.plusMinutes(1).ms()))
        assertEquals("02:12 · 约47时59分", WidgetRenderer.minuteClock(target, at48.plusMinutes(1)))
    }

    @Test
    fun preferencesDefaultToSystemAndConstrainAlphaWithoutTintingText() {
        val defaults = WidgetStyle.from(emptyMap<String, Any>())
        assertEquals(WidgetStyle("system", 100, true), defaults)
        assertEquals(WidgetPalette.CREAM, WidgetPalette.resolve(defaults.palette, false))
        assertEquals(WidgetPalette.DARK, WidgetPalette.resolve(defaults.palette, true))
        assertEquals(WidgetPalette.MINT, WidgetPalette.resolve("mint", true))
        assertEquals(WidgetPalette.SAKURA, WidgetPalette.resolve("sakura", false))
        assertEquals(WidgetPalette.CREAM, WidgetPalette.resolve("cream", true))
        assertEquals(WidgetPalette.DARK, WidgetPalette.resolve("dark", false))
        val settings = WidgetStyle.from(mapOf("widget_palette" to "mint", "widget_opacity" to -5, "widget_show_tomorrow" to false))
        assertEquals(WidgetStyle("mint", 0, false), settings)
        assertEquals(100, WidgetStyle.from(mapOf("widget_opacity" to 105)).opacity)
        assertEquals(0x00123456, 0xFF123456.toInt().withOpacity(settings.opacity))
        assertEquals(0xFF123456.toInt(), 0xFF123456.toInt().withOpacity(100))
    }

    @Test
    fun widgetThemesFollowAppAndPreserveExplicitChoicesAcrossBrightnessChanges() {
        val palettes = mapOf(
            "cream" to (WidgetPalette.CREAM to WidgetPalette.DARK),
            "mint" to (WidgetPalette.MINT to WidgetPalette.MINT_DARK),
            "sakura" to (WidgetPalette.SAKURA to WidgetPalette.SAKURA_DARK),
            "sky" to (WidgetPalette.SKY to WidgetPalette.SKY_DARK),
            "lavender" to (WidgetPalette.LAVENDER to WidgetPalette.LAVENDER_DARK),
            "mono" to (WidgetPalette.MONO to WidgetPalette.MONO_DARK),
        )
        for ((name, pair) in palettes) {
            for (night in listOf(false, true)) {
                val expected = if (night) pair.second else pair.first
                val data = mapOf("app_palette" to name, "widget_opacity" to 50)
                val theme = WidgetRenderer.themeFor(data, night)
                assertEquals(expected, theme.palette)
                assertEquals(expected.paper.withOpacity(50), theme.paper)
                assertEquals(expected.header.withOpacity(50), theme.header)
                assertEquals(expected.ink, theme.ink)
                assertEquals(expected.accent, theme.accent)
                assertFalse(theme.original)
                assertEquals(expected, WidgetPalette.resolve("auto:$name", night, "sky"))
                assertEquals(pair.first, WidgetPalette.resolve(name, night, "mint"))
                assertEquals(pair.second, WidgetPalette.resolve("dark:$name", night, "cream"))
            }
        }
        assertEquals(WidgetPalette.MONO_DARK, WidgetPalette.resolve("system", true, "mono"))
        assertEquals(WidgetPalette.MINT, WidgetPalette.resolve("unknown", false, "mint"))
        assertEquals(WidgetPalette.DARK, WidgetPalette.resolve("system", true, "unknown"))
    }

    @Test
    fun tuesdayJustAfterMidnightCanCountDownOver24HoursFromCache() {
        val tuesday = monday.plusDays(1).plusMinutes(4)
        val input = raw.replace("\"day\":2", "\"day\":3")
        val snapshot = WidgetRenderer.scheduleAt(input, tuesday)
        assertTrue(snapshot.showingTomorrow)
        assertFalse(snapshot.inClass)
        assertEquals(monday.plusDays(2).toLocalDate(), snapshot.displayDate)
        assertEquals(monday.plusDays(2).plusHours(9).ms(), snapshot.countdownUntil)
        assertEquals(32 * 60 + 56L, (snapshot.countdownUntil!! - tuesday.ms()) / 60000)
        assertEquals("09:00 · 约32时56分", WidgetRenderer.minuteClock(snapshot.countdownUntil, tuesday))
        assertEquals(monday.plusDays(2).ms(), snapshot.nextRefresh)
    }

    @Test
    fun countdownAndHighlightChangeAtExactStartsAndEnds() {
        val start = monday.plusHours(8)
        val end = monday.plusMinutes(570)
        val before = WidgetRenderer.scheduleAt(raw, start.minusNanos(1_000_000))
        assertFalse(before.inClass)
        assertEquals(start.ms(), before.nextRefresh)
        assertEquals(start.ms(), before.countdownUntil)
        val active = WidgetRenderer.scheduleAt(raw, start)
        assertTrue(active.inClass)
        assertEquals(listOf(true, false), active.rows.map { it.current })
        assertEquals("李老师", active.rows.first().teacher)
        assertEquals(-1, active.rows.first().color)
        assertEquals(end.ms(), active.countdownUntil)
        assertEquals(end.ms(), active.nextRefresh)
        val between = WidgetRenderer.scheduleAt(raw, end)
        assertFalse(between.inClass)
        assertEquals("英语", between.rows.single().name)
        assertEquals(monday.plusHours(10).ms(), between.countdownUntil)
        assertEquals(monday.plusHours(10).ms(), between.nextRefresh)
    }

    @Test
    fun wednesdayTimerUsesDisplayedCourseInsteadOfLauncherUptime() {
        val wed = monday.plusDays(2)
        val input = """{"state":"synced","courses":[
            {"day":3,"start":1,"startTime":"08:00","endTime":"09:40"},
            {"day":3,"start":3,"startTime":"09:55","endTime":"11:35"},
            {"day":3,"start":5,"startTime":"14:00","endTime":"15:40"}
        ]}"""
        fun timer(at: ZonedDateTime): String? {
            val snapshot = WidgetRenderer.scheduleAt(input, at)
            return WidgetRenderer.minuteClock(snapshot.countdownUntil, at)
        }
        assertEquals("08:00 · 约1时49分", timer(wed.plusHours(6).plusMinutes(11).plusSeconds(44)))
        assertEquals("08:00 · 约12分", timer(wed.plusHours(7).plusMinutes(48)))
        assertEquals("08:00 · 约1分", timer(wed.plusHours(8).minusNanos(1_000_000)))
        assertEquals("09:40 · 约1时40分", timer(wed.plusHours(8)))
        assertEquals("09:55 · 约15分", timer(wed.plusHours(9).plusMinutes(40)))
        assertEquals("14:00 · 约2时25分", timer(wed.plusHours(11).plusMinutes(35)))
        assertNull(timer(wed.plusHours(16)))
        assertNull(WidgetRenderer.minuteClock(wed.ms(), wed))
        assertNull(WidgetRenderer.minuteClock(wed.minusDays(1).ms(), wed))
    }

    @Test
    fun inexactAlarmsUseLocalClockOnlyNearStartOrEnd() {
        val start = monday.plusHours(8)
        val switch = start.minusMinutes(15)
        assertNull(WidgetRenderer.fixedClock(null, switch, false))
        assertNull(WidgetRenderer.fixedClock(start.ms(), switch.minusNanos(1_000_000), false))
        assertEquals("08:00", WidgetRenderer.fixedClock(start.ms(), switch, false))
        assertNull(WidgetRenderer.fixedClock(start.ms(), start.minusSeconds(1), true))
        val inClass = WidgetRenderer.scheduleAt(raw, monday.plusMinutes(569))
        assertEquals("09:30", WidgetRenderer.fixedClock(inClass.countdownUntil, monday.plusMinutes(569), false))
        assertNull(WidgetRenderer.fixedClock(start.plusDays(1).ms(), switch, false))
    }

    @Test
    fun delayedBoundaryCallbackAdvancesFromShortClassToTomorrow() {
        val input = """{"state":"synced","courses":[
            {"day":2,"name":"今日","startTime":"00:38","endTime":"00:39"},
            {"day":3,"name":"明日","startTime":"18:00","endTime":"19:00"}
        ]}"""
        val tuesday = monday.plusDays(1)
        val start = tuesday.plusMinutes(38)
        val end = start.plusMinutes(1)
        val before = WidgetRenderer.scheduleAt(input, start.minusSeconds(1))
        assertEquals(start.ms(), before.nextRefresh)
        val active = WidgetRenderer.scheduleAt(input, start.plusSeconds(1))
        assertTrue(active.inClass)
        assertEquals(end.ms(), active.countdownUntil)
        assertEquals(end.ms(), active.nextRefresh)
        val after = WidgetRenderer.scheduleAt(input, end.plusSeconds(1))
        assertTrue(after.showingTomorrow)
        assertFalse(after.inClass)
        assertEquals("明日", after.rows.single().name)
        assertEquals(tuesday.plusDays(1).plusHours(18).ms(), after.countdownUntil)
        assertEquals(tuesday.plusDays(1).ms(), after.nextRefresh)
    }

    @Test
    fun overlappingCourseStartRepaintsBeforeFirstEnd() {
        val overlap = raw.replace("10:00", "08:30").replace("11:00", "09:00")
        val first = WidgetRenderer.scheduleAt(overlap, monday.plusHours(8))
        assertEquals(monday.plusMinutes(510).ms(), first.nextRefresh)
        assertEquals(monday.plusMinutes(570).ms(), first.countdownUntil)
        val both = WidgetRenderer.scheduleAt(overlap, monday.plusMinutes(510))
        assertTrue(both.rows.all { it.current })
        assertEquals(monday.plusHours(9).ms(), both.countdownUntil)
        val one = WidgetRenderer.scheduleAt(overlap, monday.plusHours(9))
        assertTrue(one.rows.single().current)
        assertEquals("数学", one.rows.single().name)
    }

    @Test
    fun tomorrowUsesNextWeekRowsAndStillRefreshesAtLocalMidnight() {
        val sunday = monday.minusSeconds(1)
        val preview = WidgetRenderer.scheduleAt(raw, sunday)
        assertTrue(preview.todays.isEmpty())
        assertTrue(preview.upcoming.isEmpty())
        assertTrue(preview.showingTomorrow)
        assertEquals(monday.toLocalDate(), preview.displayDate)
        assertEquals(listOf("数学", "英语"), preview.rows.map { it.name })
        assertEquals(monday.ms(), preview.nextRefresh)
        assertEquals(monday.plusHours(8).ms(), preview.countdownUntil)
        val today = WidgetRenderer.scheduleAt(raw, monday)
        assertFalse(today.showingTomorrow)
        assertEquals(preview.rows, today.rows)
        assertEquals(monday.plusHours(8).ms(), today.nextRefresh)
        assertTrue(WidgetSnapshot.schedule(raw, sunday, showTomorrow = false).rows.isEmpty())
    }

    @Test
    fun lastEndRespectsTomorrowOptOutAndNeverBorrowsTodaysHighlight() {
        val end = monday.plusHours(11)
        val preview = WidgetRenderer.scheduleAt(raw, end)
        assertEquals("物理", preview.rows.single().name)
        assertFalse(preview.inClass)
        assertEquals(monday.plusDays(1).ms(), preview.nextRefresh)
        val off = WidgetSnapshot.schedule(raw, end, showTomorrow = false)
        assertTrue(off.rows.isEmpty())
        assertFalse(off.showingTomorrow)
        assertNull(off.countdownUntil)
        assertEquals(monday.plusDays(1).ms(), off.nextRefresh)
    }

    @Test
    fun coursesWithUnspecifiedWeeksStayInsideSemester() {
        for (day in listOf(monday.minusWeeks(2), monday.plusWeeks(1))) {
            val snapshot = WidgetRenderer.scheduleAt(raw, day)
            assertTrue(snapshot.rows.isEmpty())
            assertTrue(WidgetRenderer.scheduleAt(raw, day.plusDays(1)).todays.isEmpty())
            assertEquals(day.plusDays(1).ms(), snapshot.nextRefresh)
        }
    }

    @Test
    fun badTimesRemainVisibleWithoutPhantomCountdownOrImmediateAlarm() {
        val bad = raw.replace("8:00", "24:00").replace("09:30", "09:61").replace("11:00", "09:59")
        val snapshot = WidgetRenderer.scheduleAt(bad, monday.plusHours(8))
        assertFalse(snapshot.inClass)
        assertNull(snapshot.countdownUntil)
        assertEquals(2, snapshot.rows.size)
        assertEquals(monday.plusDays(1).ms(), snapshot.nextRefresh)
    }

    @Test
    fun errorKeepsCachedValuesAndUsesLocalTimestampAcrossMidnight() {
        val schedule = WidgetSnapshot.schedule(raw, monday, failed = true)
        assertTrue(schedule.failed)
        assertEquals(2, schedule.rows.size)
        assertEquals("12/13 23:59", schedule.updated)
        val power = WidgetSnapshot.electricity(
            """{"state":"ok","degree":"0.00","room":"一栋 · 2楼 · 201","fetchedAt":${monday.ms()}}""",
            monday.plusMinutes(1), true,
        )
        assertTrue(power.failed)
        assertEquals("0.00", power.degree)
        assertEquals("一栋", power.build)
        assertEquals("2楼 · 201", power.room)
        assertEquals("00:00", power.updated)
        val legacy = WidgetSnapshot.electricity("""{"state":"ok","degree":"10","updated":"08:12"}""", monday, false)
        assertFalse(legacy.failed)
        assertEquals("08:12", legacy.updated)
    }

    @Test
    fun malformedAndExplicitlyEmptyCachesRemainDistinct() {
        val schedule = WidgetRenderer.scheduleAt("{", monday)
        assertTrue(schedule.failed)
        assertTrue(schedule.rows.isEmpty())
        assertEquals(monday.plusDays(1).ms(), schedule.nextRefresh)
        assertFalse(WidgetRenderer.scheduleAt("""{"state":"unsynced"}""", monday).failed)
        assertTrue(WidgetSnapshot.electricity("{", monday, false).failed)
        assertFalse(WidgetSnapshot.electricity("""{"state":"none"}""", monday, false).failed)
    }

    @Test
    fun localMidnightIsNotAlwaysTwentyFourHoursAway() {
        val spring = ZonedDateTime.of(2026, 3, 8, 0, 0, 0, 0, ZoneId.of("America/New_York"))
        assertEquals(spring.plusHours(23).ms(), WidgetRenderer.scheduleAt(null, spring).nextRefresh)
    }
}
