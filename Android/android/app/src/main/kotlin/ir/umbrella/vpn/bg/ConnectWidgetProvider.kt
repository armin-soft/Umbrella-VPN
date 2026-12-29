package ir.umbrella.vpn.bg

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.widget.RemoteViews
import ir.umbrella.vpn.R
import ir.umbrella.vpn.Settings
import ir.umbrella.vpn.ShortcutActivity

class ConnectWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val connected = context
            .getSharedPreferences("umbrella_feature_prefs", Context.MODE_PRIVATE)
            .getBoolean("widget_connected", false)
        for (id in appWidgetIds) {
            updateWidget(context, appWidgetManager, id, connected)
        }
    }

    companion object {
        fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            widgetId: Int,
            connected: Boolean,
        ) {
            val views = RemoteViews(context.packageName, R.layout.widget_connect)
            views.setTextViewText(
                R.id.widget_status,
                if (connected) "متصل است — برای قطع لمس کنید" else "قطع است — برای اتصال لمس کنید",
            )
            views.setTextViewText(
                R.id.widget_action,
                if (connected) "قطع اتصال" else "اتصال سریع",
            )
            val intent = Intent(context, ShortcutActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .putExtra(
                    ShortcutActivity.EXTRA_TOGGLE_TOKEN,
                    Settings.shortcutToggleToken(),
                )
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val pending = PendingIntent.getActivity(
                context,
                widgetId,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            manager.updateAppWidget(widgetId, views)
        }

        fun canToggleSilently(context: Context): Boolean =
            Settings.activeConfigPath.isNotBlank() && VpnService.prepare(context) == null
    }
}
