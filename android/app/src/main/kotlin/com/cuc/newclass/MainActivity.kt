package com.cuc.newclass

import android.app.AlarmManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import com.cuc.newclass.update.UpdateJobs
import com.cuc.newclass.widget.TodayScheduleWidgetProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.ArrayDeque

class MainActivity : FlutterActivity() {
    private val permissionIntents = ArrayDeque<Intent>()
    private val permissionRequestCode = 2001
    private val taskImages = TaskImages()
    private val widgetImages = com.cuc.newclass.widget.WidgetImages()

    override fun onResume() {
        super.onResume()
        // Reconcile missed midnight/end-of-lesson alarms without a network sync.
        sendBroadcast(TodayScheduleWidgetProvider.refreshIntent(this))
    }

    override fun onNewIntent(intent: Intent) {
        // The widget stream may still be starting when Android restores a task.
        setIntent(intent)
        super.onNewIntent(intent)
        taskImages.receive(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(com.cuc.newclass.friends.FriendsPlugin())
        flutterEngine.plugins.add(WallpaperImages())
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.plugins.add(com.cuc.newclass.backup.BackupBridge())
        flutterEngine.plugins.add(com.cuc.newclass.backup.CloudQr())
        taskImages.attach(this, messenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "newclass/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "directLaunch" -> result.success(
                        (intent?.action != null && intent?.action != Intent.ACTION_MAIN) ||
                            intent?.data != null
                    )
                    "ocrCaptcha" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null) {
                            result.error("bad_args", "missing bytes", null)
                        } else {
                            CaptchaOcrEngine.recognize(
                                applicationContext,
                                bytes,
                                onSuccess = { result.success(it) },
                                onError = { error ->
                                    result.error("ocr_failed", error.message, null)
                                },
                            )
                        }
                    }
                    "updateCacheInfo", "updateStatus", "startUpdate", "cancelUpdate", "clearUpdate", "installApk", "openUpdateWebsite" ->
                        UpdateJobs.handle(this, call, result)
                    "appVersion" -> {
                        try {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val code = if (Build.VERSION.SDK_INT >= 28) {
                                info.longVersionCode.toInt()
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode
                            }
                            result.success(
                                mapOf(
                                    "code" to code,
                                    "name" to (info.versionName ?: ""),
                                ),
                            )
                        } catch (error: Exception) {
                            result.error("version_failed", error.message, null)
                        }
                    }
                    "openCampusIdentity", "pinCampusIdentity" -> CampusShortcuts.handle(this, call, result)
                    "backgroundDiagnostics", "openDiagnosticSettings" -> BackgroundDiagnostics.handle(this, call, result)
                    "pickTaskImage" -> taskImages.pick(this, result)
                    "pickWidgetImage" -> widgetImages.pick(this, result)
                    "shareSemesterReport" -> SemesterReportShare.handle(this, call, result)
                    "openWeatherSource" -> {
                        val url = if (call.argument<Boolean>("license") == true)
                            "https://creativecommons.org/licenses/by/4.0/" else "https://open-meteo.com/"
                        result.success(runCatching {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                            true
                        }.getOrDefault(false))
                    }
                    "saveExport" -> saveExport(call.argument("name"), call.argument("bytes"), result)
                    "openFile" -> result.success(
                        openFile(call.argument("path"), call.argument("mime")),
                    )
                    "openAppSettings" -> {
                        try {
                            val intent = Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName"),
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("settings_failed", error.message, null)
                        }
                    }
                    "requestStartupPermissions" -> {
                        requestStartupPermissions()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private var exportRequest: Pair<ByteArray, MethodChannel.Result>? = null

    /// 用系统其他应用打开已下载附件（.doc/.xls/.pdf 等）。
    /// 文件位于缓存目录，经 FileProvider 授权读取后发 ACTION_VIEW。
    private fun openFile(path: String?, mime: String?): Boolean {
        if (path.isNullOrBlank()) return false
        val file = java.io.File(path)
        if (!file.exists()) return false
        return runCatching {
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime ?: "*/*")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "打开附件"))
            true
        }.getOrDefault(false)
    }

    private fun saveExport(name: String?, bytes: ByteArray?, result: MethodChannel.Result) {
        val mime = when (name?.substringAfterLast('.')) {
            "ics" -> "text/calendar"
            "png" -> "image/png"
            "txt" -> if (name == "newclass-diagnostics.txt" && bytes != null && bytes.size <= 8192 &&
                bytes.toString(Charsets.UTF_8).startsWith("newclass 诊断报告\n")) "text/plain"
                else return result.error("format", "诊断报告格式无效", null)
            else -> return result.error("format", "不支持的文件类型", null)
        }
        if (bytes == null || bytes.isEmpty() || exportRequest != null) {
            return result.error("export", "无法保存课表", null)
        }
        exportRequest = bytes to result
        try {
            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, name)
            }, 2004)
        } catch (_: Exception) {
            exportRequest = null
            result.error("export", "设备没有可用的文件选择器", null)
        }
    }

    private fun requestStartupPermissions() {
        permissionIntents.clear()
        val powerManager = getSystemService(PowerManager::class.java)
        if (powerManager != null &&
            !powerManager.isIgnoringBatteryOptimizations(packageName)
        ) {
            permissionIntents.add(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:$packageName"),
                ),
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val alarmManager = getSystemService(AlarmManager::class.java)
            if (alarmManager != null && !alarmManager.canScheduleExactAlarms()) {
                permissionIntents.add(
                    Intent(
                        Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                        Uri.parse("package:$packageName"),
                    ),
                )
            }
        }
        launchNextPermission()
    }

    private fun launchNextPermission() {
        val intent = permissionIntents.pollFirst() ?: return
        try {
            startActivityForResult(intent, permissionRequestCode)
        } catch (_: Exception) {
            launchNextPermission()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == com.cuc.newclass.widget.WidgetImages.REQUEST) {
            widgetImages.finish(this, if (resultCode == RESULT_OK) data?.data else null)
            return
        }
        if (requestCode == TaskImages.REQUEST) {
            taskImages.finish(this, if (resultCode == RESULT_OK) data?.data else null)
        } else if (requestCode == 2004) {
            val (bytes, result) = exportRequest ?: return
            exportRequest = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) return result.success(false)
            Thread {
                try {
                    requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    runOnUiThread { result.success(true) }
                } catch (_: Exception) {
                    runOnUiThread { result.error("export", "文件写入失败", null) }
                }
            }.start()
        } else if (requestCode == permissionRequestCode) {
            launchNextPermission()
        }
    }

    // The OCR session is process-scoped. Closing it from onDestroy can race an
    // in-flight inference when the activity is recreated; let the process own it.
}
