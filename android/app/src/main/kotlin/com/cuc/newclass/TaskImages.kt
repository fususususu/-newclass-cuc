package com.cuc.newclass

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.ArrayDeque

internal class TaskImages {
    private var pending: MethodChannel.Result? = null
    private var document = false
    private var channel: MethodChannel? = null
    private val shares = ArrayDeque<Intent>()

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "newclass/taskFiles").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickDocument" -> pick(activity, result, true)
                    "openDocument" -> result.success(TaskAttachments.open(activity, call.arguments as? String ?: ""))
                    "takeShare" -> takeShare(activity, result)
                    else -> result.notImplemented()
                }
            }
        }
        receive(activity.intent)
    }

    fun receive(intent: Intent?) {
        if (intent == null || (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE)) return
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        // Retain URI grants without making files before Dart has protected the
        // draft from resume-time cleanup. Never replay the same launch intent.
        if (shares.size < 10) shares.addLast(Intent(intent))
        intent.action = null
        channel?.invokeMethod("shareReady", null)
    }

    @Suppress("DEPRECATION")
    private fun takeShare(activity: Activity, result: MethodChannel.Result) {
        val intent = shares.pollFirst() ?: return result.success(null)
        val context = activity.applicationContext
        Thread {
            val uris = linkedSetOf<Uri>()
            var skipped = false
            var subject = ""
            var text = ""
            fun include(uri: Uri?) {
                if (uri == null) return
                if (uris.size < 10) uris.add(uri) else if (uri !in uris) skipped = true
            }
            runCatching {
                subject = intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString().orEmpty()
                text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
                if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                    intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.forEach(::include)
                } else {
                    include(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
                }
                intent.clipData?.let { clip ->
                    for (i in 0 until clip.itemCount) {
                        val item = clip.getItemAt(i)
                        include(item.uri)
                        if (text.isBlank()) text = item.text?.toString().orEmpty()
                    }
                }
            }.onFailure { skipped = true }
            val files = mutableListOf<File>()
            for (uri in uris) {
                runCatching { TaskAttachments.copy(context, uri) }
                    .onSuccess { files.add(it) }
                    .onFailure { skipped = true }
            }
            activity.runOnUiThread {
                if (activity.isDestroyed) {
                    files.forEach { it.delete() }
                } else {
                    result.success(mapOf(
                        "subject" to subject,
                        "text" to text,
                        "files" to files.map { it.absolutePath },
                        "skipped" to skipped,
                    ))
                }
            }
        }.start()
    }

    fun pick(activity: Activity, result: MethodChannel.Result, document: Boolean = false) {
        if (pending != null) return result.error("busy", "正在选择附件", null)
        pending = result
        this.document = document
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = if (document) "*/*" else "image/*"
                if (document) putExtra(Intent.EXTRA_MIME_TYPES, TaskAttachments.documents.values.toTypedArray())
            }, REQUEST)
        } catch (_: Exception) {
            pending = null
            result.error("picker", "无法打开系统文件选择器", null)
        }
    }

    fun finish(activity: Activity, uri: Uri?) {
        val result = pending ?: return
        val isDocument = document
        pending = null
        if (uri == null) return result.success(null)
        val context = activity.applicationContext
        Thread {
            val file = runCatching { TaskAttachments.copy(context, uri, isDocument) }.getOrNull()
            activity.runOnUiThread {
                if (activity.isDestroyed) file?.delete()
                else if (file == null) result.error("attachment", "附件无法读取、格式不支持或超过 20 MB", null)
                else result.success(file.absolutePath)
            }
        }.start()
    }

    companion object { const val REQUEST = 2005 }
}
