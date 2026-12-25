package dev.opento66.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import es.antonborri.home_widget.HomeWidgetProvider

/** Kısayollar (4x1) widget. Güncelleme uygulamadan tetiklenir (`updatePeriodMillis=0`). */
class OpenTo66ShortcutsWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, OpenTo66WidgetPanels.shortcuts(context))
        }
    }
}
