package com.cuc.newclass.widget

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScheduleSnapshotTest {
    private val monday = ZonedDateTime.of(2026, 12, 14, 0, 0, 0, 0, ZoneId.of("Asia/Shanghai"))
    private val schedule = """
        {"state":"synced","semesterStart":"2026-12-07","week":1,"courses":[
          {"name":"上周课程","weeks":[1],"day":1,"start":1,"endTime":"09:00"},
          {"name":"英语","weeks":[2],"day":1,"start":3,"endTime":"10:00"},
          {"name":"数学","weeks":[2],"day":1,"start":1,"endTime":"09:00"}
        ]}
    """.trimIndent()

    @Test
    fun emptySundayRefreshesAtLocalMidnightEvenWhenUtcIsStillSunday() {
        val sunday = WidgetRenderer.scheduleAt(schedule, monday.minusSeconds(1))
        assertTrue(sunday.synced)
        assertTrue(sunday.todays.isEmpty())
        assertEquals(monday.toInstant().toEpochMilli(), sunday.nextRefresh)
        for (time in listOf(monday, monday.plusMinutes(30))) {
            val snapshot = WidgetRenderer.scheduleAt(schedule, time)
            assertEquals(monday.toLocalDate(), snapshot.date)
            assertEquals(listOf("数学", "英语"), snapshot.upcoming.map { it.name })
            assertEquals(monday.plusHours(9).toInstant().toEpochMilli(), snapshot.nextRefresh)
        }
    }

    @Test
    fun endOfLessonRemovesOnlyFinishedCoursesAndSchedulesNextBoundary() {
        val firstEnd = WidgetRenderer.scheduleAt(schedule, monday.plusHours(9))
        assertEquals(listOf("英语"), firstEnd.upcoming.map { it.name })
        assertEquals(monday.plusHours(10).toInstant().toEpochMilli(), firstEnd.nextRefresh)
        val lastEnd = WidgetRenderer.scheduleAt(schedule, monday.plusHours(10))
        assertEquals(2, lastEnd.todays.size)
        assertTrue(lastEnd.upcoming.isEmpty())
        assertEquals(monday.plusDays(1).toInstant().toEpochMilli(), lastEnd.nextRefresh)
    }

    @Test
    fun unsyncedScheduleStillSchedulesMidnight() {
        val snapshot = WidgetRenderer.scheduleAt(null, monday.minusMinutes(1))
        assertFalse(snapshot.synced)
        assertTrue(snapshot.upcoming.isEmpty())
        assertEquals(monday.toInstant().toEpochMilli(), snapshot.nextRefresh)
    }
}
