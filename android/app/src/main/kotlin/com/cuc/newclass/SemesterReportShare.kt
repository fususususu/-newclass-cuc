package com.cuc.newclass

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

object SemesterReportShare {
    private const val RETENTION_MS = 24 * 60 * 60 * 1000L

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        if (bytes == null || bytes.isEmpty()) {
            return result.error("share", "没有可分享的长图", null)
        }
        thread(name = "semester-report-share") {
            val dir = File(activity.cacheDir, "semester-reports")
            var pending: File? = null
            try {
                dir.mkdirs()
                // A recipient may still be opening a previous image. Don't
                // overwrite it or reuse a previously granted URI.
                val cutoff = System.currentTimeMillis() - RETENTION_MS
                dir.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
                val file = File.createTempFile("report-", ".png", dir)
                pending = file
                file.writeBytes(bytes)
                val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", file)
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "image/png"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = ClipData.newRawUri("学期回顾", uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                activity.runOnUiThread {
                    try {
                        check(!activity.isFinishing && !activity.isDestroyed)
                        activity.startActivity(Intent.createChooser(send, "分享学期回顾"))
                        result.success(true)
                    } catch (_: Exception) {
                        file.delete()
                        result.error("share", "无法打开分享面板", null)
                    }
                }
            } catch (_: Exception) {
                pending?.delete()
                activity.runOnUiThread { result.error("share", "无法准备长图", null) }
            }
        }
    }
}
