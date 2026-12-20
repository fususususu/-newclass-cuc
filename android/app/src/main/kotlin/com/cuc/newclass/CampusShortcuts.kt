package com.cuc.newclass

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.ShortcutManager
import android.content.pm.ShortcutInfo
import android.net.Uri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal enum class CampusIdentity(val target: String, val packageName: String, val uri: String) {
    PINDUODUO(
        "pinduoduo",
        "com.xunmeng.pinduoduo",
        "pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE",
    ),
    TAOBAO(
        "taobao",
        "com.taobao.taobao",
        "taobao://m.taobao.com/tbopen/index.html?h5Url=" +
            "https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1011717" +
            "%2Flast-mile-fe%2Fend-collect-platform%2Fidentity-code%3Fx-ssr%3Dtrue",
    );

    val action get() = "com.cuc.newclass.shortcut.$target"

    companion object {
        fun forTarget(target: String?) = entries.firstOrNull { it.target == target }
        fun forAction(action: String?) = entries.firstOrNull { it.action == action }
    }
}

internal enum class ShortcutError(val code: String, val message: Int) {
    INVALID("bad_args", R.string.shortcut_invalid),
    MISSING("activity_not_found", R.string.shortcut_missing),
    BLOCKED("security_error", R.string.shortcut_blocked),
    UNSUPPORTED("pin_unsupported", R.string.shortcut_unsupported),
    FAILED("shortcut_failed", R.string.shortcut_failed),
}

internal object CampusShortcuts {
    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        val target = (call.arguments as? Map<*, *>)?.get("target") as? String
        val identity = CampusIdentity.forTarget(target)
        val error = when {
            identity == null -> ShortcutError.INVALID
            call.method == "openCampusIdentity" -> open(activity, identity)
            call.method == "pinCampusIdentity" -> pin(activity, identity)
            else -> return result.notImplemented()
        }
        if (error == null) {
            result.success(true)
        } else {
            result.error(error.code, activity.getString(error.message), null)
        }
    }

    // Never forward an incoming URI, package, flags or extras to another app.
    private fun viewIntent(identity: CampusIdentity) =
        Intent(Intent.ACTION_VIEW, Uri.parse(identity.uri)).setPackage(identity.packageName)

    fun open(activity: Activity, identity: CampusIdentity): ShortcutError? = guarded {
        val intent = viewIntent(identity)
        if (activity is CampusShortcutActivity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        activity.startActivity(intent)
        null
    }

    private fun pin(activity: Activity, identity: CampusIdentity): ShortcutError? = guarded {
        val manager = activity.getSystemService(ShortcutManager::class.java)
        if (manager?.isRequestPinShortcutSupported != true) return@guarded ShortcutError.UNSUPPORTED
        if (viewIntent(identity).resolveActivity(activity.packageManager) == null) {
            return@guarded ShortcutError.MISSING
        }
        // Pin the existing manifest shortcut by ID. The launcher reports acceptance of
        // the request here, but does not call back if the user cancels the dialog.
        val shortcut = ShortcutInfo.Builder(activity, identity.target).build()
        if (manager.requestPinShortcut(shortcut, null)) null else ShortcutError.UNSUPPORTED
    }

    inline fun guarded(block: () -> ShortcutError?): ShortcutError? = try {
        block()
    } catch (_: ActivityNotFoundException) {
        ShortcutError.MISSING
    } catch (_: SecurityException) {
        ShortcutError.BLOCKED
    } catch (_: RuntimeException) {
        ShortcutError.FAILED
    }
}
