package com.cuc.newclass

import android.app.Activity
import android.app.ActivityManager
import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import androidx.work.WorkInfo
import androidx.work.WorkManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

object BackgroundDiagnostics {
    private const val PERIODIC = "newclass.electricity.periodic"
    private val executor = Executors.newSingleThreadExecutor()
    private val providers = mapOf(
        "schedule" to "widget.TodayScheduleWidgetProvider",
        "electricity" to "widget.ElectricityWidgetProvider",
        "combined" to "widget.CombinedWidgetProvider",
        "tasks" to "widget.TasksWidgetProvider",
        "countdown" to "widget.CountdownWidgetProvider",
        "nextClass" to "widget.NextClassWidgetProvider",
        "weekSchedule" to "widget.WeekScheduleWidgetProvider",
        "weather" to "widget.CampusWeatherWidgetProvider",
        "cat" to "widget.CampusCatWidgetProvider",
    )

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "backgroundDiagnostics" -> {
                val app = activity.applicationContext
                // WorkManager initialization and its database future both stay off the UI thread.
                executor.execute {
                    val data = runCatching { inspect(app) }.getOrNull()
                    Handler(Looper.getMainLooper()).post { result.success(data) }
                }
            }
            "openDiagnosticSettings" -> {
                val target = (call.arguments as? Map<*, *>)?.get("target") as? String
                result.success(openSettings(activity, target))
            }
            else -> result.notImplemented()
        }
    }

    private fun inspect(app: Context): Map<String, Any?> {
        val power = runCatching { app.getSystemService(PowerManager::class.java) }.getOrNull()
        val data = mutableMapOf<String, Any?>(
            "brand" to Build.BRAND,
            "manufacturer" to Build.MANUFACTURER,
            "exact" to runCatching {
                if (Build.VERSION.SDK_INT < 31) true
                else app.getSystemService(AlarmManager::class.java)?.canScheduleExactAlarms()
            }.getOrNull(),
            "exempt" to runCatching { power?.isIgnoringBatteryOptimizations(app.packageName) }.getOrNull(),
            "powerSaver" to runCatching { power?.isPowerSaveMode }.getOrNull(),
            "restricted" to runCatching {
                if (Build.VERSION.SDK_INT >= 28) app.getSystemService(ActivityManager::class.java)?.isBackgroundRestricted
                else null
            }.getOrNull(),
            "scheduleRenderedAt" to runCatching {
                es.antonborri.home_widget.HomeWidgetPlugin.getData(app)
                    .getLong("widget_schedule_rendered_at", 0L).takeIf { it > 0L }
            }.getOrNull(),
            "widgets" to providers.mapValues { (_, provider) ->
                runCatching {
                    val component = ComponentName(app, "${app.packageName}.$provider")
                    AppWidgetManager.getInstance(app).getAppWidgetIds(component).size
                }.getOrNull()
            },
        )
        runCatching {
            val infos = WorkManager.getInstance(app).getWorkInfosForUniqueWork(PERIODIC)
                .get(2, TimeUnit.SECONDS)
            // Old cancelled instances can coexist with a replacement. Only an active
            // periodic worker provides an estimate, never the one-off widget refresh.
            val work = infos.firstOrNull { !it.state.isFinished }
            data["workState"] = work?.state?.name ?: "INACTIVE"
            if (work?.state == WorkInfo.State.ENQUEUED) {
                val next = work.nextScheduleTimeMillis
                if (next in 1L..8640000000000000L) data["nextAt"] = next
            }
        }
        return data
    }

    private fun openSettings(activity: Activity, target: String?): Boolean {
        val uri = Uri.fromParts("package", activity.packageName, null)
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri)
        val intents = when (target) {
            "app", "autostart" -> emptyList()
            "battery" -> listOf(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            "powerSaver" -> listOf(Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS))
            "exact" -> if (Build.VERSION.SDK_INT >= 31) listOf(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, uri)) else emptyList()
            else -> return false
        }
        return (intents + details).any { intent -> runCatching { activity.startActivity(intent) }.isSuccess }
    }
}
