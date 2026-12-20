package com.cuc.newclass.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat

class TodayScheduleWidgetProvider : CampusWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_MINUTE -> {
                if (context.getSystemService(android.os.PowerManager::class.java).isInteractive) {
                    WidgetRenderer.checkLocal(context, checkAge = false)
                }
            }
            ACTION_REFRESH,
            Intent.ACTION_USER_PRESENT,
            Intent.ACTION_SCREEN_ON,
            -> WidgetRenderer.checkLocal(context)
            ACTION_MANUAL,
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_BOOT_COMPLETED,
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            -> WidgetRenderer.updateAll(context)
        }
    }

    companion object {
        private const val ACTION_REFRESH = "com.cuc.newclass.widget.REFRESH_SCHEDULE"
        private const val ACTION_MINUTE = "com.cuc.newclass.widget.REFRESH_MINUTE"
        private const val ACTION_MANUAL = "com.cuc.newclass.widget.MANUAL_SCHEDULE"

        internal fun manualIntent(context: Context): Intent = refreshIntent(context).setAction(ACTION_MANUAL)
        private const val ALARM_REQUEST_CODE = 1001

        // TIME_TICK can be deferred while the app is cached. Use one shared,
        // non-waking alarm only while a visible widget has a minute timer.
        private fun minuteAlarm(context: Context, manager: AlarmManager, enabled: Boolean) {
            val intent = Intent(context, TodayScheduleWidgetProvider::class.java).setAction(ACTION_MINUTE)
            val timer = PendingIntent.getBroadcast(context, ALARM_REQUEST_CODE + 2, intent,
                PendingIntent.FLAG_IMMUTABLE or (if (enabled) 0 else PendingIntent.FLAG_NO_CREATE)) ?: return
            if (!enabled) {
                manager.cancel(timer)
                return
            }
            val nextMinute = (System.currentTimeMillis() / 60_000L + 1) * 60_000L
            runCatching { manager.setRepeating(AlarmManager.RTC, nextMinute, 60_000L, timer) }
        }

        fun refreshIntent(context: Context): Intent =
            Intent(context, TodayScheduleWidgetProvider::class.java).setAction(ACTION_REFRESH)

        // Both inexact alarms and TIME_TICK may arrive late. Schedule one local
        // callback while awake, keeping the RTC alarm for idle and process death.
        private val handler by lazy { Handler(Looper.getMainLooper()) }
        private var fallbackAt: Long? = null
        private var callback: Runnable? = null

        private fun armCallback(app: Context) {
            callback?.let { handler.removeCallbacks(it) }
            callback = null
            val target = fallbackAt ?: return
            val task = Runnable {
                if (fallbackAt == target) checkBoundary(app)
            }
            callback = task
            handler.postDelayed(task, (target - System.currentTimeMillis()).coerceAtLeast(0L))
        }

        private fun checkBoundary(app: Context) {
            val target = fallbackAt ?: return
            if (System.currentTimeMillis() >= target) {
                WidgetRenderer.updateAll(app)
            } else {
                // Handler uses uptime, which stops in deep sleep.
                armCallback(app)
            }
        }

        private var watchingMinutes = false
        private val boundaryReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (fallbackAt == null) return
                val app = context.applicationContext
                val minute = intent.action == Intent.ACTION_TIME_TICK
                if (minute && (!watchingMinutes || !app.getSystemService(android.os.PowerManager::class.java).isInteractive)) return
                WidgetRenderer.checkLocal(app, checkAge = !minute)
                if (!minute) armCallback(app)
            }
        }

        private fun watchBoundary(context: Context, target: Long?, minutes: Boolean = false) {
            val app = context.applicationContext
            if (fallbackAt != null && (target == null || watchingMinutes != minutes)) {
                app.unregisterReceiver(boundaryReceiver)
                fallbackAt = null
            }
            if (target != null && fallbackAt == null) {
                ContextCompat.registerReceiver(app, boundaryReceiver, IntentFilter().apply {
                    if (minutes) addAction(Intent.ACTION_TIME_TICK)
                    addAction(Intent.ACTION_SCREEN_ON)
                    addAction(Intent.ACTION_USER_PRESENT)
                }, ContextCompat.RECEIVER_NOT_EXPORTED)
            }
            watchingMinutes = minutes
            fallbackAt = target
            armCallback(app)
        }

        // Return whether the actual boundary has an exact alarm. The separate
        // non-waking window lets the launcher stop counting before a late alarm.
        internal fun scheduleRefresh(
            context: Context, atMillis: Long?, switchAt: Long? = null, watchMinutes: Boolean = false,
            hourlyAt: Long? = null,
        ): Boolean {
            val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            fun alarm(code: Int) = PendingIntent.getBroadcast(
                context, code, refreshIntent(context),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            minuteAlarm(context, manager, watchMinutes && atMillis != null)
            val pending = alarm(ALARM_REQUEST_CODE)
            val switch = alarm(ALARM_REQUEST_CODE + 1)
            manager.cancel(switch)
            if (atMillis == null) {
                watchBoundary(context, null)
                manager.cancel(pending)
                return false
            }
            val exact = try {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()) {
                    manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
                    true
                } else false
            } catch (_: SecurityException) {
                // The grant can be revoked between the check and setExact.
                false
            }
            // A distant next class only changes its displayed hour. Use the same
            // non-waking slot as the seconds guard, never a minute repeat for it.
            val guard = switchAt?.takeIf { !exact && it < atMillis }
            watchBoundary(context, hourlyAt ?: guard ?: atMillis, watchMinutes)
            try {
                if (!exact) manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pending)
                if (hourlyAt != null) manager.set(AlarmManager.RTC, hourlyAt, switch)
                else if (guard != null) manager.setWindow(AlarmManager.RTC, guard, 10 * 60_000L, switch)
            } catch (_: SecurityException) {
                // The local handler and 30-minute provider updates remain available.
            }
            return exact
        }
    }
}
