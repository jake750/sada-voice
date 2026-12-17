package dev.fourat.sada

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import java.util.UUID
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/** One-tap widget: opens Sada straight into a new recording (sada://record). */
class QuickRecordWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        // A random key in the app's private storage, sent with the link: the
        // app starts a recording only for links that carry it, so another
        // app can't start one by sending sada://record to MainActivity.
        val key = widgetData.getString("launchKey", null)
            ?: UUID.randomUUID().toString().also { widgetData.edit().putString("launchKey", it).apply() }
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.quick_record_widget)
            val launch = HomeWidgetLaunchIntent.getActivity(
                context,
                MainActivity::class.java,
                Uri.parse("sada://record?k=$key"),
            )
            views.setOnClickPendingIntent(R.id.widget_root, launch)
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
