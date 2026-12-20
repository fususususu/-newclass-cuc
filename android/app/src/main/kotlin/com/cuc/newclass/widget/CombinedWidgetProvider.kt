package com.cuc.newclass.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import es.antonborri.home_widget.HomeWidgetPlugin

class CombinedWidgetProvider : CampusWidgetProvider()
class NextClassWidgetProvider : CampusWidgetProvider()
class WeekScheduleWidgetProvider : CampusWidgetProvider()
class CampusWeatherWidgetProvider : CampusWidgetProvider()

abstract class CampusWidgetProvider : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        // HomeWidget also broadcasts an empty id array when only the combined
        // widget is installed. AppWidgetProvider would skip onUpdate in that case.
        if (intent.action == AppWidgetManager.ACTION_APPWIDGET_UPDATE &&
            intent.getIntArrayExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS).let { it == null || it.isEmpty() }
        ) {
            WidgetRenderer.providerUpdate(context, intArrayOf())
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        WidgetRenderer.providerUpdate(context, ids)

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        newOptions: Bundle,
    ) = WidgetRenderer.updateAll(context)

    override fun onDeleted(context: Context, ids: IntArray) {
        val edit = HomeWidgetPlugin.getData(context).edit()
        ids.forEach { edit.remove(WidgetStyle.key(it)) }
        edit.apply()
        WidgetRenderer.updateAll(context)
    }

    override fun onRestored(context: Context, oldIds: IntArray, newIds: IntArray) {
        val prefs = HomeWidgetPlugin.getData(context)
        val saved = prefs.all
        val edit = prefs.edit()
        oldIds.forEach { edit.remove(WidgetStyle.key(it)) }
        oldIds.zip(newIds).forEach { (old, new) ->
            edit.putString(WidgetStyle.key(new), saved[WidgetStyle.key(old)] as? String)
        }
        edit.apply()
    }

    // Removing the last standalone schedule must keep the alarm for any combined widgets.
    override fun onDisabled(context: Context) = WidgetRenderer.updateAll(context)
}
