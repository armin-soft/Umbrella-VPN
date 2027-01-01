package ir.umbrella.vpn

import android.Manifest
import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.ClipData
import android.content.ContentValues
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.os.StatFs
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings as AndroidSettings
import android.security.KeyChain
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.hiddify.core.api.v2.hcommon.ResponseCode
import com.hiddify.core.api.v2.hcore.CoreClient
import com.hiddify.core.api.v2.hcore.GrpcCoreClient
import com.hiddify.core.api.v2.hcore.CoreStates
import com.hiddify.core.api.v2.hcore.FetchUrlError
import com.hiddify.core.api.v2.hcore.FetchUrlRequest
import com.hiddify.core.api.v2.hcore.MessageType
import com.hiddify.core.api.v2.hcore.ParseRequest
import com.hiddify.core.api.v2.hcore.StartRequest
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import ir.umbrella.vpn.bg.BoxService
import ir.umbrella.vpn.bg.DefaultNetworkMonitor
import ir.umbrella.vpn.bg.ServiceNotification
import ir.umbrella.vpn.constant.PerAppProxyMode
import ir.umbrella.vpn.constant.ServiceMode
import ir.umbrella.vpn.constant.Status
import ir.umbrella.vpn.utils.GrpcClientProvider
import ir.umbrella.vpn.utils.answer
import ir.umbrella.vpn.utils.answerNow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.Credentials
import okhttp3.Headers.Companion.toHeaders
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.ByteArrayInputStream
import java.io.File
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Proxy
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.util.concurrent.TimeUnit

