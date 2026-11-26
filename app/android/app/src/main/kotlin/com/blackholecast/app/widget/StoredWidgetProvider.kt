package com.blackholecast.app.widget

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Both widget sizes draw from what the Dart publisher stored, so they work
 * with no app process. A failure to draw never crashes the receiver.
 */
abstract class StoredWidgetProvider(private val large: Boolean) : HomeWidgetProvider() {
    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(ComponentName(context, javaClass))
        draw(context, manager, ids, HomeWidgetPlugin.getData(context))
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) = draw(context, appWidgetManager, appWidgetIds, widgetData)

    private fun draw(
        context: Context,
        manager: AppWidgetManager,
        ids: IntArray,
        data: SharedPreferences,
    ) {
        for (id in ids) {
            try {
                manager.updateAppWidget(id, WidgetRenderer.render(context, data, large))
            } catch (e: Exception) {
                Log.w("BlackholeCastWidget", "Widget draw failed (${e.javaClass.simpleName})")
            }
        }
    }
}
