package ir.umbrella.vpn.bg

import android.content.Intent
import android.content.pm.PackageManager.NameNotFoundException
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import com.hiddify.core.DNSModeDisabled
import com.hiddify.core.Notification
import com.hiddify.core.TunOptions
import ir.umbrella.vpn.Settings
import ir.umbrella.vpn.UmbrellaApplication
import ir.umbrella.vpn.constant.PerAppProxyMode
import ir.umbrella.vpn.ktx.toIpPrefix

class VPNService : VpnService(), PlatformInterfaceWrapper {
    override fun onTaskRemoved(rootIntent: android.content.Intent?) {
    }

    companion object {
        private const val TAG = "UmbrellaVPNService"
    }

    private val service = BoxService(this, this)
    var systemProxyAvailable = false
    var systemProxyEnabled = false

    override fun onCreate() {
        UmbrellaApplication.initialize(this)
        Settings.enforceTunOnly()
        super.onCreate()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int =
        service.onStartCommand(intent)

    override fun onBind(intent: Intent): IBinder {
        val binder = super.onBind(intent)
        if (binder != null && intent.action == SERVICE_INTERFACE) {
            return binder
        }
        return service.onBind(intent)
    }

    override fun onDestroy() {
        service.onDestroy()
        super.onDestroy()
    }

    override fun onRevoke() {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            service.onRevoke()
        } else {
            Handler(Looper.getMainLooper()).post {
                service.onRevoke()
            }
        }
    }

    override fun autoDetectInterfaceControl(fd: Int) {
        protect(fd)
    }

    override fun openTun(options: TunOptions): Int {
        var hasPermission = false
        for (i in 0 until 20) {
            if (prepare(this) == null) {
                hasPermission = true
                break
            }
            Thread.sleep(100)
        }
        if (!hasPermission) error("missing vpn permission")

        val builder = Builder()
            .setSession("فیلترشکن آمبرلا")
            .setMtu(options.mtu)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        val hasInet4 = options.inet4Address.isNotEmpty()
        for (address in options.inet4Address) {
            builder.addAddress(address.address, address.prefix)
        }

        val hasInet6 = options.inet6Address.isNotEmpty()
        for (address in options.inet6Address) {
            builder.addAddress(address.address, address.prefix)
        }

        if (options.autoRoute) {
            if (options.dnsMode != DNSModeDisabled) {
                options.dnsServerAddress.forEach { builder.addDnsServer(it) }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                if (options.inet4RouteAddress.isNotEmpty()) {
                    options.inet4RouteAddress.forEach { builder.addRoute(it.toIpPrefix()) }
                } else if (hasInet4) {
                    builder.addRoute("0.0.0.0", 0)
                }

                if (options.inet6RouteAddress.isNotEmpty()) {
                    options.inet6RouteAddress.forEach { builder.addRoute(it.toIpPrefix()) }
                } else if (hasInet6) {
                    builder.addRoute("::", 0)
                }

                options.inet4RouteExcludeAddress.forEach {
                    builder.excludeRoute(it.toIpPrefix())
                }
                options.inet6RouteExcludeAddress.forEach {
                    builder.excludeRoute(it.toIpPrefix())
                }
            } else {
                for (address in options.inet4RouteRange) {
                    builder.addRoute(address.address, address.prefix)
                }
                for (address in options.inet6RouteRange) {
                    builder.addRoute(address.address, address.prefix)
                }
            }

            fun isInstalled(pkg: String): Boolean = runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    packageManager.getPackageInfo(
                        pkg,
                        android.content.pm.PackageManager.PackageInfoFlags.of(0),
                    )
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.getPackageInfo(pkg, 0)
                }
                true
            }.getOrDefault(false)

            fun applyInclude(packages: List<String>): Boolean {
                var added = 0
                packages.map { it.trim() }
                    .filter { it.isNotEmpty() && it != packageName }
                    .distinct()
                    .forEach { pkg ->
                        if (!isInstalled(pkg)) {
                            Log.w(TAG, "per-app include skips unknown package $pkg")
                        } else if (runCatching { builder.addAllowedApplication(pkg) }.isSuccess) {
                            added++
                        }
                    }
                return added > 0
            }

            fun applyExclude(packages: List<String>) {
                packages.map { it.trim() }
                    .filter { it.isNotEmpty() && it != packageName }
                    .distinct()
                    .forEach { pkg ->
                        runCatching { builder.addDisallowedApplication(pkg) }
                            .onFailure { err -> Log.w(TAG, "addDisallowedApplication $pkg", err) }
                    }
                excludeSelfPackage(builder)
            }

            if (Settings.perAppProxyEnabled) {
                val appList = Settings.perAppProxyList
                if (Settings.perAppProxyMode == PerAppProxyMode.INCLUDE) {
                    if (!applyInclude(appList)) {
                        Log.w(TAG, "per-app include list empty/self-only/invalid; falling back to full tunnel")
                        applyExclude(emptyList())
                    }
                } else {
                    applyExclude(appList)
                }
            } else {
                val includePackages = options.includePackage
                if (includePackages.isNotEmpty()) {
                    if (!applyInclude(includePackages)) {
                        Log.w(TAG, "core include list empty/self-only/invalid; falling back to full tunnel")
                        applyExclude(emptyList())
                    }
                } else {
                    applyExclude(options.excludePackage)
                }
            }
        }

        if (options.httpProxyEnabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            systemProxyAvailable = true
            systemProxyEnabled = Settings.systemProxyEnabled
            if (systemProxyEnabled) {
                builder.setHttpProxy(
                    ProxyInfo.buildDirectProxy(
                        options.httpProxyServer,
                        options.httpProxyServerPort,
                        options.httpProxyBypassDomain,
                    ),
                )
            }
        } else {
            systemProxyAvailable = false
            systemProxyEnabled = false
        }

        service.fileDescriptor?.let {
            runCatching { it.close() }
            service.fileDescriptor = null
        }
        val pfd = builder.establish() ?: error("application has no permission to establish VPN")
        service.fileDescriptor = pfd
        return pfd.fd
    }

    private fun excludeSelfPackage(builder: Builder) {
        try {
            builder.addDisallowedApplication(packageName)
        } catch (_: NameNotFoundException) {
        }
    }

    override fun sendNotification(notification: Notification) =
        service.sendNotification(notification)

    override fun cancelNotification(identifier: String, typeID: Int) =
        service.cancelNotification(identifier, typeID)
}
