@file:Suppress("DEPRECATION")

package com.cuc.newclass.friends

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.Camera
import android.os.Bundle
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import com.google.zxing.PlanarYUVLuminanceSource
import java.util.concurrent.Executors
import kotlin.math.min

/** The camera belongs to this activity only. No frame is persisted. */
class FriendScanActivity : Activity(), SurfaceHolder.Callback {
    companion object {
        internal const val EXTRA_LABEL = "qrLabel"
    }

    private lateinit var preview: SurfaceView
    private val decoder = Executors.newSingleThreadExecutor()
    private var camera: Camera? = null
    private var resumed = false
    private var ready = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or WindowManager.LayoutParams.FLAG_SECURE)
        val root = FrameLayout(this).apply { fitsSystemWindows = true }
        preview = SurfaceView(this)
        preview.holder.addCallback(this)
        root.addView(preview, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
        root.addView(TextView(this).apply {
            val label = intent.getStringExtra(EXTRA_LABEL) ?: "好友课表"
            text = "将${label}二维码完整放入画面中"
            gravity = Gravity.CENTER
            setTextColor(-1)
            textSize = 17f
            setBackgroundColor(0x99000000.toInt())
            setPadding(24, 56, 24, 36)
        }, FrameLayout.LayoutParams(-1, -2, Gravity.TOP))
        root.addView(Button(this).apply {
            text = "取消扫码"
            setOnClickListener { finish() }
        }, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
            bottomMargin = (32 * resources.displayMetrics.density).toInt()
        })
        setContentView(root)
        if (!permitted()) requestPermissions(arrayOf(Manifest.permission.CAMERA), 1)
    }

    private fun permitted() = checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code == 1) {
            if (permitted()) start() else unavailable()
        }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        start()
    }

    override fun onPause() {
        resumed = false
        release()
        super.onPause()
    }

    override fun onDestroy() {
        decoder.shutdownNow()
        super.onDestroy()
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        ready = true
        start()
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        ready = false
        release()
    }

    private fun unavailable() {
        setResult(RESULT_FIRST_USER)
        finish()
    }

    private fun start() {
        if (!ready || !resumed || !permitted() || isFinishing || camera != null) return
        try {
            val info = Camera.CameraInfo()
            val id = (0 until Camera.getNumberOfCameras()).firstOrNull {
                Camera.getCameraInfo(it, info)
                info.facing == Camera.CameraInfo.CAMERA_FACING_BACK
            } ?: 0
            Camera.getCameraInfo(id, info)
            val device = Camera.open(id)
            camera = device
            val params = device.parameters
            val size = params.supportedPreviewSizes.filter { it.width <= 1920 && it.height <= 1080 }
                .maxByOrNull { it.width * it.height } ?: params.previewSize
            params.setPreviewSize(size.width, size.height)
            params.previewFormat = ImageFormat.NV21
            if (Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE in params.supportedFocusModes) {
                params.focusMode = Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE
            }
            device.parameters = params
            device.setDisplayOrientation(info.orientation)
            val rotated = info.orientation % 180 != 0
            val w = if (rotated) size.height else size.width
            val h = if (rotated) size.width else size.height
            val scale = min(preview.rootView.width.toFloat() / w, preview.rootView.height.toFloat() / h)
            preview.layoutParams = FrameLayout.LayoutParams((w * scale).toInt(), (h * scale).toInt(), Gravity.CENTER)
            device.setPreviewDisplay(preview.holder)
            device.setErrorCallback { _, failed -> if (failed === camera) unavailable() }
            device.startPreview()
            nextFrame(device, size.width, size.height)
        } catch (_: Exception) {
            release()
            unavailable()
        }
    }

    // Request only one frame at a time to keep decoding off the UI thread and
    // prevent a backlog. Late results from a paused camera are discarded.
    private fun nextFrame(device: Camera, width: Int, height: Int) {
        if (camera !== device || isFinishing) return
        device.setOneShotPreviewCallback { bytes, _ ->
            if (camera !== device || isFinishing) return@setOneShotPreviewCallback
            decoder.execute {
                val text = runCatching {
                    QrCodec.scan(PlanarYUVLuminanceSource(bytes, width, height, 0, 0, width, height, false))
                }.getOrNull()
                runOnUiThread {
                    if (camera !== device || isFinishing) return@runOnUiThread
                    if (text != null) {
                        setResult(RESULT_OK, Intent().putExtra("qr", text))
                        finish()
                    } else {
                        preview.postDelayed({ nextFrame(device, width, height) }, 100)
                    }
                }
            }
        }
    }

    private fun release() {
        val device = camera ?: return
        camera = null
        runCatching { device.stopPreview() }
        device.release()
    }
}
