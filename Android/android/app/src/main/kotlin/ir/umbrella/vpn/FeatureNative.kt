package ir.umbrella.vpn

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import ir.umbrella.vpn.bg.ConnectWidgetProvider

object FeatureNative {
    private const val PREFS = "umbrella_feature_prefs"

    fun updateConnectWidget(context: Context, connected: Boolean): Boolean {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean("widget_connected", connected).apply()
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(
            ComponentName(context, ConnectWidgetProvider::class.java),
        )
        for (id in ids) {
            ConnectWidgetProvider.updateWidget(context, manager, id, connected)
        }
        return true
    }

    fun publishQuickShortcuts(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) return false
        val manager = context.getSystemService(ShortcutManager::class.java) ?: return false
        fun shortcut(id: String, label: String, action: String): ShortcutInfo {
            val intent = Intent(context, ShortcutActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .putExtra(ShortcutActivity.EXTRA_TOGGLE_TOKEN, Settings.shortcutToggleToken())
                .putExtra("umbrella_shortcut_action", action)
            return ShortcutInfo.Builder(context, id)
                .setShortLabel(label)
                .setLongLabel(label)
                .setIcon(Icon.createWithResource(context, R.mipmap.ic_launcher_round))
                .setIntent(intent)
                .build()
        }
        return runCatching {
            manager.dynamicShortcuts = listOf(
                shortcut("umbrella_toggle", "اتصال / قطع", "toggle"),
                shortcut("umbrella_fastest", "سریع‌ترین سرور", "fastest"),
                shortcut("umbrella_gaming", "حالت بازی", "gaming"),
                shortcut("umbrella_speed", "سنجش سرعت", "speed"),
            )
            true
        }.getOrDefault(false)
    }
}
