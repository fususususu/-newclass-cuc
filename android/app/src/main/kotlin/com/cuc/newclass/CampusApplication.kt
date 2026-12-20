package com.cuc.newclass

import android.app.Application
import android.content.res.Configuration
import com.adnogpu.bridge.CampusBridgePlugin
import com.cuc.newclass.widget.WidgetRenderer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CampusApplication : Application(), CampusBridgePlugin.Host {
    private var nightMode = Configuration.UI_MODE_NIGHT_UNDEFINED

    override fun onCreate() {
        super.onCreate()
        nightMode = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        LegacyNotificationCleanup.start(this)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val mode = newConfig.uiMode and Configuration.UI_MODE_NIGHT_MASK
        if (mode != nightMode) {
            nightMode = mode
            WidgetRenderer.updateAll(this)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "weatherDemand" -> result.success(mapOf("widget" to WidgetRenderer.needsWeather(this)))
            else -> result.notImplemented()
        }
    }
}
