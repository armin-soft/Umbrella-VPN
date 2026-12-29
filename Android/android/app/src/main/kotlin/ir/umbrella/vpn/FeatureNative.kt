package ir.umbrella.vpn

import android.app.Activity
import android.app.KeyguardManager
import android.app.usage.UsageStats
import android.app.usage.UsageStatsManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.CancellationSignal
import android.provider.Settings as AndroidSettings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.speech.RecognizerIntent
import android.util.Base64
import ir.umbrella.vpn.bg.ConnectWidgetProvider
import java.security.KeyStore
import java.util.Calendar
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

object FeatureNative {
    const val REQ_SPEECH = 7411
    private const val KEY_ALIAS = "umbrella_vault_key"
    private const val PREFS = "umbrella_feature_prefs"

    @Volatile
    var speechCallback: ((String?) -> Unit)? = null


    private fun vaultKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.let {
            return it.secretKey
        }
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore",
        )
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    fun vaultAvailable(): Boolean = runCatching { vaultKey(); true }.getOrDefault(false)

    fun vaultEncrypt(plaintext: String): String? = runCatching {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, vaultKey())
        val iv = cipher.iv
        val body = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        Base64.encodeToString(iv + body, Base64.NO_WRAP)
    }.getOrNull()

    fun vaultDecrypt(encoded: String): String? = runCatching {
        val raw = Base64.decode(encoded, Base64.NO_WRAP)
        require(raw.size > 12)
        val iv = raw.copyOfRange(0, 12)
        val body = raw.copyOfRange(12, raw.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, vaultKey(), GCMParameterSpec(128, iv))
        String(cipher.doFinal(body), Charsets.UTF_8)
    }.getOrNull()


    fun biometricStatus(context: Context): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return "unavailable"
        val manager = context.getSystemService(BiometricManager::class.java)
            ?: return "unavailable"
        val authenticators = BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL
        return when (manager.canAuthenticate(authenticators)) {
            BiometricManager.BIOMETRIC_SUCCESS -> "available"
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> "none_enrolled"
            BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE -> "no_hardware"
            else -> "unavailable"
        }
    }

    fun authenticate(activity: Activity, title: String, subtitle: String, done: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            val keyguard = activity.getSystemService(KeyguardManager::class.java)
            val intent = keyguard?.createConfirmDeviceCredentialIntent(title, subtitle)
            if (intent == null) {
                done(false)
            } else {
                speechCallback = { done(it == "ok") }
                @Suppress("DEPRECATION")
                activity.startActivityForResult(intent, REQ_SPEECH)
            }
            return
        }
        val prompt = BiometricPrompt.Builder(activity)
            .setTitle(title)
            .setSubtitle(subtitle)
            .setAllowedAuthenticators(
                BiometricManager.Authenticators.BIOMETRIC_WEAK or
                    BiometricManager.Authenticators.DEVICE_CREDENTIAL,
            )
            .build()
        prompt.authenticate(
            CancellationSignal(),
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    result: BiometricPrompt.AuthenticationResult?,
                ) = done(true)

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) =
                    done(false)
            },
        )
    }


    fun wifiSnapshot(context: Context): Map<String, Any?> {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        val network = connectivity?.activeNetwork
        val caps = network?.let { connectivity.getNetworkCapabilities(it) }
        val isWifi = caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        var ssid = ""
        var bssid = ""
        if (isWifi) {
            val wifi = context.applicationContext
                .getSystemService(Context.WIFI_SERVICE) as? WifiManager
            @Suppress("DEPRECATION")
            val info: WifiInfo? = wifi?.connectionInfo
            if (info != null) {
                ssid = info.ssid?.trim('"')?.takeIf { it != "<unknown ssid>" } ?: ""
                bssid = info.bssid?.takeIf { it != "02:00:00:00:00:00" } ?: ""
            }
        }
        val link: LinkProperties? = network?.let { connectivity.getLinkProperties(it) }
        val gateway = link?.routes
            ?.firstOrNull { it.isDefaultRoute && it.gateway != null }
            ?.gateway?.hostAddress ?: ""
        val dns = link?.dnsServers?.mapNotNull { it.hostAddress } ?: emptyList()
        return mapOf(
            "ssid" to ssid,
            "bssid" to bssid,
            "gatewayIp" to gateway,
            "dnsServers" to dns,
            "isWifi" to isWifi,
        )
    }


    fun hasUsageAccess(context: Context): Boolean {
        val manager = context.getSystemService(UsageStatsManager::class.java) ?: return false
        val now = System.currentTimeMillis()
        val stats = manager.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY,
            now - 24 * 60 * 60 * 1000L,
            now,
        )
        return !stats.isNullOrEmpty()
    }

    fun usageMinutesToday(context: Context): Map<String, Int> {
        val manager = context.getSystemService(UsageStatsManager::class.java)
            ?: return emptyMap()
        val calendar = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val stats: List<UsageStats> = manager.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY,
            calendar.timeInMillis,
            System.currentTimeMillis(),
        ) ?: return emptyMap()
        val out = mutableMapOf<String, Int>()
        for (stat in stats) {
            val minutes = (stat.totalTimeInForeground / 60000L).toInt()
            if (minutes > 0) {
                out[stat.packageName] = (out[stat.packageName] ?: 0) + minutes
            }
        }
        return out
    }

    fun openUsageAccessSettings(context: Context): Boolean = runCatching {
        context.startActivity(
            Intent(AndroidSettings.ACTION_USAGE_ACCESS_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        true
    }.getOrDefault(false)


    fun isAlwaysOnVpn(context: Context): Boolean {
        val app = runCatching {
            AndroidSettings.Secure.getString(
                context.contentResolver,
                "always_on_vpn_app",
            )
        }.getOrNull()
        return app == context.packageName
    }

    fun setKillSwitchIntent(context: Context, enabled: Boolean): Boolean {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean("kill_switch", enabled).apply()
        return true
    }

    fun killSwitchIntent(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean("kill_switch", false)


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


    fun recognizeSpeech(activity: Activity, done: (String?) -> Unit) {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "fa-IR")
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "fa-IR")
            putExtra(RecognizerIntent.EXTRA_PROMPT, "فرمان را بگویید: وصل کن، قطع کن، حالت بازی…")
        }
        if (activity.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) == null) {
            done(null)
            return
        }
        speechCallback = done
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, REQ_SPEECH)
    }

    fun onSpeechResult(resultCode: Int, data: Intent?) {
        val callback = speechCallback ?: return
        speechCallback = null
        if (resultCode != Activity.RESULT_OK) {
            callback(null)
            return
        }
        val results = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
        callback(results?.firstOrNull() ?: "ok")
    }

    fun localeTag(): String = Locale.getDefault().toLanguageTag()
}
