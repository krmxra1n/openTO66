package dev.opento66.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import es.antonborri.home_widget.HomeWidgetProvider

/** Orta (4x2) widget. Güncelleme uygulamadan tetiklenir (`updatePeriodMillis=0`). */
class OpenTo66MediumWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(
                id,
                OpenTo66WidgetRenderer.render(context, widgetData, medium = true),
            )
        }
    }
}
