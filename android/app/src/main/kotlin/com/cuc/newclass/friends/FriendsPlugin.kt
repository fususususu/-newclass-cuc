package com.cuc.newclass.friends

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.BitMatrix
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

internal class FriendsPlugin : QrPlugin(
    channelName = "newclass/friends",
    requestBase = 6240,
    label = "好友课表",
    imageName = "好友课表.png",
    readError = "未识别到好友课表二维码，请使用清晰原图或课表文件",
    defaultError = "friends",
) {
    override fun acceptCode(text: String) = FriendQr.unpack(text)

    override fun handleOther(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "qr" -> background(reply, "二维码生成失败，请改用文件") {
                FriendQr.encode(requireNotNull(call.argument<String>("document")))?.let(::render)
            }
            "file" -> openDocument(3, reply, "*/*", "文件读取失败，请选择不超过 256 KB 的好友课表文件") {
                FriendQr.read(it).decodeToString(throwOnInvalidSequence = true)
            }
            "saveFile" -> saveDocument(5, reply, "application/json", "好友课表.json", call.argument("bytes"))
            else -> reply.notImplemented()
        }
    }
}

internal abstract class QrPlugin(
    private val channelName: String,
    private val requestBase: Int,
    private val label: String,
    private val imageName: String,
    private val readError: String,
    private val defaultError: String,
    private val cancelledSave: Boolean? = null,
) : FlutterPlugin, ActivityAware, PluginRegistry.ActivityResultListener {
    private lateinit var channel: MethodChannel
    private var binding: ActivityPluginBinding? = null
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private class Request(
        val code: Int,
        val reply: MethodChannel.Result,
        val error: String,
        val cancelled: Boolean?,
        val consume: (ContentResolver, Intent) -> Any,
    )
    private var pending: Request? = null

    protected abstract fun acceptCode(text: String): String
    protected abstract fun handleOther(call: MethodCall, reply: MethodChannel.Result)
    protected open fun errorCode(error: Throwable): String = defaultError

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, channelName)
        channel.setMethodCallHandler(::handle)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        pending = null
        worker.shutdownNow()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        binding?.removeActivityResultListener(this)
        binding = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
        pending?.let { it.reply.success(it.cancelled) }
        pending = null
    }

    protected fun background(reply: MethodChannel.Result, error: String?, task: () -> Any?) {
        worker.execute {
            val result = runCatching(task)
            main.post {
                if (!worker.isShutdown) {
                    result.fold({ reply.success(it) }, { reply.error(errorCode(it), error, null) })
                }
            }
        }
    }

    private fun handle(call: MethodCall, reply: MethodChannel.Result) {
        val activity = binding?.activity ?: return reply.error("detached", "请重新打开$label", null)
        if (pending != null) return reply.error("busy", "请先完成上一次操作", null)
        when (call.method) {
            "scan" -> launch(SCAN, reply, Intent(activity, FriendScanActivity::class.java)
                .putExtra(FriendScanActivity.EXTRA_LABEL, label), readError) { _, data ->
                acceptCode(requireNotNull(data.getStringExtra("qr")))
            }
            "image" -> openDocument(IMAGE, reply, "image/*", readError) {
                acceptCode(readImage(QrCodec.read(it, 16 * 1024 * 1024)))
            }
            "saveImage" -> saveDocument(SAVE_IMAGE, reply, "image/png", imageName,
                call.argument<Any>("bytes") as? ByteArray)
            else -> handleOther(call, reply)
        }
    }

    protected fun openDocument(
        request: Int, reply: MethodChannel.Result, mime: String, error: String,
        read: (java.io.InputStream) -> String,
    ) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
        }
        launch(request, reply, intent, error) { resolver, data ->
            val uri = requireNotNull(data.data)
            require(uri.scheme == "content")
            requireNotNull(resolver.openInputStream(uri)).use(read)
        }
    }

    protected fun saveDocument(
        request: Int, reply: MethodChannel.Result, mime: String, name: String, bytes: ByteArray?,
    ) {
        if (bytes == null || bytes.isEmpty()) return reply.error(defaultError, null, null)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, name)
        }
        launch(request, reply, intent, "保存失败，请检查可用空间和文件权限", cancelledSave) { resolver, data ->
            val uri = requireNotNull(data.data)
            require(uri.scheme == "content")
            requireNotNull(resolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
            true
        }
    }

    @Suppress("DEPRECATION")
    private fun launch(
        request: Int, reply: MethodChannel.Result, intent: Intent, error: String,
        cancelled: Boolean? = null, consume: (ContentResolver, Intent) -> Any,
    ) {
        val code = requestBase + request
        try {
            pending = Request(code, reply, error, cancelled, consume)
            checkNotNull(binding).activity.startActivityForResult(intent, code)
        } catch (_: Exception) {
            pending = null
            reply.error("launch", "无法打开扫码或文件选择器", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val request = pending?.takeIf { it.code == requestCode } ?: return false
        pending = null
        val resolver = binding?.activity?.applicationContext?.contentResolver
        if (requestCode == requestBase + SCAN && resultCode == Activity.RESULT_FIRST_USER) {
            request.reply.error("camera", "相机不可用，请检查权限或从图片导入", null)
        } else if (resultCode != Activity.RESULT_OK || data == null || resolver == null) {
            request.reply.success(request.cancelled)
        } else {
            background(request.reply, request.error) { request.consume(resolver, data) }
        }
        return true
    }

    protected fun render(matrix: BitMatrix): ByteArray {
        val bitmap = Bitmap.createBitmap(matrix.width, matrix.height, Bitmap.Config.ARGB_8888)
        try {
            val line = IntArray(matrix.width)
            for (y in 0 until matrix.height) {
                for (x in line.indices) line[x] = if (matrix[x, y]) Color.BLACK else Color.WHITE
                bitmap.setPixels(line, 0, line.size, 0, y, line.size, 1)
            }
            val output = ByteArrayOutputStream()
            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output))
            return output.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    private fun readImage(bytes: ByteArray): String {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        require(options.outWidth in 1..32768 && options.outHeight in 1..32768)
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 2048) {
            options.inSampleSize *= 2
        }
        val bitmap = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options))
        val w = bitmap.width
        val h = bitmap.height
        val pixels = IntArray(w * h)
        try {
            bitmap.getPixels(pixels, 0, w, 0, 0, w, h)
        } finally {
            bitmap.recycle()
        }
        return requireNotNull(QrCodec.scan(RGBLuminanceSource(w, h, pixels)))
    }

    private companion object {
        const val SCAN = 1
        const val IMAGE = 2
        const val SAVE_IMAGE = 4
    }
}
