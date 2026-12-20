package com.cuc.newclass

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** Register once with flutterEngine.plugins.add(WallpaperImages()). */
internal class WallpaperImages : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private lateinit var channel: MethodChannel
    private lateinit var folder: File
    private var binding: ActivityPluginBinding? = null
    private var picking: MethodChannel.Result? = null
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        folder = File(binding.applicationContext.filesDir, "wallpaper_images")
        channel = MethodChannel(binding.binaryMessenger, "newclass/wallpaper")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() {
        binding?.removeActivityResultListener(this)
        binding = null
    }

    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
        picking?.success(null)
        picking = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> {
                if (picking != null) return result.error("busy", "正在选择图片", null)
                picking = result
                try {
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "image/*"
                    }
                    checkNotNull(binding).activity.startActivityForResult(intent, REQUEST)
                } catch (_: Exception) {
                    picking = null
                    result.error("picker", "无法打开系统图片选择器", null)
                }
            }
            "store" -> background(result) {
                val bytes = requireNotNull(call.arguments as? ByteArray)
                require(bytes.size in 1..MAX_BYTES)
                check(folder.isDirectory || folder.mkdirs())
                val file = File(folder, "${UUID.randomUUID()}.jpg")
                val temp = File.createTempFile("wallpaper", ".part", folder)
                try {
                    temp.writeBytes(bytes)
                    check(temp.renameTo(file))
                    file.name
                } finally {
                    temp.delete()
                }
            }
            "read", "delete" -> background(result) {
                val name = requireNotNull(call.arguments as? String)
                require(FILE_NAME.matches(name))
                val file = File(folder, name)
                if (call.method == "delete") {
                    check(!file.exists() || file.delete())
                    null
                } else {
                    require(file.length() in 1L..MAX_BYTES.toLong())
                    file.readBytes()
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val result = picking ?: return false
        picking = null
        val uri = data?.data
        val context = binding?.activity?.applicationContext
        if (resultCode != Activity.RESULT_OK || uri == null || context == null) {
            result.success(null)
            return true
        }
        background(result) {
            require(uri.scheme == "content")
            val temp = File.createTempFile("background", ".part", context.cacheDir)
            try {
                requireNotNull(context.contentResolver.openInputStream(uri)).use { input ->
                    temp.outputStream().buffered().use { output ->
                        val buffer = ByteArray(32768)
                        var total = 0
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            total += n
                            require(total <= MAX_BYTES)
                            output.write(buffer, 0, n)
                        }
                    }
                }
                normalize(temp)
            } finally {
                temp.delete()
            }
        }
        return true
    }

    private fun background(result: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            val value = runCatching { action() }
            main.post {
                if (!worker.isShutdown) value.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("image", "图片读写失败，请检查存储空间或选择 20 MB 以内的图片", null) },
                )
            }
        }
    }

    // Discard metadata (including GPS), flatten animation and apply EXIF before cropping.
    private fun normalize(file: File): ByteArray {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        val width = options.outWidth
        val height = options.outHeight
        require(width > 0 && height > 0 && width.toLong() * height <= 100_000_000)
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        fun sampled(length: Int) = (length - 1) / options.inSampleSize + 1
        while (sampled(maxOf(width, height)) > 3072 ||
            sampled(width).toLong() * sampled(height) > 6_000_000
        ) options.inSampleSize *= 2
        val orientation = runCatching {
            ExifInterface(file.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
        }.getOrDefault(1)
        val matrix = Matrix().apply {
            when (orientation) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
                ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> { setScale(-1f, 1f); postRotate(-90f) }
                ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
                ExifInterface.ORIENTATION_TRANSVERSE -> { setScale(-1f, 1f); postRotate(90f) }
                ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(270f)
            }
        }
        val bitmap = requireNotNull(BitmapFactory.decodeFile(file.path, options))
        try {
            val oriented = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            try {
                val output = ByteArrayOutputStream()
                check(oriented.compress(Bitmap.CompressFormat.JPEG, 93, output))
                return output.toByteArray()
            } finally {
                if (oriented !== bitmap) oriented.recycle()
            }
        } finally {
            bitmap.recycle()
        }
    }

    companion object {
        private const val REQUEST = 16061
        private const val MAX_BYTES = 20 * 1024 * 1024
        private val FILE_NAME = Regex("[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}\\.jpg")
    }
}