class MethodHandler(
    private val activity: MainActivity,
) : MethodChannel.MethodCallHandler {
    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private val baseHttpClient = OkHttpClient()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getPlatformInfo" -> result.answerNow(call.method) { buildPlatformInfo() }
            "setupDirectories" -> result.answerNow(call.method) { handleSetupDirectories(call) }
            "ensureVpnPermission" -> scope.launch {
                result.answer(call.method) { activity.ensureVpnAndNotificationPermissions() }
            }
            "startCore" -> scope.launch {
                result.answer(call.method) { handleStartCore(call) }
            }
            "stopCore" -> scope.launch {
                result.answer(call.method) { handleStopCore() }
            }
            "getCoreStatus" -> result.answerNow(call.method) { buildCoreStatus() }
            "moveTaskToBack" -> result.answerNow(call.method) {
                activity.moveTaskToBack(true)
            }
            "parseConfig" -> scope.launch {
                result.answer(call.method) { handleParseConfig(call) }
            }
            "fetchUrlWithCore" -> scope.launch {
                result.answer(call.method) { handleFetchUrlWithCore(call) }
            }
            "getInstalledApps" -> scope.launch {
                result.answer(call.method) { handleGetInstalledApps() }
            }
            "setPerAppProxy" -> result.answerNow(call.method) { handleSetPerAppProxy(call) }
            "setStartOnBoot" -> result.answerNow(call.method) {
                Settings.startOnBoot = call.argument<Boolean>("enabled") ?: false
                true
            }
            "getBatteryOptimizationStatus" -> result.answerNow(call.method) {
                isIgnoringBatteryOptimizations()
            }
            "requestIgnoreBatteryOptimization" -> result.answerNow(call.method) {
                requestIgnoreBatteryOptimization()
            }
            "installApk" -> result.answerNow(call.method) {
                handleInstallApk(call.argument<String>("path") ?: "")
            }
            "openVpnSystemSettings" -> result.answerNow(call.method) {
                activity.startActivity(
                    Intent(AndroidSettings.ACTION_VPN_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                true
            }
            "consumeRecentCrashes" -> result.answerNow(call.method) {
                AppCrashRecorder.consumeRecent(activity)
            }
            "getLanIps" -> result.answerNow(call.method) { getLanIpv4Addresses() }
            "httpRequest" -> scope.launch {
                result.answer(call.method) { handleHttpRequest(call) }
            }
            "startSmsUserConsent" -> scope.launch {
                result.answer(call.method) { activity.startSmsUserConsent() }
            }
            "stopSmsUserConsent" -> result.answerNow(call.method) {
                activity.stopSmsUserConsent()
                true
            }
            "setNotificationsEnabled" -> result.answerNow(call.method) {
                Settings.notificationsEnabled = call.argument<Boolean>("enabled") ?: true
                true
            }
            "updateConnectedNotification" -> result.answerNow(call.method) {
                val title = call.argument<String>("title") ?: ""
                val body = call.argument<String>("body") ?: ""
                val alert = call.argument<Boolean>("alert") ?: false
                ServiceNotification.updateConnectedNotification(title, body, alert)
                true
            }
            "showTrayBalloon" -> result.answerNow(call.method) {
                val title = call.argument<String>("title") ?: ""
                val body = call.argument<String>("body") ?: ""
                val warning = call.argument<Boolean>("warning") ?: false
                if (!warning && title == activity.getString(R.string.status_connected_title)) {
                    ServiceNotification.updateConnectedNotification(title, body, alert = true)
                } else {
                    ServiceNotification.showStandaloneBalloon(activity, title, body, warning)
                }
                true
            }
            "setOccasionIcon" -> result.answerNow(call.method) {
                setOccasionIcon(call.argument<String>("group") ?: "default")
            }
            "showOccasionNotice" -> result.answerNow(call.method) {
                val title = call.argument<String>("title") ?: ""
                val body = call.argument<String>("body") ?: ""
                ServiceNotification.showOccasionNotice(activity, title, body)
                true
            }
            "cancelOccasionNotice" -> result.answerNow(call.method) {
                ServiceNotification.cancelOccasionNotice()
                true
            }
            "showPromoBalloon" -> scope.launch {
                val title = call.argument<String>("title") ?: ""
                val body = call.argument<String>("body") ?: ""
                val actionUrl = call.argument<String>("actionUrl") ?: ""
                val imageBytes = call.argument<ByteArray>("imageBytes")
                result.answer(call.method) {
                    ServiceNotification.showPromoBalloon(activity, title, body, actionUrl, imageBytes)
                    true
                }
            }
            "scanDeviceSecurity" -> scope.launch {
                val quick = call.argument<Boolean>("quick") ?: false
                result.answer(call.method) {
                    UmbrellaSecurityScanner.scan(activity, quick = quick)
                }
            }
            "requestStorageScanAccess" -> result.answerNow(call.method) {
                UmbrellaSecurityScanner.requestStorageScanAccess(activity)
            }
            "startSecurityFileWatcher" -> result.answerNow(call.method) {
                activity.startSecurityFileWatcher()
            }
            "stopSecurityFileWatcher" -> result.answerNow(call.method) {
                activity.stopSecurityFileWatcher()
            }
            "remediateSecurityThreat" -> result.answerNow(call.method) {
                UmbrellaSecurityScanner.remediate(
                    activity = activity,
                    key = call.argument<String>("key") ?: "",
                    remediationKind = call.argument<String>("remediationKind") ?: "",
                    packageName = call.argument<String>("packageName") ?: "",
                    path = call.argument<String>("path") ?: "",
                )
            }
            "closeConflictingVpns" -> scope.launch {
                result.answer(call.method) {
                    UmbrellaSecurityScanner.closeConflictingVpns(activity)
                }
            }
            "openExternalUrl" -> result.answerNow(call.method) {
                handleOpenExternalUrl(
                    url = call.argument<String>("url") ?: "",
                    title = call.argument<String>("title") ?: "",
                    body = call.argument<String>("body") ?: "",
                )
            }
            "foregroundProcess" -> result.answerNow(call.method) {
                handleForegroundProcess()
            }
            "resolveAppLabels" -> result.answerNow(call.method) {
                handleResolveAppLabels(
                    call.argument<List<String>>("packages").orEmpty(),
                )
            }
            "networkState" -> result.answerNow(call.method) {
                handleNetworkState()
            }
            "hotReloadConfig" -> scope.launch {
                result.answer(call.method) {
                    handleHotReloadConfig(
                        configPath = call.argument<String>("configPath") ?: "",
                        profileName = call.argument<String>("profileName") ?: "Umbrella VPN",
                    )
                }
            }
            "syncBackgroundSecurityAuth" -> result.answerNow(call.method) {
                Settings.bgGatewayBase = call.argument<String>("gatewayBase") ?: ""
                Settings.bgAuthToken = call.argument<String>("token") ?: ""
                Settings.bgDeviceId = call.argument<String>("deviceId") ?: ""
                Settings.bgAppVersion = call.argument<String>("appVersion") ?: ""
                ir.umbrella.vpn.bg.UmbrellaBackgroundMonitor.initialize(activity.applicationContext)
                true
            }
            "syncSecurityAllowlist" -> result.answerNow(call.method) {
                Settings.securityAllowlistJson =
                    call.argument<String>("entriesJson") ?: "[]"
                true
            }
            "consumePendingBackgroundSecurityEvents" -> result.answerNow(call.method) {
                ir.umbrella.vpn.bg.UmbrellaBackgroundMonitor.consumePendingEvents()
            }
            "isHttpsCaTrusted" -> scope.launch {
                result.answer(call.method) {
                    handleIsHttpsCaTrusted(call.argument<String>("sha256Hex") ?: "")
                }
            }
            "installHttpsCa" -> scope.launch {
                result.answer(call.method) {
                    handleInstallHttpsCa(
                        certPath = call.argument<String>("certPath") ?: "",
                        certPem = call.argument<String>("certPem") ?: "",
                    )
                }
            }
            "openCertificateSettings" -> result.answerNow(call.method) {
                handleOpenCertificateSettings()
            }
            "updateConnectWidget" -> result.answerNow(call.method) {
                FeatureNative.updateConnectWidget(
                    activity,
                    call.argument<Boolean>("connected") ?: false,
                )
            }
            "publishQuickShortcuts" -> result.answerNow(call.method) {
                FeatureNative.publishQuickShortcuts(activity)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleForegroundProcess(): String {
        return runCatching {
            val manager = activity.getSystemService(Context.USAGE_STATS_SERVICE)
                as? UsageStatsManager ?: return ""
            val now = System.currentTimeMillis()
            val events = manager.queryEvents(now - 120_000, now)
            val event = UsageEvents.Event()
            var foreground = ""
            var latest = 0L
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                if ((event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND ||
                        event.eventType == UsageEvents.Event.ACTIVITY_RESUMED) &&
                    event.timeStamp >= latest &&
                    !event.packageName.isNullOrEmpty()
                ) {
                    latest = event.timeStamp
                    foreground = event.packageName
                }
            }
            if (foreground.isEmpty() || now - latest > 120_000) "" else foreground
        }.getOrDefault("")
    }

    private fun hasInstallPackagesManifestPermission(): Boolean {
        return runCatching {
            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                activity.packageManager.getPackageInfo(
                    activity.packageName,
                    PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                activity.packageManager.getPackageInfo(
                    activity.packageName,
                    PackageManager.GET_PERMISSIONS,
                )
            }
            pkgInfo.requestedPermissions?.contains(Manifest.permission.REQUEST_INSTALL_PACKAGES) == true
        }.getOrDefault(false)
    }

    private fun buildPlatformInfo(): Map<String, Any> {
        val hasPerm = hasInstallPackagesManifestPermission()
        val canInstall = if (!hasPerm) {
            false
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activity.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
        val notifGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
        val deviceName = runCatching {
            AndroidSettings.Global.getString(
                activity.contentResolver,
                AndroidSettings.Global.DEVICE_NAME,
            )?.takeIf { it.isNotBlank() }
        }.getOrNull() ?: "${Build.MANUFACTURER} ${Build.MODEL}"

        val memInfo = ActivityManager.MemoryInfo()
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        am?.getMemoryInfo(memInfo)
        val ramTotalMb = (memInfo.totalMem / (1024L * 1024L)).toInt().coerceAtLeast(0)
        val ramUsedMb = ((memInfo.totalMem - memInfo.availMem).coerceAtLeast(0L) / (1024L * 1024L)).toInt()
        val ramLoadPercent = if (ramTotalMb > 0) ((ramUsedMb * 100) / ramTotalMb).coerceIn(0, 100) else 0

        val stat = StatFs(Environment.getDataDirectory().path)
        val diskTotalMb = (stat.totalBytes / (1024L * 1024L)).toInt().coerceAtLeast(0)
        val diskFreeMb = (stat.availableBytes / (1024L * 1024L)).toInt().coerceAtLeast(0)

        val batteryIntent = activity.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val batteryPercent = if (level >= 0 && scale > 0) ((level * 100) / scale).coerceIn(0, 100) else -1
        val plugged = batteryIntent?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        val powerPlugged = plugged != 0
        val powerMgr = activity.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val isPowerSaveMode = powerMgr?.isPowerSaveMode ?: false
        val uptimeSeconds = (SystemClock.elapsedRealtime() / 1000L).toInt().coerceAtLeast(0)

        val tvInfo = activity.televisionInfo()
        return mapOf(
            "platform" to "Android",
            "deviceName" to deviceName,
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "osVersion" to Build.VERSION.RELEASE,
            "sdkInt" to Build.VERSION.SDK_INT,
            "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a"),
            "ramTotalMb" to ramTotalMb,
            "ramUsedMb" to ramUsedMb,
            "ramLoadPercent" to ramLoadPercent,
            "diskTotalMb" to diskTotalMb,
            "diskFreeMb" to diskFreeMb,
            "batteryPercent" to batteryPercent,
            "powerPlugged" to powerPlugged,
            "isPowerSaveMode" to isPowerSaveMode,
            "uptimeSeconds" to uptimeSeconds,
            "batteryOptimized" to !isIgnoringBatteryOptimizations(),
            "canRequestInstallPackages" to canInstall,
            "notificationGranted" to notifGranted,
            "startOnBoot" to Settings.startOnBoot,
            "perAppProxyMode" to Settings.perAppProxyMode,
            "perAppIncludePackages" to Settings.perAppIncludePackages,
            "perAppExcludePackages" to Settings.perAppExcludePackages,
            "isTelevision" to (tvInfo["isTelevision"] ?: false),
            "hasLeanback" to (tvInfo["hasLeanback"] ?: false),
            "uiModeType" to (tvInfo["uiModeType"] ?: 0),
            "navigationDpad" to (tvInfo["navigationDpad"] ?: false),
            "hasTouchscreen" to (tvInfo["hasTouchscreen"] ?: true),
            "baseDir" to Settings.baseDir,
            "workingDir" to Settings.workingDir,
            "tempDir" to Settings.tempDir,
        )
    }

    private fun handleSetupDirectories(call: MethodCall): Map<String, Any> {
        call.argument<String>("baseDir")?.takeIf { it.isNotBlank() }?.let {
            File(it).mkdirs()
            Settings.baseDir = it
        }
        call.argument<String>("workingDir")?.takeIf { it.isNotBlank() }?.let {
            File(it).mkdirs()
            Settings.workingDir = it
        }
        call.argument<String>("tempDir")?.takeIf { it.isNotBlank() }?.let {
            File(it).mkdirs()
            Settings.tempDir = it
        }
        call.argument<Int>("grpcServicePort")?.takeIf { it in 1024..65535 }?.let {
            Settings.grpcServicePort = it
        }
        call.argument<Int>("grpcUtilityPort")?.takeIf { it in 1024..65535 }?.let {
            Settings.grpcUtilityPort = it
        }
        call.argument<Boolean>("debug")?.let {
            Settings.debugMode = it
        }
        return mapOf(
            "baseDir" to Settings.baseDir,
            "workingDir" to Settings.workingDir,
            "tempDir" to Settings.tempDir,
            "grpcServicePort" to Settings.grpcServicePort,
            "grpcUtilityPort" to Settings.grpcUtilityPort,
        )
    }

    private suspend fun awaitServiceStopped(maxWaitMs: Long = 10_000L): Boolean {
        val steps = (maxWaitMs / 50L).toInt().coerceAtLeast(1)
        for (i in 0 until steps) {
            if ((activity.serviceStatus()) == Status.Stopped) {
                return true
            }
            delay(50)
        }
        return (activity.serviceStatus()) == Status.Stopped
    }

    private suspend fun handleStartCore(call: MethodCall): Map<String, Any> {
        val configPath = call.argument<String>("configPath") ?: error("missing configPath")
        val settingsJson = call.argument<String>("settingsJson") ?: ""
        val profileName = call.argument<String>("profileName") ?: "فیلترشکن آمبرلا"
        val modeChanged = Settings.enforceTunOnly()
        val normalizedMode = ServiceMode.VPN
        val enableRawConfig = call.argument<Boolean>("enableRawConfig") ?: false

        val currentStatus = activity.serviceStatus()
        if (currentStatus != Status.Stopped && !handleStopCore()) {
            return mapOf(
                "ok" to false,
                "error" to "stop_timeout",
                "message" to "توقف اتصال قبلی بیش از اندازه طول کشید؛ دوباره تلاش کنید.",
            )
        }

        runCatching { UmbrellaSecurityScanner.closeConflictingVpns(activity) }
        val granted = activity.ensureVpnAndNotificationPermissions()
        if (!granted) {
            val blockedByOther = UmbrellaSecurityScanner.hasActiveOtherVpnTransport(activity)
            return mapOf(
                "ok" to false,
                "error" to "vpn_permission_denied",
                "message" to if (blockedByOther) {
                    "فیلترشکن دیگر یا وی پی ان همیشه روشن سیستم اجازه جایگزینی تونل را نداد؛ در تنظیمات گوشی بخش وی پی ان همیشه روشن را غیرفعال کنید."
                } else {
                    "مجوز ایجاد تونل وی پی ان در اندروید تایید نشد."
                },
            )
        }
        ServiceNotification.resetSessionState()
        ServiceNotification.cancelStandaloneBalloon()
        val previousStartError = activity.serviceLastError()
        Settings.activeConfigPath = configPath
        Settings.activeSettingsJson = settingsJson
        Settings.activeProfileName = profileName
        Settings.activeEnableRawConfig = enableRawConfig

        if (!activity.serviceBinderConnected()) {
            withContext(Dispatchers.Main) {
                activity.reconnectServiceObserver(force = true)
            }
            for (i in 0 until 80) {
                if (activity.serviceBinderConnected()) break
                delay(25)
            }
        }

        withContext(Dispatchers.Main) {
            BoxService.start(activity, startCore = true)
        }

        var entered = false
        for (i in 0 until 120) {
            val statusNow = activity.serviceStatus()
            if (statusNow != Status.Stopped) {
                entered = true
                break
            }
            val currentError = activity.serviceLastError()
            if (currentError != null && currentError != previousStartError) {
                break
            }
            delay(25)
        }

        if (!entered) {
            val detail = activity.serviceLastError()?.takeIf { it.isNotBlank() }
                ?: "سرویس هسته اندروید آماده اجرا نشد."
            return mapOf(
                "ok" to false,
                "error" to if (activity.serviceLastError() != null) "start_failed" else "service_start_timeout",
                "message" to detail,
            )
        }

        withContext(Dispatchers.Main) {
            activity.reconnectServiceObserver(force = modeChanged)
        }

        return mapOf(
            "ok" to true,
            "grpcPort" to Settings.grpcServicePort,
            "serviceMode" to normalizedMode,
        )
    }

    private suspend fun handleStopCore(): Boolean {
        val current = activity.serviceStatus()
        if (current == Status.Stopped) return true

        if (current != Status.Stopping) {
            withContext(Dispatchers.Main) {
                BoxService.stop(activity)
            }
        }
        return awaitServiceStopped(10_000L)
    }

    private fun buildCoreStatus(): Map<String, Any> {
        val status = activity.serviceStatus()
        val err = activity.serviceLastError()
        return buildMap {
            put("status", status.name)
            put("active", status == Status.Started)
            put("starting", status == Status.Starting)
            put("stopping", status == Status.Stopping)
            put("serviceMode", ServiceMode.VPN)
            put("grpcServicePort", Settings.grpcServicePort)
            put("grpcUtilityPort", Settings.grpcUtilityPort)
            if (!err.isNullOrBlank()) {
                put("lastError", err)
            }
        }
    }

    private suspend fun ensureUtilityPortReady(): Int {
        when (activity.serviceStatus()) {
            Status.Started, Status.Starting -> return Settings.grpcServicePort
            Status.Stopping -> awaitServiceStopped(5_000L)
            Status.Stopped -> Unit
        }
        return BoxService.ensureUtilityCore()
    }

    private suspend fun handleParseConfig(call: MethodCall): Map<String, Any> {
        val content = call.argument<String>("content") ?: ""
        val configPath = call.argument<String>("configPath") ?: ""
        val tempPath = call.argument<String>("tempPath") ?: Settings.tempDir
        val debug = call.argument<Boolean>("debug") ?: Settings.debugMode

        val port = ensureUtilityPortReady()
        val client = GrpcCoreClient(GrpcClientProvider.coreGrpcClient(port, callTimeoutSeconds = 30L))
        val resp = client.Parse().execute(
            ParseRequest(
                content = content,
                config_path = configPath,
                temp_path = tempPath,
                debug = debug,
            ),
        )
        return mapOf(
            "ok" to (resp.response_code == ResponseCode.OK),
            "responseCode" to resp.response_code.name,
            "content" to resp.content,
            "message" to resp.message,
        )
    }

    private suspend fun handleFetchUrlWithCore(call: MethodCall): Map<String, Any> {
        val url = call.argument<String>("url") ?: error("missing url")
        val userAgent = call.argument<String>("userAgent") ?: ""
        val timeoutMs = call.argument<Int>("timeoutMs") ?: 15000

        val port = ensureUtilityPortReady()
        val timeoutSeconds = ((timeoutMs / 1000L) + 10L).coerceAtLeast(20L)
        val client = GrpcCoreClient(GrpcClientProvider.coreGrpcClient(port, callTimeoutSeconds = timeoutSeconds))
        val resp = client.FetchUrl().execute(
            FetchUrlRequest(
                url = url,
                user_agent = userAgent,
                timeout_ms = timeoutMs,
            ),
        )

        val headersMap = linkedMapOf<String, String>()
        for (h in resp.headers) {
            val k = h.name.lowercase()
            headersMap[k] = headersMap[k]?.let { "$it, ${h.value_}" } ?: h.value_
        }
        return mapOf(
            "ok" to (resp.error == FetchUrlError.FETCH_URL_ERROR_NONE && resp.status_code > 0),
            "statusCode" to resp.status_code,
            "headers" to headersMap,
            "bodyBytes" to resp.body.toByteArray(),
            "error" to resp.error.name,
            "errorDetail" to resp.error_detail,
        )
    }

    @SuppressLint("QueryPermissionsNeeded")
    private fun handleGetInstalledApps(): List<Map<String, Any>> {
        val pm = activity.packageManager
        val selfPkg = activity.packageName
        val apps = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            pm.getInstalledApplications(PackageManager.GET_META_DATA)
        }
        return apps
            .asSequence()
            .filter { it.packageName != selfPkg }
            .filter { pm.getLaunchIntentForPackage(it.packageName) != null || (it.flags and ApplicationInfo.FLAG_SYSTEM) == 0 }
            .map { info ->
                val label = runCatching { pm.getApplicationLabel(info).toString() }.getOrDefault(info.packageName)
                mapOf(
                    "packageName" to info.packageName,
                    "name" to label,
                    "isSystem" to ((info.flags and ApplicationInfo.FLAG_SYSTEM) != 0),
                )
            }
            .sortedWith(compareBy<Map<String, Any>> { it["isSystem"] as Boolean }.thenBy { (it["name"] as String).lowercase() })
            .toList()
    }

    private fun handleSetPerAppProxy(call: MethodCall): Boolean {
        val mode = call.argument<String>("mode") ?: PerAppProxyMode.OFF
        val normalized = when (mode) {
            PerAppProxyMode.INCLUDE -> PerAppProxyMode.INCLUDE
            PerAppProxyMode.EXCLUDE -> PerAppProxyMode.EXCLUDE
            else -> PerAppProxyMode.OFF
        }
        Settings.perAppProxyMode = normalized
        call.argument<List<String>>("includePackages")?.let { Settings.perAppIncludePackages = it }
        call.argument<List<String>>("excludePackages")?.let { Settings.perAppExcludePackages = it }
        return true
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return UmbrellaApplication.powerManager.isIgnoringBatteryOptimizations(activity.packageName)
    }

    @SuppressLint("BatteryLife")
    private fun requestIgnoreBatteryOptimization(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        if (UmbrellaApplication.powerManager.isIgnoringBatteryOptimizations(activity.packageName)) {
            return true
        }
        val intent = Intent(AndroidSettings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
            data = Uri.parse("package:${activity.packageName}")
        }
        return runCatching {
            activity.startActivity(intent)
            true
        }.getOrDefault(false)
    }

    private fun extractSigningDigests(pkgInfo: PackageInfo?): Set<String> {
        if (pkgInfo == null) return emptySet()
        val sigBytes: List<ByteArray> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val info = pkgInfo.signingInfo ?: return emptySet()
            val signers = if (info.hasMultipleSigners()) {
                info.apkContentsSigners
            } else {
                info.signingCertificateHistory
            }
            signers?.map { it.toByteArray() }.orEmpty()
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.signatures?.map { it.toByteArray() }.orEmpty()
        }
        if (sigBytes.isEmpty()) return emptySet()
        return sigBytes.mapNotNull { bytes ->
            runCatching {
                MessageDigest.getInstance("SHA-256")
                    .digest(bytes)
                    .joinToString("") { "%02x".format(it) }
            }.getOrNull()
        }.toSet()
    }

    private fun readArchiveInfo(path: String): PackageInfo? {
        val pm = activity.packageManager
        val basic = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageArchiveInfo(path, PackageManager.PackageInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(path, 0)
            }
        }.getOrNull() ?: return null

        val withSigs = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageArchiveInfo(
                    path,
                    PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong()),
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNATURES)
            }
        }.getOrNull()
        return withSigs ?: basic
    }

    private fun readInstalledSigningDigests(): Set<String> {
        return runCatching {
            val pm = activity.packageManager
            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(
                    activity.packageName,
                    PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong()),
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(activity.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(activity.packageName, PackageManager.GET_SIGNATURES)
            }
            extractSigningDigests(pkgInfo)
        }.getOrDefault(emptySet())
    }

    private fun handleInstallApk(path: String): Map<String, Any> {
        val file = File(path)
        if (!file.exists() || !file.isFile || file.length() <= 0L) {
            return mapOf("ok" to false, "reason" to "file_not_found")
        }
        if (!hasInstallPackagesManifestPermission()) {
            return mapOf("ok" to false, "reason" to "install_permission_not_declared")
        }

        val archiveInfo = readArchiveInfo(file.absolutePath)
        if (archiveInfo == null) {
            runCatching { file.delete() }
            return mapOf("ok" to false, "reason" to "invalid_apk_archive")
        }
        if (archiveInfo.packageName != activity.packageName) {
            return mapOf("ok" to false, "reason" to "package_mismatch")
        }

        val archiveDigests = extractSigningDigests(archiveInfo)
        val installedDigests = readInstalledSigningDigests()
        if (archiveDigests.isEmpty() ||
            installedDigests.isEmpty() ||
            archiveDigests.intersect(installedDigests).isEmpty()
        ) {
            return mapOf("ok" to false, "reason" to "signature_mismatch")
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !activity.packageManager.canRequestPackageInstalls()
        ) {
            val permIntent = Intent(AndroidSettings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                data = Uri.parse("package:${activity.packageName}")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            runCatching { activity.startActivity(permIntent) }
            return mapOf("ok" to false, "reason" to "install_permission_required")
        }

        val uri = runCatching {
            FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.updates",
                file,
            )
        }.getOrNull() ?: return mapOf("ok" to false, "reason" to "file_provider_error")

        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            clipData = ClipData.newRawUri("apk", uri)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
            putExtra(Intent.EXTRA_RETURN_RESULT, true)
        }
        val launched = runCatching {
            if (installIntent.resolveActivity(activity.packageManager) != null) {
                activity.startActivity(installIntent)
                true
            } else {
                @Suppress("DEPRECATION")
                val fallback = Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                    data = uri
                    clipData = ClipData.newRawUri("apk", uri)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
                    putExtra(Intent.EXTRA_RETURN_RESULT, true)
                }
                if (fallback.resolveActivity(activity.packageManager) != null) {
                    activity.startActivity(fallback)
                    true
                } else {
                    false
                }
            }
        }.getOrDefault(false)
        if (!launched) {
            return mapOf("ok" to false, "reason" to "install_launch_failed")
        }
        return mapOf("ok" to true)
    }

    private fun getLanIpv4Addresses(): List<String> {
        val out = mutableListOf<String>()
        runCatching {
            val ifaces = NetworkInterface.getNetworkInterfaces() ?: return@runCatching
            for (iface in ifaces) {
                if (!iface.isUp || iface.isLoopback || iface.isVirtual) continue
                val ifaceName = (iface.name ?: "").lowercase()
                if (ifaceName.startsWith("tun") ||
                    ifaceName.startsWith("tap") ||
                    ifaceName.startsWith("wg") ||
                    ifaceName.startsWith("ppp") ||
                    ifaceName.contains("vpn")
                ) {
                    continue
                }
                for (addr in iface.inetAddresses) {
                    if (!addr.isLoopbackAddress && addr is Inet4Address) {
                        val host = addr.hostAddress ?: continue
                        if (host == "172.19.0.1" || host == "172.19.0.2") continue
                        out.add(host)
                    }
                }
            }
        }
        return out.distinct()
    }

    private fun handleHttpRequest(call: MethodCall): Map<String, Any> {
        val method = (call.argument<String>("method") ?: "GET").uppercase()
        val url = call.argument<String>("url") ?: error("missing url")
        val headers = call.argument<Map<String, String>>("headers").orEmpty()
        val bodyBytes = call.argument<ByteArray>("bodyBytes")
        val timeoutMs = (call.argument<Int>("timeoutMs") ?: 15000)
            .toLong().coerceIn(1000L, 120000L)
        val proxyHost = call.argument<String>("proxyHost")
        val proxyPort = call.argument<Int>("proxyPort") ?: 0
        val proxyUser = call.argument<String>("proxyUser")
        val proxyPassword = call.argument<String>("proxyPassword")
        val followRedirects = call.argument<Boolean>("followRedirects") ?: true

        val builder = baseHttpClient.newBuilder()
            .connectTimeout(timeoutMs, TimeUnit.MILLISECONDS)
            .readTimeout(timeoutMs, TimeUnit.MILLISECONDS)
            .writeTimeout(timeoutMs, TimeUnit.MILLISECONDS)
            .followRedirects(followRedirects)
            .followSslRedirects(false)

        if (!proxyHost.isNullOrBlank() && proxyPort in 1..65535) {
            builder.proxy(Proxy(Proxy.Type.HTTP, InetSocketAddress(proxyHost, proxyPort)))
            if (!proxyUser.isNullOrEmpty() && !proxyPassword.isNullOrEmpty()) {
                builder.proxyAuthenticator { _, response ->
                    if (response.request.header("Proxy-Authorization") != null) {
                        return@proxyAuthenticator null
                    }
                    response.request.newBuilder()
                        .header("Proxy-Authorization", Credentials.basic(proxyUser, proxyPassword))
                        .build()
                }
            }
        }

        val reqBody = when (method) {
            "GET", "HEAD", "DELETE" -> null
            else -> (bodyBytes ?: ByteArray(0)).toRequestBody(
                headers.entries.firstOrNull { it.key.equals("content-type", ignoreCase = true) }
                    ?.value
                    ?.toMediaTypeOrNull(),
            )
        }

        val req = Request.Builder()
            .url(url)
            .headers(headers.toHeaders())
            .method(method, reqBody)
            .build()

        return builder.build().newCall(req).execute().use { resp ->
            val respHeaders = linkedMapOf<String, String>()
            for (i in 0 until resp.headers.size) {
                val name = resp.headers.name(i).lowercase()
                val value = resp.headers.value(i)
                respHeaders[name] = respHeaders[name]?.let { "$it, $value" } ?: value
            }
            val maxBodyBytes = 16 * 1024 * 1024
            val respBytes = resp.body?.let { body ->
                val source = body.source()
                val buffer = okio.Buffer()
                var total = 0L
                while (true) {
                    val read = source.read(buffer, 64L * 1024L)
                    if (read == -1L) break
                    total += read
                    if (total > maxBodyBytes) {
                        error("response_too_large")
                    }
                }
                buffer.readByteArray()
            } ?: ByteArray(0)

            mapOf(
                "statusCode" to resp.code,
                "headers" to respHeaders,
                "bodyBytes" to respBytes,
            )
        }
    }

    private fun handleOpenExternalUrl(url: String, title: String, body: String): Boolean {
        val trimmed = url.trim()
        val parsed = runCatching { Uri.parse(trimmed) }.getOrNull() ?: return false
        val scheme = (parsed.scheme ?: "").lowercase()
        if (scheme != "http" && scheme != "https") {
            return false
        }
        if (title.isNotBlank()) {
            runCatching {
                ServiceNotification.showBlockedUrlBalloon(activity, trimmed, title, body)
            }
        }
        val launched = runCatching {
            val viewIntent = Intent(Intent.ACTION_VIEW, parsed).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(viewIntent)
            true
        }.getOrDefault(false)
        return launched || title.isNotBlank()
    }

    private fun handleResolveAppLabels(packages: List<String>): Map<String, String> {
        if (packages.isEmpty()) return emptyMap()
        val pm = activity.packageManager
        val selfPkg = activity.packageName
        val out = linkedMapOf<String, String>()
        for (raw in packages) {
            val pkg = raw.trim()
            val basePkg = pkg.substringBefore(':').trim()
            if (basePkg.isEmpty() || basePkg == selfPkg || basePkg.all { it.isDigit() }) continue
            var ignoredSystem = false
            val label = runCatching {
                val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pm.getApplicationInfo(basePkg, PackageManager.ApplicationInfoFlags.of(0L))
                } else {
                    @Suppress("DEPRECATION")
                    pm.getApplicationInfo(basePkg, 0)
                }
                val isSystemApp = (info.flags and (
                    ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
                )) != 0
                val hasLauncher = pm.getLaunchIntentForPackage(basePkg) != null ||
                    pm.getLeanbackLaunchIntentForPackage(basePkg) != null
                if (isSystemApp && !hasLauncher) {
                    ignoredSystem = true
                    "__UMBRELLA_IGNORE_PROCESS__"
                } else {
                    pm.getApplicationLabel(info)?.toString()?.trim().orEmpty()
                }
            }.getOrNull()
            if (ignoredSystem) {
                out[pkg] = "__UMBRELLA_IGNORE_PROCESS__"
                if (basePkg != pkg) {
                    out[basePkg] = "__UMBRELLA_IGNORE_PROCESS__"
                }
            } else if (!label.isNullOrEmpty() && !label.equals(basePkg, ignoreCase = false)) {
                out[pkg] = label
                if (basePkg != pkg) {
                    out[basePkg] = label
                }
            }
        }
        return out
    }

    private fun handleNetworkState(): Map<String, Any> {
        val underlying = DefaultNetworkMonitor.defaultNetwork
        if (underlying != null) {
            val (online, fp) = DefaultNetworkMonitor.describeNetwork(underlying)
            if (online) {
                return mapOf("online" to true, "fingerprint" to fp)
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val cm = UmbrellaApplication.connectivity
            for (net in cm.allNetworks) {
                val (online, fp) = DefaultNetworkMonitor.describeNetwork(net)
                if (online) {
                    return mapOf("online" to true, "fingerprint" to fp)
                }
            }
        }
        return mapOf("online" to false, "fingerprint" to "offline")
    }

    private suspend fun handleHotReloadConfig(
        configPath: String,
        profileName: String,
    ): Map<String, Any> {
        if (configPath.isBlank() || !File(configPath).exists()) {
            return mapOf("ok" to false, "message" to "missing configPath")
        }
        var statusNow = activity.serviceStatus()
        if (statusNow == Status.Starting) {
            for (i in 0 until 100) {
                delay(50)
                statusNow = activity.serviceStatus()
                if (statusNow != Status.Starting) break
            }
        }
        if (statusNow != Status.Started) {
            return mapOf("ok" to false, "message" to "service not started")
        }
        return runCatching {
            val client = GrpcCoreClient(GrpcClientProvider.coreGrpcClient(
                port = Settings.grpcServicePort,
                callTimeoutSeconds = 20L,
            ))
            val resp = client.HotReload().execute(
                StartRequest(
                    config_path = configPath,
                    config_name = profileName,
                    enable_raw_config = true,
                ),
            )
            val ok = resp.core_state != CoreStates.STOPPED &&
                (resp.message_type == MessageType.EMPTY || resp.message.isBlank())
            mapOf("ok" to ok, "message" to resp.message)
        }.getOrElse { err ->
            mapOf("ok" to false, "message" to (err.message ?: err.toString()))
        }
    }

    private fun handleIsHttpsCaTrusted(sha256Hex: String): Boolean {
        val target = sha256Hex.trim().lowercase()
        if (target.length != 64) return false
        return runCatching {
            val ks = KeyStore.getInstance("AndroidCAStore")
            ks.load(null, null)
            val md = MessageDigest.getInstance("SHA-256")
            val aliases = ks.aliases()
            while (aliases.hasMoreElements()) {
                val alias = aliases.nextElement()
                val cert = ks.getCertificate(alias) ?: continue
                val digest = md.digest(cert.encoded)
                    .joinToString("") { "%02x".format(it) }
                if (digest == target) {
                    return@runCatching true
                }
            }
            false
        }.getOrDefault(false)
    }

    private fun decodeCertificateDer(certPath: String, certPem: String): ByteArray? {
        val rawBytes = when {
            certPem.isNotBlank() -> certPem.toByteArray(Charsets.UTF_8)
            certPath.isNotBlank() && File(certPath).exists() -> File(certPath).readBytes()
            else -> return null
        }
        return runCatching {
            val cf = CertificateFactory.getInstance("X.509")
            val cert = cf.generateCertificate(ByteArrayInputStream(rawBytes))
            cert.encoded
        }.getOrNull()
    }

    private fun exportCaToDownloads(derBytes: ByteArray): Boolean {
        val fileName = "Umbrella-HTTPS-CA.crt"
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val resolver = activity.contentResolver
                runCatching {
                    resolver.delete(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        "${MediaStore.Downloads.DISPLAY_NAME} = ?",
                        arrayOf(fileName),
                    )
                }
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                    put(MediaStore.Downloads.MIME_TYPE, "application/x-x509-ca-cert")
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: return@runCatching false
                val stream = resolver.openOutputStream(uri)
                if (stream == null) {
                    runCatching { resolver.delete(uri, null, null) }
                    return@runCatching false
                }
                val wrote = runCatching {
                    stream.use { out ->
                        out.write(derBytes)
                        out.flush()
                    }
                    true
                }.getOrElse {
                    runCatching { resolver.delete(uri, null, null) }
                    false
                }
                if (!wrote) {
                    return@runCatching false
                }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                true
            } else {
                @Suppress("DEPRECATION")
                val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                dir.mkdirs()
                File(dir, fileName).writeBytes(derBytes)
                true
            }
        }.getOrDefault(false)
    }

    private fun handleInstallHttpsCa(certPath: String, certPem: String): Map<String, Any> {
        val derBytes = decodeCertificateDer(certPath, certPem)
            ?: return mapOf(
                "ok" to false,
                "needsManualConfirm" to true,
                "savedToDownloads" to false,
                "message" to "فایل گواهی محلی یافت نشد یا معتبر نبود.",
            )

        val saved = exportCaToDownloads(derBytes)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            val launchedKeyChain = runCatching {
                @Suppress("DEPRECATION")
                val intent = KeyChain.createInstallIntent().apply {
                    putExtra(KeyChain.EXTRA_CERTIFICATE, derBytes)
                    putExtra(KeyChain.EXTRA_NAME, "Umbrella Local HTTPS Filter CA")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                activity.startActivity(intent)
                true
            }.getOrDefault(false)
            if (launchedKeyChain) {
                return mapOf(
                    "ok" to true,
                    "needsManualConfirm" to true,
                    "savedToDownloads" to saved,
                    "message" to "پنجره نصب گواهی اندروید باز شد؛ نام دلخواه بدهید و تایید کنید.",
                )
            }
        }

        val openedSettings = handleOpenCertificateSettings()
        return mapOf(
            "ok" to (saved || openedSettings),
            "needsManualConfirm" to true,
            "savedToDownloads" to saved,
            "message" to if (saved) {
                "فایل گواهی در پوشه Downloads (به نام Umbrella-HTTPS-CA.crt) ذخیره شد؛ در تنظیمات امنیت گوشی از بخش Install a certificate -> CA certificate آن را نصب کنید."
            } else {
                "تنظیمات امنیت گوشی برای نصب گواهی امنیتی باز شد."
            },
        )
    }

    private fun handleOpenCertificateSettings(): Boolean {
        val candidates = listOf(
            Intent("android.app.action.SECURITY_SETTINGS"),
            Intent(AndroidSettings.ACTION_SECURITY_SETTINGS),
        )
        for (intent in candidates) {
            val launched = runCatching {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(intent)
                true
            }.getOrDefault(false)
            if (launched) return true
        }
        return false
    }

    fun destroy() {
        runCatching { scope.cancel() }
        runCatching { baseHttpClient.dispatcher.executorService.shutdown() }
        runCatching { baseHttpClient.connectionPool.evictAll() }
    }

    private fun setOccasionIcon(group: String): Boolean {
        val aliases = listOf(
            "default" to "LauncherDefault",
            "festive" to "LauncherFestive",
            "mourning" to "LauncherMourning",
            "national" to "LauncherNational",
            "winter" to "LauncherWinter",
            "nature" to "LauncherNature",
            "ramadan" to "LauncherRamadan",
        )
        val target = aliases.firstOrNull { it.first == group }?.second ?: "LauncherDefault"
        val pm = activity.packageManager
        val pkg = activity.packageName
        pm.setComponentEnabledSetting(
            ComponentName(pkg, "$pkg.$target"),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        for ((_, name) in aliases) {
            if (name != target) {
                pm.setComponentEnabledSetting(
                    ComponentName(pkg, "$pkg.$name"),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
        }
        return true
    }
}
