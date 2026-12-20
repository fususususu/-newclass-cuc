package com.cuc.newclass

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import es.antonborri.home_widget.HomeWidgetLaunchIntent

class CampusShortcutActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            if (savedInstanceState != null) return
            val error = dispatch(intent.action)
            if (error != null) Toast.makeText(applicationContext, error.message, Toast.LENGTH_SHORT).show()
        } finally {
            finish()
        }
    }

    private fun dispatch(action: String?): ShortcutError? {
        val identity = CampusIdentity.forAction(action)
        if (identity != null) return CampusShortcuts.open(this, identity)
        val uri = widgetUri(action) ?: return ShortcutError.INVALID
        return CampusShortcuts.guarded {
            // Build a fresh widget click. Static shortcuts carry CLEAR_TASK on their first intent.
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION)
                    .setData(Uri.parse(uri))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            )
            null
        }
    }

    companion object {
        internal fun widgetUri(action: String?) = when (action) {
            "com.cuc.newclass.shortcut.schedule" -> "newclass://schedule"
            "com.cuc.newclass.shortcut.electricity" -> "newclass://electricity"
            else -> null
        }
    }
}
