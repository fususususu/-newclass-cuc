package com.cuc.newclass

import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import kotlin.concurrent.thread

/** Upgrade cleanup only. The old receiver is no longer installed, even on a cold background start. */
internal object LegacyNotificationCleanup {
    private const val DONE = "removed_notifications_v1"
    private const val PACKAGE = "com.cuc.newclass.reminders"
    private const val RECEIVER = "$PACKAGE.ReminderReceiver"
    private const val REQUEST_CODE = 2302

    fun start(context: Context) {
        thread(name = "newclass-migration") {
            runCatching {
                val migrations = context.getSharedPreferences("native_migrations", Context.MODE_PRIVATE)
                if (migrations.getBoolean(DONE, false)) return@thread
                val notifications by lazy { checkNotNull(context.getSystemService(NotificationManager::class.java)) }
                val complete = cleanup(
                    cancelAlarm = { action -> cancelAlarm(context, action) },
                    cancelNotifications = {
                        for (item in notifications.activeNotifications) {
                            if (ownsNotification(item.id, item.tag)) notifications.cancel(item.tag, item.id)
                        }
                    },
                    deleteChannel = { notifications.deleteNotificationChannel(it) },
                    deletePreferences = context::deleteSharedPreferences,
                )
                if (!complete) return@thread
                migrations.edit().putBoolean(DONE, true).apply()
            }
        }
    }

    private fun cancelAlarm(context: Context, action: String) {
        // Recreate only the identity of the old explicit broadcast. Never create a replacement.
        val intent = Intent(action).setClassName(context, RECEIVER)
        val operation = PendingIntent.getBroadcast(context, REQUEST_CODE, intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE) ?: return
        try {
            checkNotNull(context.getSystemService(AlarmManager::class.java)).cancel(operation)
        } finally {
            operation.cancel()
        }
    }

    internal fun ownsNotification(id: Int, tag: String?): Boolean = id == 2301 &&
        (tag?.startsWith("newclass.reminders.") == true || tag == "newclass.update.apk")

    // Each operation is idempotent. Try every domain now, retry incomplete cleanup next process start.
    internal fun cleanup(
        cancelAlarm: (String) -> Unit,
        cancelNotifications: () -> Unit,
        deleteChannel: (String) -> Unit,
        deletePreferences: (String) -> Boolean,
    ): Boolean {
        var complete = true
        fun attempt(action: () -> Unit) {
            if (runCatching(action).isFailure) complete = false
        }
        for (action in listOf("COURSE", "TASKS", "BRIEFING")) {
            attempt { cancelAlarm("$PACKAGE.$action") }
        }
        attempt(cancelNotifications)
        attempt { deleteChannel("newclass_silent_reminders_v1") }
        for (file in listOf("reminder_options", "reminder_state")) {
            attempt { if (!deletePreferences(file)) complete = false }
        }
        return complete
    }
}
