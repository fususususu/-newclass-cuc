package com.cuc.newclass.widget

import java.time.ZonedDateTime
import org.junit.Assert.*
import org.junit.Test

class PlannerWidgetsTest {
    private val now = ZonedDateTime.parse("2026-12-14T00:00:00+08:00")

    @Test fun countdownUsesOneLocalDayAndDropsExpiredEvents() {
        val data = """[{"title":"暑假","date":"2027-06-26","tentative":true},
            {"title":"寒假","date":"2027-01-16"},{"title":"报到","date":"2026-12-13"},
            {"title":"周末","date":"bad"},{"title":"活动","date":"2026-12-13","end":"2026-12-14"}]"""
        val rows = PlannerWidgets.rows(data, false, now)
        assertEquals(listOf("活动", "寒假", "暑假（暂定）"), rows.map { it.title })
        assertTrue(rows[1].detail.contains("33 天"))
        assertEquals("就是今天", PlannerWidgets.rows(data, false, now.plusDays(33)).first().detail)
        assertTrue(PlannerWidgets.rows("bad", false, now).isEmpty())
    }

    @Test fun taskMovesFromTomorrowToTodayAndThenOverdue() {
        val due = now.plusHours(8).toInstant().toEpochMilli()
        val data = """[{"title":"报告","due":$due},{"title":"旧作业","due":${due - 86400000}}]"""
        fun last(at: ZonedDateTime) = PlannerWidgets.rows(data, true, at).last()
        assertEquals("明天 08:00 截止", last(now.minusSeconds(1)).detail)
        assertEquals("今天 08:00 截止", last(now).detail)
        assertTrue(last(now.plusHours(8)).late)
    }
}
