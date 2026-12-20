package com.cuc.newclass.widget

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.util.Base64
import java.io.ByteArrayOutputStream
import io.flutter.plugin.common.MethodChannel

/** Keep only a small re-encoded thumbnail. No gallery access or persistent URI grant. */
class WidgetImages {
    private var pending: MethodChannel.Result? = null

    fun pick(activity: Activity, result: MethodChannel.Result) {
        if (pending != null) return result.error("busy", "正在选择图片", null)
        pending = result
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
            }, REQUEST)
        } catch (_: Exception) {
            pending = null
            result.error("picker", "无法打开系统图片选择器", null)
        }
    }

    fun finish(activity: Activity, uri: Uri?) {
        val result = pending ?: return
        pending = null
        if (uri == null) return result.success(null)
        val resolver = activity.applicationContext.contentResolver
        Thread {
            val thumbnail = runCatching {
                require(uri.scheme == "content")
                val bytes = resolver.openInputStream(uri)!!.use { input ->
                    val buffer = ByteArray(32768)
                    val output = ByteArrayOutputStream()
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        require(output.size() + n <= 20 * 1024 * 1024)
                        output.write(buffer, 0, n)
                    }
                    output.toByteArray()
                }
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
                val longest = maxOf(opts.outWidth, opts.outHeight)
                require(opts.outWidth > 0 && opts.outHeight > 0 && longest <= 20000)
                opts.inJustDecodeBounds = false
                while (longest / opts.inSampleSize.coerceAtLeast(1) > 768) {
                    opts.inSampleSize = opts.inSampleSize.coerceAtLeast(1) * 2
                }
                val source = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts))
                val angle = runCatching {
                    ExifInterface(bytes.inputStream()).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
                }.getOrDefault(1)
                val factor = minOf(1f, 384f / maxOf(source.width, source.height))
                val matrix = Matrix().apply {
                    setScale(factor, factor)
                    if (angle in listOf(2, 4, 5, 7)) postScale(-1f, 1f)
                    postRotate(when (angle) { 3, 4 -> 180f; 6, 7 -> 90f; 5, 8 -> -90f; else -> 0f })
                }
                val small = Bitmap.createBitmap(source, 0, 0, source.width, source.height, matrix, true)
                val output = ByteArrayOutputStream()
                check(small.compress(Bitmap.CompressFormat.JPEG, 77, output))
                require(output.size() <= 96 * 1024)
                output.toByteArray()
            }.getOrNull()
            activity.runOnUiThread {
                if (thumbnail == null) result.error("image", "无法读取，请换用 20 MB 以内的图片", null)
                else result.success(thumbnail)
            }
        }.start()
    }

    companion object {
        const val REQUEST = 2063

        internal fun decode(encoded: String?): Bitmap? = runCatching {
            val bytes = Base64.decode(encoded ?: return null, Base64.DEFAULT)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            if (bounds.outWidth !in 1..384 || bounds.outHeight !in 1..384) return null
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        }.getOrNull()
    }
}
