package com.cuc.newclass

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.TileService
import android.widget.Toast

abstract class CampusIdentityTileService : TileService() {
    internal abstract val identity: CampusIdentity

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun { launchIdentity() } else launchIdentity()
    }

    private fun launchIdentity() {
        val error = CampusShortcuts.guarded {
            val intent = Intent(this, CampusShortcutActivity::class.java)
                .setAction(identity.action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val pending = PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
                startActivityAndCollapse(pending)
            } else {
                @Suppress("DEPRECATION")
                startActivityAndCollapse(intent)
            }
            null
        }
        if (error != null) Toast.makeText(this, error.message, Toast.LENGTH_SHORT).show()
    }
}

class PinduoduoIdentityTileService : CampusIdentityTileService() {
    override val identity = CampusIdentity.PINDUODUO
}

class TaobaoIdentityTileService : CampusIdentityTileService() {
    override val identity = CampusIdentity.TAOBAO
}
