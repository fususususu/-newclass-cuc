package com.cuc.newclass.widget

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetV3Test {
    private val monday = ZonedDateTime.of(2026, 12, 14, 0, 0, 0, 0, ZoneId.of("Asia/Shanghai"))
    private fun ZonedDateTime.ms() = toInstant().toEpochMilli()
    private val raw = """{"state":"synced","semesterStart":"2026-12-07","maxWeek":4,"slotStarts":[1,3,5],"courses":[
        {"day":1,"name":"数学","weeks":[2,4],"start":1,"end":2,"startTime":"08:00","endTime":"09:30"},
        {"day":1,"name":"物理","weeks":[2],"start":1,"startTime":"08:30","endTime":"09:00"},
        {"day":2,"name":"旧课","weeks":[1],"start":1,"startTime":"11:00"},
        {"day":7,"name":"体育","weeks":[2],"start":5,"startTime":"14:00","endTime":"16:00"}
    ]}"""

    @Test fun weekRetainsPastLessonsOverlapsAndWeekendWhileNextOnlyUsesFutureStarts() {
        val atStart = WidgetSnapshot.schedule(raw, monday.plusHours(8))
        assertEquals(2, atStart.week)
        assertEquals(listOf(1, 3, 5), atStart.slots)
        assertEquals(7, atStart.days.size)
        assertEquals(listOf(true, false), atStart.days.first().map { it.current })
        assertEquals(2, atStart.days.first().first().end)
        assertEquals("物理", atStart.next?.course?.name)
        assertEquals(monday.plusMinutes(510).ms(), atStart.nextRefresh)
        val after = WidgetSnapshot.schedule(raw, monday.plusDays(2))
        assertEquals(listOf("数学", "物理"), after.days.first().map { it.name })
        assertTrue(after.days[1].isEmpty())
        assertEquals("体育", after.days.last().single().name)
        assertEquals(monday.plusDays(6).plusHours(14).ms(), after.next?.at)
    }

    @Test fun nextSkipsEmptyWeeksAndNeverWrapsPastSemester() {
        val sunday = monday.plusDays(7).minusSeconds(1)
        val snapshot = WidgetSnapshot.schedule(raw, sunday, showTomorrow = false)
        assertEquals(monday.plusWeeks(2).plusHours(8).ms(), snapshot.next?.at)
        assertEquals(monday.plusWeeks(1).ms(), snapshot.nextRefresh)
        assertTrue(WidgetSnapshot.schedule(raw, monday.plusWeeks(1)).days.all { it.isEmpty() })
        val before = WidgetSnapshot.schedule(raw, monday.plusWeeks(2).plusMinutes(465))
        assertEquals("08:00", WidgetRenderer.fixedClock(before.next?.at, monday.plusWeeks(2).plusMinutes(465), false))
        assertNull(WidgetSnapshot.schedule(raw, monday.plusWeeks(2).plusHours(8)).next)
        assertNull(WidgetSnapshot.schedule(raw, monday.plusWeeks(3)).week)
        assertNull(WidgetSnapshot.schedule("{", monday).next)
    }

    @Test fun instanceOverridesAndBrokenRecordsKeepLegacyDefaults() {
        val data = mapOf("widget_palette" to "dark", "widget_opacity" to 30, "widget_show_tomorrow" to false,
            WidgetStyle.KEY to """{"font":130,"radius":12,"weather":false,"mode":"text"}""",
            WidgetStyle.key(2) to """{"palette":"mint","font":60,"opacity":120,"radius":-1,"mode":"image","tomorrow":true,"tasks":false}""",
            WidgetStyle.key(3) to "{")
        val global = WidgetStyle.from(data)
        assertEquals(global, WidgetStyle.from(data, 1))
        assertEquals(global, WidgetStyle.from(data, 3))
        assertEquals(0, WidgetRenderer.themeFor(data, false, 3).paper)
        assertEquals(WidgetPalette.DARK, WidgetRenderer.themeFor(data, false, 1).palette)
        assertFalse(global.weather)
        assertFalse(global.showTomorrow)
        val local = WidgetStyle.from(data, 2)
        assertEquals("mint", local.palette)
        assertTrue(local.weather && local.showTomorrow && !local.tasks)
        assertEquals(80, local.font)
        assertEquals(100, local.opacity)
        assertEquals(23, local.radius)
        assertEquals("card", local.mode)
    }

    private val weather = """{"fetchedAt":"2026-12-13T23:50:00.000","data":{"utc_offset_seconds":28800,
        "current":{"time":"2026-12-13T23:45","weather_code":2,"temperature_2m":8.2,"relative_humidity_2m":62},
        "daily":{"time":["2026-12-13","2026-12-14"],"temperature_2m_min":[3,4],"temperature_2m_max":[10,11],
        "precipitation_probability_max":[5,75]}}}"""

    @Test fun weatherSwitchesDailyRangeAtMidnightAndExpiresExactlyAfterOneDay() {
        val first = requireNotNull(WidgetWeather.from(weather, monday.minusMinutes(1)))
        assertFalse(first.stale)
        assertEquals("8°C · 多云", first.summary)
        assertEquals(monday.ms(), first.refreshAt)
        val after = requireNotNull(WidgetWeather.from(weather, monday))
        assertEquals("今日 4~11°C · 降水 75%", after.forecast)
        assertTrue(after.stale && after.updated.contains("缓存"))
        assertEquals(monday.plusHours(23).plusMinutes(45).ms(), after.refreshAt)
        assertNull(WidgetWeather.from(weather, monday.plusHours(23).plusMinutes(45)))
        assertNull(WidgetWeather.from(weather, monday.minusMinutes(12)))
        assertNull(WidgetWeather.from(weather.replace("28800", "0"), monday))
        assertNull(WidgetWeather.from(weather.replace("8.2", "999"), monday))
        assertNull(WidgetWeather.from("{}", monday))
    }

    @Test fun powerTrendRejectsMismatchedDataAndIncludesRecharges() {
        fun reading(values: String) = WidgetSnapshot.electricity(
            """{"state":"ok","degree":"12.00","trend":$values}""", monday, false)
        assertTrue(reading("[12]").trend.isEmpty())
        assertTrue(reading("[10,11]").trend.isEmpty())
        assertEquals("较上次 +2.00 度", reading("[10,12]").change)
        assertEquals("较上次 -1.25 度", reading("[13.25,12]").change)
    }
}
