package com.cuc.newclass.widget

import android.content.Context
import android.content.Intent
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import dev.fluttercommunity.workmanager.BackgroundWorker
import dev.fluttercommunity.workmanager.buildTaskInputData

class ElectricityWidgetProvider : CampusWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) {
            // The worker publishes the result (or error) through HomeWidget.
            enqueueRefresh(context)
        }
    }

    companion object {
        const val ACTION_REFRESH =
            "com.cuc.newclass.widget.REFRESH_ELECTRICITY"
        private const val MANUAL_REFRESH_WORK = "newclass.electricity.manual"

        private fun enqueueRefresh(context: Context) {
            try {
                val input = buildTaskInputData(
                    "electricity-refresh", mapOf("electricityOnly" to true), uniqueName = MANUAL_REFRESH_WORK,
                )
                val request = OneTimeWorkRequest.Builder(
                    BackgroundWorker::class.java,
                )
                    .setInputData(input)
                    .setConstraints(
                        Constraints.Builder()
                            .setRequiredNetworkType(NetworkType.CONNECTED)
                            .build(),
                    )
                    .build()
                WorkManager.getInstance(context).enqueueUniqueWork(
                    MANUAL_REFRESH_WORK,
                    ExistingWorkPolicy.KEEP,
                    request,
                )
            } catch (_: Throwable) {
                // The periodic refresh remains available if this enqueue fails.
            }
        }
    }
}
