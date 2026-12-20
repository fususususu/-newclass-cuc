package com.cuc.newclass

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LegacyNotificationCleanupTest {
    @Test fun onlyFormerReminderAndApkNotificationsMatch() {
        for (tag in listOf("course.event", "live", "changes", "task.", "briefing.MORNING", "power.room", "pickup.")) {
            assertTrue(LegacyNotificationCleanup.ownsNotification(2301, "newclass.reminders.$tag"))
        }
        assertTrue(LegacyNotificationCleanup.ownsNotification(2301, "newclass.update.apk"))
        assertFalse(LegacyNotificationCleanup.ownsNotification(2301, "newclass.update.apk.other"))
        assertFalse(LegacyNotificationCleanup.ownsNotification(2301, "newclass.widget"))
        assertFalse(LegacyNotificationCleanup.ownsNotification(2301, null))
        assertFalse(LegacyNotificationCleanup.ownsNotification(2302, "newclass.reminders.live"))
    }

    @Test fun onlyLegacyAlarmsChannelAndStoresAreRemovedEvenAfterRetry() {
        val actions = mutableListOf<String>()
        val channels = mutableListOf<String>()
        val stores = mutableSetOf("reminder_options", "reminder_state", "newclass.update.apk", "HomeWidgetPreferences")
        var cancellations = 0
        fun migrate() = LegacyNotificationCleanup.cleanup(
            cancelAlarm = { actions.add(it) },
            cancelNotifications = { cancellations++ },
            deleteChannel = { channels.add(it) },
            deletePreferences = { stores.remove(it); true },
        )
        repeat(2) {
            actions.clear()
            channels.clear()
            assertTrue(migrate())
            assertEquals(listOf(
                "com.cuc.newclass.reminders.COURSE",
                "com.cuc.newclass.reminders.TASKS",
                "com.cuc.newclass.reminders.BRIEFING",
            ), actions)
            assertEquals(listOf("newclass_silent_reminders_v1"), channels)
            assertEquals(setOf("newclass.update.apk", "HomeWidgetPreferences"), stores)
        }
        assertEquals(2, cancellations)
    }

    @Test fun failedOperationsDoNotSkipOtherDomainsOrMarkMigrationComplete() {
        var alarms = 0
        var channelDeleted = false
        val files = mutableListOf<String>()
        assertFalse(LegacyNotificationCleanup.cleanup(
            cancelAlarm = { if (++alarms == 1) throw SecurityException() },
            cancelNotifications = { error("Notification service unavailable") },
            deleteChannel = { channelDeleted = true },
            deletePreferences = { files.add(it) },
        ))
        assertEquals(3, alarms)
        assertTrue(channelDeleted)
        assertEquals(listOf("reminder_options", "reminder_state"), files)
        assertFalse(LegacyNotificationCleanup.cleanup({}, {}, {}, { false }))
    }
}
