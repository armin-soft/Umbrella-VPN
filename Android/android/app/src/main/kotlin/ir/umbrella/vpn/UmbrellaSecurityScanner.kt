package ir.umbrella.vpn

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.FileObserver
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.Settings as AndroidSettings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import ir.umbrella.vpn.bg.BoxService
import ir.umbrella.vpn.constant.Status
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.ZipInputStream
import kotlin.math.log2

object UmbrellaSecurityScanner {
    data class SignatureMatch(
        val key: String,
        val name: String,
        val category: String,
        val severity: String,
        val detail: String,
    )

    private data class CleanFileStamp(
        val size: Long,
        val lastModified: Long,
    )

    private const val MAX_CLEAN_CACHE_ENTRIES = 20000
    private const val MAX_LABEL_CACHE_ENTRIES = 4096

    // In-memory clean-file and APK-label caches only store verified non-threat entries.
    private val cleanFileCache = ConcurrentHashMap<String, CleanFileStamp>()
    private val appLabelCache = ConcurrentHashMap<String, Pair<String, String>>()
    private val apkDropperCache = ConcurrentHashMap<String, Pair<Long, Boolean>>()

    private fun isCleanFileCached(pathLower: String, size: Long, lastModified: Long): Boolean {
        val cached = cleanFileCache[pathLower] ?: return false
        return cached.size == size && cached.lastModified == lastModified
    }

    private fun recordCleanFileCache(pathLower: String, size: Long, lastModified: Long) {
        if (size <= 0L) return
        if (cleanFileCache.size >= MAX_CLEAN_CACHE_ENTRIES) {
            cleanFileCache.clear()
        }
        cleanFileCache[pathLower] = CleanFileStamp(size = size, lastModified = lastModified)
    }

    private fun invalidateCleanFileCache(path: String) {
        if (path.isBlank()) {
            cleanFileCache.clear()
            return
        }
        cleanFileCache.remove(path.lowercase())
    }

    private fun containsIdentifierToken(haystackLower: String, tokenLower: String): Boolean {
        if (haystackLower.isEmpty() || tokenLower.isEmpty()) return false
        var start = 0
        while (start <= haystackLower.length - tokenLower.length) {
            val idx = haystackLower.indexOf(tokenLower, start)
            if (idx < 0) return false
            val beforeOk = idx == 0 || !haystackLower[idx - 1].isLetterOrDigit()
            val afterIdx = idx + tokenLower.length
            val afterOk = afterIdx >= haystackLower.length || !haystackLower[afterIdx].isLetterOrDigit()
            if (beforeOk && afterOk) return true
            start = idx + 1
        }
        return false
    }

    private fun isProtectedSystemPath(rawPath: String): Boolean {
        if (rawPath.isBlank()) return false
        val norm = rawPath.replace('\\', '/').lowercase()
        val prefixes = arrayOf(
            "/system/", "/system_ext/", "/vendor/", "/product/", "/odm/",
            "/apex/", "/oem/", "/framework/", "/bin/", "/sbin/", "/etc/",
            "/lib/", "/lib64/", "/proc/", "/sys/", "/dev/", "/data/system/",
            "/data/misc/", "/mnt/vendor/", "/mnt/product/",
        )
        if (prefixes.any { norm.startsWith(it) || norm.contains(it) }) return true
        return norm == "/system" || norm == "/vendor" || norm == "/product" ||
            norm == "/system_ext" || norm == "/apex" || norm == "/odm" ||
            norm == "/oem"
    }

    private fun isTrustedOfficialAppPackage(pkgLower: String): Boolean {
        if (pkgLower.isBlank()) return false
        val trustedPrefixes = arrayOf(
            // System & OEM vendors
            "com.google.android.", "com.google.ar.", "com.samsung.", "com.sec.",
            "com.miui.", "com.xiaomi.", "com.huawei.", "com.hihonor.",
            "com.oppo.", "com.coloros.", "com.heytap.", "com.realme.",
            "com.vivo.", "com.bbk.", "com.oneplus.", "com.motorola.",
            "com.sony.", "com.asus.", "com.lenovo.", "com.lge.", "com.microsoft.",
            // Trusted global apps, browsers, password managers & security
            "org.telegram.", "org.thunderdog.challegram",
            "com.whatsapp", "com.instagram.", "com.facebook.", "com.zhiliaoapp.",
            "com.ss.android.", "com.twitter.", "com.discord", "com.snapchat.",
            "com.reddit.", "com.pinterest", "com.spotify.", "com.netflix.",
            "org.mozilla.", "com.opera.", "com.brave.", "com.vivaldi.",
            "com.duckduckgo.", "com.openai.", "com.anthropic.", "com.adobe.",
            "com.bitwarden.", "com.x8bit.bitwarden", "com.agilebits.",
            "com.kunzisoft.keepass.", "com.kaspersky.", "com.eset.",
            "com.bitdefender.", "com.avast.", "com.teamviewer.",
            "com.anydesk.", "com.carriez.flutter_hbb", "org.videolan.",
            "com.mxtech.", "com.valvesoftware.", "us.zoom.",
            "com.termux", "moe.shizuku.", "net.dinglisch.android.",
            "com.arlosoft.", "org.thoughtcrime.securesms", "com.viber.voip",
            "com.linkedin.android", "com.github.android",
            // Trusted Iranian stores, messengers, superapps, banks & fintech
            "com.farsitel.bazaar", "ir.cafebazaar.", "ir.mservices.market",
            "ir.myket.", "ir.tgbs.android.iranapp", "ir.sibapp.",
            "ir.eitaa.", "ir.nasim", "ir.bale.", "app.rbmain.", "com.rubika.", "ir.rubika.",
            "ir.soroush.", "ir.igap.", "net.igap.", "ir.gap.", "com.gapafzar.",
            "ir.medu.shad", "ir.shad.",
            "cab.snapp.", "com.snapp.", "ir.snapp.", "com.snappfood.", "com.zoodfood.",
            "ir.tapsi.", "tap30.", "com.taxsee.taxsee",
            "org.rajman.neshan", "ir.balad", "ir.alibaba", "ir.mrbilit.",
            "ir.snapptrip.", "com.jabama.",
            "com.digikala", "ir.digikala.", "ir.divar", "com.sheypoor.",
            "com.basalam.", "ir.torob", "ir.emalls.", "com.technolife.",
            "ir.technolife.", "com.banimode.", "ir.okala.",
            "ir.resaneh1.iptv", "com.aparat", "ir.aparat.", "com.sabaidea.",
            "com.filimo.", "ir.filimo.", "com.shatelland.namava", "ir.namava.",
            "ir.filmnet.", "com.fidibo.", "ir.taaghche", "com.farsroid.",
            "ir.tarafdari.", "com.varzesh3.",
            "ir.blubank.", "com.blubank.", "ir.bpms.wepod",
            "com.fcp.up", "ir.asanpardakht.", "ir.bpm.", "ir.shaparak.", "ir.tosan.",
            "ir.pasargad.", "ir.bpi.", "com.pmb.", "ir.bankmellat.", "ir.mellat.",
            "com.bmi.", "ir.bmi.", "ir.bsi.", "com.bsi.",
            "ir.tejaratbank.", "ir.tejarat.", "com.parsian.", "ir.pec.",
            "ir.sb24.", "ir.saman.", "ir.refah.", "ir.bki.", "ir.maskan.",
            "ir.ansarbank.", "ir.banksepah.", "ir.sepah.", "ir.shahrbank.",
            "ir.citybank.", "ir.ba24.", "ir.daybank.", "ir.eghtesadnovin.",
            "ir.enbank.", "ir.karafarin.", "ir.sina.", "ir.postbank.",
            "ir.tourismbank.", "ir.gharzolhasaneh.", "ir.qmb.", "ir.izbank.",
            "ir.resalat.",
            "ir.nobitex.", "ir.wallex.", "ir.bitpin.", "ir.ramzinex.",
            "ir.abantether.", "ir.tetherland.",
            "ir.mci.", "com.mtnirancell.", "ir.irancell.", "ir.rightel.",
        )
        return trustedPrefixes.any { prefix ->
            if (prefix.endsWith(".")) {
                pkgLower.startsWith(prefix)
            } else {
                pkgLower == prefix || pkgLower.startsWith("$prefix.")
            }
        }
    }

    private fun isTrustedAppInstaller(installerLower: String): Boolean {
        if (installerLower.isBlank()) return false
        return installerLower == "com.android.vending" ||
            installerLower == "com.sec.android.app.samsungapps" ||
            installerLower == "com.farsitel.bazaar" ||
            installerLower == "ir.mservices.market" ||
            installerLower == "ir.tgbs.android.iranapp" ||
            installerLower == "com.xiaomi.market" ||
            installerLower == "com.xiaomi.mipicks" ||
            installerLower == "com.huawei.appmarket" ||
            installerLower == "com.hihonor.appmarket" ||
            installerLower == "com.heytap.market" ||
            installerLower == "com.oppo.market" ||
            installerLower == "com.coloros.appmarket" ||
            installerLower == "com.realme.appmarket" ||
            installerLower == "com.vivo.appstore" ||
            installerLower == "com.bbk.appstore" ||
            installerLower == "com.amazon.venezia" ||
            installerLower == "org.fdroid.fdroid"
    }

    private fun isProtectedSystemApp(
        context: Context,
        pm: PackageManager,
        app: ApplicationInfo,
    ): Boolean {
        val pkg = app.packageName ?: return true
        val pkgLower = pkg.lowercase()
        if (pkg == context.packageName ||
            pkgLower.startsWith("ir.umbrella.") ||
            pkgLower == "android" ||
            pkgLower.startsWith("com.android.")
        ) {
            return true
        }
        val sysFlags = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
        if ((app.flags and sysFlags) != 0) {
            return true
        }
        if (isProtectedSystemPath(app.sourceDir ?: "") ||
            isProtectedSystemPath(app.publicSourceDir ?: "")
        ) {
            return true
        }
        val platformMatch = runCatching {
            pm.checkSignatures("android", pkg) == PackageManager.SIGNATURE_MATCH
        }.getOrDefault(false)
        return platformMatch
    }

    private fun isPlatformSignedArchive(pm: PackageManager, archivePath: String): Boolean {
        return runCatching {
            val androidInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pm.getPackageInfo("android", PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo("android", PackageManager.GET_SIGNATURES)
            }
            val archInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pm.getPackageArchiveInfo(archivePath, PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(archivePath, PackageManager.GET_SIGNATURES)
            } ?: return@runCatching false

            val sysSig = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                androidInfo.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()
            } else {
                @Suppress("DEPRECATION")
                androidInfo.signatures?.firstOrNull()?.toByteArray()
            } ?: return@runCatching false
            val archSig = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                archInfo.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()
            } else {
                @Suppress("DEPRECATION")
                archInfo.signatures?.firstOrNull()?.toByteArray()
            } ?: return@runCatching false
            sysSig.contentEquals(archSig)
        }.getOrDefault(false)
    }

    private fun matchKnownPackageOrLabel(
        packageName: String,
        label: String,
        selfPkg: String,
        includeAmbiguousFamilies: Boolean = false,
    ): SignatureMatch? {
        if (packageName == selfPkg || packageName.startsWith("ir.umbrella.")) {
            return null
        }
        val combined = "${packageName.lowercase()} ${label.lowercase()}"
        val strictRatHit = combined.contains("spynote") ||
            combined.contains("spymax") ||
            combined.contains("craxsrat") ||
            combined.contains("ahmyth") ||
            combined.contains("cypherrat") ||
            combined.contains("droidjack") ||
            combined.contains("androrat") ||
            combined.contains("eaglespy") ||
            containsIdentifierToken(combined, "xworm") ||
            containsIdentifierToken(combined, "asyncrat") ||
            containsIdentifierToken(combined, "remcos") ||
            containsIdentifierToken(combined, "njrat") ||
            containsIdentifierToken(combined, "nanocore") ||
            containsIdentifierToken(combined, "darkcomet") ||
            containsIdentifierToken(combined, "lummastealer") ||
            containsIdentifierToken(combined, "agenttesla")
        val ambiguousFamilyHit = includeAmbiguousFamilies && (
            containsIdentifierToken(combined, "ermac") ||
            containsIdentifierToken(combined, "hookbot") ||
            containsIdentifierToken(combined, "brata") ||
            containsIdentifierToken(combined, "octo") ||
            containsIdentifierToken(combined, "godfather") ||
            containsIdentifierToken(combined, "flubot") ||
            containsIdentifierToken(combined, "teabot") ||
            containsIdentifierToken(combined, "sharkbot") ||
            containsIdentifierToken(combined, "vultur") ||
            containsIdentifierToken(combined, "cerberus")
        )
        if (strictRatHit || ambiguousFamilyHit) {
            return SignatureMatch(
                key = "malware:android_rat",
                name = "بدافزار کنترل از راه دور اندروید",
                category = "malware",
                severity = "critical",
                detail = "امضای یک تروجان یا ابزار کنترل مخفی دستگاه اندرویدی شناسایی شد.",
            )
        }
        if (combined.contains("hiddify")) {
            return SignatureMatch(
                key = "vpn:hiddify",
                name = "فیلترشکن ناسازگار هیدیفای",
                category = "conflicting_vpn",
                severity = "high",
                detail = "اپلیکیشن هیدیفای روی دستگاه نصب است؛ پیش از اتصال به آمبرلا باید آن را حذف کنید.",
            )
        }
        if (combined.contains("jumpjump") ||
            combined.contains("jump-jump") ||
            combined.contains("jump jump")
        ) {
            return SignatureMatch(
                key = "malware:jumpjump",
                name = "برنامه مخرب جامپ جامپ",
                category = "malware",
                severity = "critical",
                detail = "برنامه مخرب جامپ جامپ روی دستگاه نصب است؛ تا زمان حذف کامل، اتصال آمبرلا مسدود می ماند.",
            )
        }
        if (combined.contains("psiphon")) {
            return SignatureMatch(
                key = "vpn:psiphon",
                name = "فیلترشکن ناسازگار سایفون",
                category = "conflicting_vpn",
                severity = "high",
                detail = "اپلیکیشن سایفون روی دستگاه شناسایی شد و با تونل آمبرلا تداخل دارد.",
            )
        }
        if (combined.contains("holavpn") ||
            combined.contains("org.hola") ||
            combined.contains("luminati") ||
            combined.contains("brightdata")
        ) {
            return SignatureMatch(
                key = "adware:hola_luminati",
                name = "تبلیغ افزار و پروکسی هولا",
                category = "adware",
                severity = "high",
                detail = "اپلیکیشن اشتراک گذاری ترافیک و پروکسی ناشناس روی دستگاه یافت شد.",
            )
        }
        if (combined.contains("honeygain") ||
            combined.contains("peer2profit") ||
            combined.contains("traffmonetizer") ||
            combined.contains("packetstream") ||
            combined.contains("pawns.app") ||
            combined.contains("earnapp")
        ) {
            return SignatureMatch(
                key = "adware:bandwidth_miner",
                name = "ابزار سوءاستفاده از ترافیک شبکه",
                category = "adware",
                severity = "high",
                detail = "اپلیکیشن مصرف کننده پنهان ترافیک روی دستگاه شناسایی شد.",
            )
        }
        return null
    }

    private fun packageSigningSha256(pm: PackageManager, packageName: String): String {
        return runCatching {
            val info: PackageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pm.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
            }
            val sigBytes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.signingInfo?.apkContentsSigners?.firstOrNull()?.toByteArray()
            } else {
                @Suppress("DEPRECATION")
                info.signatures?.firstOrNull()?.toByteArray()
            } ?: return@runCatching ""
            val digest = MessageDigest.getInstance("SHA-256").digest(sigBytes)
            digest.joinToString("") { "%02x".format(it) }
        }.getOrDefault("")
    }

    fun hasActiveOtherVpnTransport(context: Context): Boolean {
        return isOtherVpnTransportActive(context)
    }

    private fun isOtherVpnTransportActive(context: Context): Boolean {
        val coreStatus = BoxService.status.value ?: Status.Stopped
        if (coreStatus != Status.Stopped) {
            return false
        }
        return runCatching {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return@runCatching false
            @Suppress("DEPRECATION")
            val networks = cm.allNetworks
            networks.any { net ->
                val caps = cm.getNetworkCapabilities(net)
                caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            }
        }.getOrDefault(false)
    }

    private fun collectThirdPartyVpnPackages(context: Context): List<String> {
        val pm = context.packageManager
        val selfPkg = context.packageName
        val results = linkedSetOf<String>()
        val vpnKeywords = listOf(
            "hiddify", "psiphon", "v2ray", "nekobox", "nekoray", "clash",
            "mihomo", "flclash", "openvpn", "wireguard", "amnezia",
            "onedotonedotonedotone", "protonvpn", "nordvpn", "expressvpn",
            "surfshark", "windscribe", "mullvad", "shadowsocks",
            "v2box", "lantern", "hotspotshield",
            "tunnelbear", "cyberghost", "adguard.android.vpn",
            "singbox", "sing_box", "sing.box", "shadowrocket", "streisand",
            "napsternet", "httpcustom", "matsuri", "anonytun", "starkvpn",
            "thundervpn", "supervpn", "privado", "bitvpn", "betternet",
            "urbanvpn", "jumpjump",
        )
        val vpnExactTokens = listOf("happ", "mahsa", "outline", "orbot", "karing")

        val packagesWithServices = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getInstalledPackages(
                    PackageManager.PackageInfoFlags.of(PackageManager.GET_SERVICES.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.getInstalledPackages(PackageManager.GET_SERVICES)
            }
        }.getOrDefault(emptyList())

        for (pkgInfo in packagesWithServices) {
            val pkg = pkgInfo.packageName ?: continue
            val pkgLower = pkg.lowercase()
            if (pkg == selfPkg ||
                pkgLower.startsWith("ir.umbrella.") ||
                pkgLower.startsWith("org.telegram.")
            ) {
                continue
            }
            val appInfo = pkgInfo.applicationInfo
            if (appInfo != null && isProtectedSystemApp(context, pm, appInfo)) {
                continue
            }
            val declaresVpnService = pkgInfo.services?.any { svc ->
                svc.permission == Manifest.permission.BIND_VPN_SERVICE
            } == true
            val matchesKeyword = vpnKeywords.any { kw -> pkgLower.contains(kw) } ||
                vpnExactTokens.any { tok -> containsIdentifierToken(pkgLower, tok) }
            if (declaresVpnService || matchesKeyword) {
                results.add(pkg)
            }
        }
        return results.toList()
    }

    fun closeConflictingVpns(context: Context): Map<String, Any> {
        // Android automatically hands over and revokes any active third-party
        // VpnService tunnel when Umbrella calls VpnService.prepare + Builder.establish.
        val vpnPackages = collectThirdPartyVpnPackages(context)
        val otherTunnelActive = isOtherVpnTransportActive(context)
        return mapOf(
            "closedCount" to if (otherTunnelActive) 1 else 0,
            "closedPackages" to vpnPackages,
            "otherTunnelActive" to otherTunnelActive,
        )
    }

    fun isPackageInstalled(context: Context, packageName: String): Boolean {
        if (packageName.isBlank()) return false
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    packageName,
                    PackageManager.PackageInfoFlags.of(0L),
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(packageName, 0)
            }
            true
        }.getOrDefault(false)
    }

    private fun fileSha256(file: File): String {
        return runCatching {
            val md = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buf = ByteArray(16384)
                var total = 0L
                while (total < 16L * 1024L * 1024L) {
                    val r = input.read(buf)
                    if (r <= 0) break
                    md.update(buf, 0, r)
                    total += r
                }
            }
            md.digest().joinToString("") { "%02x".format(it) }
        }.getOrDefault("")
    }

    private fun readSampleBytes(file: File, limitBytes: Int = 2 * 1024 * 1024): ByteArray {
        return runCatching {
            val size = file.length().coerceAtMost(limitBytes.toLong()).toInt()
            if (size <= 0) return@runCatching ByteArray(0)
            val out = ByteArray(size)
            RandomAccessFile(file, "r").use { raf ->
                raf.readFully(out)
            }
            out
        }.getOrDefault(ByteArray(0))
    }

    private fun readHeadAndTailBytes(
        file: File,
        headBytes: Int = 256 * 1024,
        tailBytes: Int = 512 * 1024,
    ): ByteArray {
        return runCatching {
            val totalSize = file.length()
            if (totalSize <= 0L) return@runCatching ByteArray(0)
            val maxCombined = headBytes.toLong() + tailBytes.toLong()
            if (totalSize <= maxCombined) {
                return@runCatching readSampleBytes(file, totalSize.toInt())
            }
            val head = ByteArray(headBytes)
            val tail = ByteArray(tailBytes)
            RandomAccessFile(file, "r").use { raf ->
                raf.readFully(head)
                raf.seek(totalSize - tailBytes.toLong())
                raf.readFully(tail)
            }
            val combined = ByteArray(head.size + tail.size)
            System.arraycopy(head, 0, combined, 0, head.size)
            System.arraycopy(tail, 0, combined, head.size, tail.size)
            combined
        }.getOrDefault(ByteArray(0))
    }

    private fun containsAsciiCi(bytes: ByteArray, needle: String): Boolean {
        val target = needle.lowercase().encodeToByteArray()
        if (target.isEmpty() || bytes.size < target.size) return false
        outer@ for (i in 0..(bytes.size - target.size)) {
            for (j in target.indices) {
                var b = bytes[i + j].toInt() and 0xFF
                if (b in 65..90) b += 32
                if (b != (target[j].toInt() and 0xFF)) continue@outer
            }
            return true
        }
        return false
    }

    private fun containsBytes(bytes: ByteArray, seq: ByteArray, startOffset: Int = 0): Boolean {
        if (seq.isEmpty() || bytes.size - startOffset < seq.size) return false
        outer@ for (i in startOffset..(bytes.size - seq.size)) {
            for (j in seq.indices) {
                if (bytes[i + j] != seq[j]) continue@outer
            }
            return true
        }
        return false
    }

    @Suppress("unused")
    private fun shannonEntropy(bytes: ByteArray, offset: Int = 0, length: Int = bytes.size - offset): Double {
        if (length <= 0 || offset < 0 || offset + length > bytes.size) return 0.0
        val freq = IntArray(256)
        for (i in offset until (offset + length)) {
            freq[bytes[i].toInt() and 0xFF]++
        }
        var ent = 0.0
        val lenD = length.toDouble()
        for (c in freq) {
            if (c == 0) continue
            val p = c.toDouble() / lenD
            ent -= p * log2(p)
        }
        return ent
    }

    private fun hasElfHeaderAt(buf: ByteArray, offset: Int): Boolean {
        if (offset < 0 || offset + 52 > buf.size) return false
        if (buf[offset] != 0x7F.toByte() ||
            buf[offset + 1] != 'E'.code.toByte() ||
            buf[offset + 2] != 'L'.code.toByte() ||
            buf[offset + 3] != 'F'.code.toByte()
        ) {
            return false
        }
        val elfClass = buf[offset + 4].toInt() and 0xFF
        val elfData = buf[offset + 5].toInt() and 0xFF
        val elfVersion = buf[offset + 6].toInt() and 0xFF
        if ((elfClass != 1 && elfClass != 2) || (elfData != 1 && elfData != 2) || elfVersion != 1) {
            return false
        }
        if (elfClass == 2 && offset + 64 > buf.size) return false
        val le = elfData == 1
        val eType = if (le) {
            (buf[offset + 16].toInt() and 0xFF) or ((buf[offset + 17].toInt() and 0xFF) shl 8)
        } else {
            ((buf[offset + 16].toInt() and 0xFF) shl 8) or (buf[offset + 17].toInt() and 0xFF)
        }
        if (eType !in 1..4) return false
        val eVersion = if (le) {
            (buf[offset + 20].toInt() and 0xFF) or
                ((buf[offset + 21].toInt() and 0xFF) shl 8) or
                ((buf[offset + 22].toInt() and 0xFF) shl 16) or
                ((buf[offset + 23].toInt() and 0xFF) shl 24)
        } else {
            ((buf[offset + 20].toInt() and 0xFF) shl 24) or
                ((buf[offset + 21].toInt() and 0xFF) shl 16) or
                ((buf[offset + 22].toInt() and 0xFF) shl 8) or
                (buf[offset + 23].toInt() and 0xFF)
        }
        if (eVersion != 1) return false
        val ehOff = if (elfClass == 1) offset + 40 else offset + 52
        val eEhSize = if (le) {
            (buf[ehOff].toInt() and 0xFF) or ((buf[ehOff + 1].toInt() and 0xFF) shl 8)
        } else {
            ((buf[ehOff].toInt() and 0xFF) shl 8) or (buf[ehOff + 1].toInt() and 0xFF)
        }
        val expectedEh = if (elfClass == 1) 52 else 64
        return eEhSize == expectedEh
    }

    private fun hasDexHeaderAt(buf: ByteArray, offset: Int): Boolean {
        if (offset < 0 || offset + 112 > buf.size) return false
        if (buf[offset] != 'd'.code.toByte() ||
            buf[offset + 1] != 'e'.code.toByte() ||
            buf[offset + 2] != 'x'.code.toByte() ||
            buf[offset + 3] != '\n'.code.toByte() ||
            buf[offset + 4] != '0'.code.toByte()
        ) {
            return false
        }
        val verHi = buf[offset + 5].toInt() and 0xFF
        val verLo = buf[offset + 6].toInt() and 0xFF
        if ((verHi != '3'.code && verHi != '4'.code) ||
            verLo !in '0'.code..'9'.code ||
            buf[offset + 7] != 0.toByte()
        ) {
            return false
        }
        val headerSize = (buf[offset + 0x24].toInt() and 0xFF) or
            ((buf[offset + 0x25].toInt() and 0xFF) shl 8) or
            ((buf[offset + 0x26].toInt() and 0xFF) shl 16) or
            ((buf[offset + 0x27].toInt() and 0xFF) shl 24)
        if (headerSize != 0x70) return false
        val endianTag = (buf[offset + 0x28].toInt() and 0xFF) or
            ((buf[offset + 0x29].toInt() and 0xFF) shl 8) or
            ((buf[offset + 0x2A].toInt() and 0xFF) shl 16) or
            ((buf[offset + 0x2B].toInt() and 0xFF) shl 24)
        return endianTag == 0x12345678 || endianTag == 0x78563412
    }

    private fun hasConfirmedDropperScriptText(slice: ByteArray): Boolean {
        if (containsAsciiCi(slice, "eicar-standard-antivirus-test-file")) return true
        val hasPsB64 = containsAsciiCi(slice, "frombase64string") &&
            (containsAsciiCi(slice, "invoke-expression") ||
                containsAsciiCi(slice, "iex(") ||
                containsAsciiCi(slice, "gzipstream") ||
                containsAsciiCi(slice, "-bxor"))
        val hasPsEnc = containsAsciiCi(slice, "powershell -enc") ||
            containsAsciiCi(slice, "powershell.exe -enc") ||
            containsAsciiCi(slice, "encodedcommand")
        val hasWscriptDropper = containsAsciiCi(slice, "wscript.shell") &&
            (containsAsciiCi(slice, "http://") ||
                containsAsciiCi(slice, "https://") ||
                containsAsciiCi(slice, "urldownloadtofile") ||
                containsAsciiCi(slice, "powershell") ||
                containsAsciiCi(slice, "cmd.exe"))
        val hasUrlDown = containsAsciiCi(slice, "urldownloadtofile") &&
            (containsAsciiCi(slice, "http://") ||
                containsAsciiCi(slice, "https://") ||
                containsAsciiCi(slice, ".exe") ||
                containsAsciiCi(slice, ".dll"))
        val hasEvalAtob = containsAsciiCi(slice, "eval(atob(")
        val hasHtmlDropper = containsAsciiCi(slice, "<script") &&
            (containsAsciiCi(slice, "wscript.shell") ||
                containsAsciiCi(slice, "activexobject") ||
                containsAsciiCi(slice, "urldownloadtofile") ||
                containsAsciiCi(slice, "eval(atob(") ||
                containsAsciiCi(slice, "frombase64string") ||
                containsAsciiCi(slice, "powershell -enc"))
        val hasApkLoader = containsAsciiCi(slice, "dexclassloader") &&
            (containsAsciiCi(slice, "androidmanifest.xml") ||
                containsAsciiCi(slice, "classes.dex") ||
                containsAsciiCi(slice, "getassets"))
        return hasPsB64 || hasPsEnc || hasWscriptDropper || hasUrlDown ||
            hasEvalAtob || hasHtmlDropper || hasApkLoader
    }

    private fun containsBinderOrPayloadBytes(buf: ByteArray, startOffset: Int = 0): Boolean {
        if (startOffset < 0 || startOffset >= buf.size) return false
        for (pos in startOffset until (buf.size - 0x40).coerceAtLeast(startOffset)) {
            if (buf[pos] == 0x4D.toByte() && buf[pos + 1] == 0x5A.toByte() &&
                hasPeHeaderAt(buf, pos)
            ) {
                return true
            }
            if (hasElfHeaderAt(buf, pos) || hasDexHeaderAt(buf, pos)) {
                return true
            }
        }
        val slice = if (startOffset == 0) buf else buf.copyOfRange(startOffset, buf.size)
        val hasApkPolyglot = (containsAsciiCi(slice, "androidmanifest.xml") &&
            containsAsciiCi(slice, "classes.dex")) &&
            slice.indexOfFirst { it == 'P'.code.toByte() } >= 0 &&
            inspectZipBufferForPayloads(slice, false) != null
        if (hasApkPolyglot) return true
        // Real ZIP polyglot embedded after startOffset only if structurally valid dangerous archive payload
        var pkHits = 0
        var pkPos = startOffset
        while (pkPos + 30 <= buf.size) {
            if (buf[pkPos] == 'P'.code.toByte() &&
                buf[pkPos + 1] == 'K'.code.toByte() &&
                buf[pkPos + 2] == 0x03.toByte() &&
                buf[pkPos + 3] == 0x04.toByte()
            ) {
                pkHits++
                if (pkHits > 8) break
                val tailBuf = buf.copyOfRange(pkPos, buf.size)
                if ((containsAsciiCi(tailBuf, "androidmanifest.xml") &&
                        containsAsciiCi(tailBuf, "classes.dex")) ||
                    inspectZipBufferForPayloads(tailBuf, false) != null
                ) {
                    return true
                }
                pkPos += 4
            } else {
                pkPos++
            }
        }
        return hasConfirmedDropperScriptText(slice)
    }

    private fun isOfficialPngChunkType(t: String): Boolean {
        val official = setOf(
            "IHDR", "PLTE", "IDAT", "IEND", "tRNS", "cHRM", "gAMA", "iCCP",
            "sBIT", "sRGB", "tEXt", "zTXt", "iTXt", "bKGD", "hIST", "pHYs",
            "sPLT", "tIME", "eXIf", "acTL", "fcTL", "fdAT", "oFFs", "pCAL",
            "sCAL", "sTER", "dSIG",
        )
        if (official.contains(t)) return true
        return t.length == 4 && t[1] !in 'a'..'z'
    }

    private fun isSafeMotionPhotoTrailer(tail: ByteArray): Boolean {
        if (containsBinderOrPayloadBytes(tail, 0)) return false
        return containsAsciiCi(tail, "ftypmp4") ||
            containsAsciiCi(tail, "ftypisom") ||
            containsAsciiCi(tail, "ftypqt") ||
            containsAsciiCi(tail, "seft") ||
            containsAsciiCi(tail, "urn:iso:std:iso:ts:21496") ||
            containsAsciiCi(tail, "adobe") ||
            containsAsciiCi(tail, "xpacket")
    }

    private fun inspectImagePolyglotFile(file: File, fname: String, lower: String): SignatureMatch? {
        val totalLen = file.length()
        if (totalLen < 12L) return null
        return runCatching {
            RandomAccessFile(file, "r").use { raf ->
                val hdr = ByteArray(12)
                val hRead = raf.read(hdr)
                if (hRead < 4) return@use null

                // 1. PNG Chunk Traversal + Post-IEND Binder Detection
                if (lower.endsWith(".png") && hRead >= 8 &&
                    hdr[0] == 0x89.toByte() && hdr[1] == 0x50.toByte() &&
                    hdr[2] == 0x4E.toByte() && hdr[3] == 0x47.toByte() &&
                    hdr[4] == 0x0D.toByte() && hdr[5] == 0x0A.toByte() &&
                    hdr[6] == 0x1A.toByte() && hdr[7] == 0x0A.toByte()
                ) {
                    var offset = 8L
                    var iendEof = 0L
                    val chdr = ByteArray(8)
                    while (offset + 12L <= totalLen) {
                        raf.seek(offset)
                        if (raf.read(chdr) < 8) break
                        val clen = ((chdr[0].toLong() and 0xFFL) shl 24) or
                            ((chdr[1].toLong() and 0xFFL) shl 16) or
                            ((chdr[2].toLong() and 0xFFL) shl 8) or
                            (chdr[3].toLong() and 0xFFL)
                        val ctype = String(chdr, 4, 4, Charsets.US_ASCII)
                        if (clen < 0L || clen > 64L * 1024L * 1024L || offset + 12L + clen > totalLen) break

                        val inspectChunk = ctype == "tEXt" || ctype == "zTXt" ||
                            ctype == "iTXt" || !isOfficialPngChunkType(ctype)
                        if (inspectChunk && clen > 0L) {
                            val cap = minOf(clen, 512L * 1024L).toInt()
                            val cbuf = ByteArray(cap)
                            val cRead = raf.read(cbuf)
                            if (cRead > 0) {
                                val slice = if (cRead == cap) cbuf else cbuf.copyOf(cRead)
                                if (containsBinderOrPayloadBytes(slice, 0)) {
                                    return@use SignatureMatch(
                                        key = "dl:png_chunk:${lower.hashCode()}",
                                        name = "تصویر پی ان جی حاوی کد مخفی ($fname)",
                                        category = "malicious_download",
                                        severity = "critical",
                                        detail = "کد اجرایی یا داده مخرب درون متادیتای تصویر پی ان جی شناسایی شد.",
                                    )
                                }
                            }
                        }
                        offset += 12L + clen
                        if (ctype == "IEND") {
                            iendEof = offset
                            break
                        }
                    }
                    if (iendEof > 0L && totalLen > iendEof) {
                        val cap = minOf(totalLen - iendEof, 2L * 1024L * 1024L).toInt()
                        val trailer = ByteArray(cap)
                        raf.seek(iendEof)
                        val tRead = raf.read(trailer)
                        if (tRead > 0) {
                            var firstNz = 0
                            while (firstNz < tRead && trailer[firstNz] == 0.toByte()) firstNz++
                            val meaningful = tRead - firstNz
                            if (meaningful >= 16) {
                                val sub = trailer.copyOfRange(firstNz, tRead)
                                if (containsBinderOrPayloadBytes(sub, 0)) {
                                    return@use SignatureMatch(
                                        key = "dl:png_eof:${lower.hashCode()}",
                                        name = "تصویر پی ان جی با فایل چسبیده شده ($fname)",
                                        category = "malicious_download",
                                        severity = "critical",
                                        detail = "فایل اجرایی، آرشیو یا داده مخرب چسبیده به انتهای تصویر پی ان جی شناسایی شد.",
                                    )
                                }
                            }
                        }
                    }
                    return@use null
                }

                // 2. JPEG Marker Traversal (skips EXIF thumbnails) + Post-EOI Binder Detection
                if ((lower.endsWith(".jpg") || lower.endsWith(".jpeg")) && hRead >= 3 &&
                    hdr[0] == 0xFF.toByte() && hdr[1] == 0xD8.toByte() && hdr[2] == 0xFF.toByte()
                ) {
                    var pos = 2L
                    var hitSos = false
                    val m = ByteArray(4)
                    while (pos + 4L <= totalLen) {
                        raf.seek(pos)
                        val mRead = raf.read(m)
                        if (mRead < 2 || m[0] != 0xFF.toByte()) break
                        var marker = m[1].toInt() and 0xFF
                        while (marker == 0xFF && pos + 2L < totalLen) {
                            pos++
                            raf.seek(pos)
                            if (raf.read(m) < 2) break
                            marker = m[1].toInt() and 0xFF
                        }
                        if (marker == 0xD9 || marker == 0x00) break
                        if (marker == 0xD8 || marker in 0xD0..0xD7 || marker == 0x01) {
                            pos += 2L
                            continue
                        }
                        if (mRead < 4) break
                        val segLen = ((m[2].toInt() and 0xFF) shl 8) or (m[3].toInt() and 0xFF)
                        if (segLen < 2 || pos + 2L + segLen > totalLen) break
                        if (marker == 0xDA) {
                            hitSos = true
                            pos += 2L + segLen
                            break
                        }
                        if (marker in 0xE0..0xEF || marker == 0xFE) {
                            val segCap = minOf(segLen - 2, 131072)
                            if (segCap >= 8) {
                                val seg = ByteArray(segCap)
                                val sRead = raf.read(seg)
                                if (sRead > 0) {
                                    val sSlice = if (sRead == segCap) seg else seg.copyOf(sRead)
                                    if (containsBinderOrPayloadBytes(sSlice, 0)) {
                                        return@use SignatureMatch(
                                            key = "dl:jpg_meta:${lower.hashCode()}",
                                            name = "کد مخرب در متادیتای تصویر جپگ ($fname)",
                                            category = "malicious_download",
                                            severity = "critical",
                                            detail = "اسکریپت یا داده تروجانی درون متادیتای تصویر جپگ تزریق شده است.",
                                        )
                                    }
                                }
                            }
                        }
                        pos += 2L + segLen
                    }
                    if (hitSos && pos < totalLen) {
                        val tailWin = minOf(totalLen - pos, 2L * 1024L * 1024L).toInt()
                        val scanStart = totalLen - tailWin
                        val tail = ByteArray(tailWin)
                        raf.seek(scanStart)
                        val tRead = raf.read(tail)
                        if (tRead > 4) {
                            var lastEoi = -1
                            for (i in (tRead - 2) downTo 1) {
                                if (tail[i] == 0xFF.toByte() && tail[i + 1] == 0xD9.toByte()) {
                                    lastEoi = i + 2
                                    break
                                }
                            }
                            if (lastEoi in 1 until tRead) {
                                var firstNz = lastEoi
                                while (firstNz < tRead && tail[firstNz] == 0.toByte()) firstNz++
                                val extra = tRead - firstNz
                                if (extra >= 64) {
                                    val appended = tail.copyOfRange(firstNz, tRead)
                                    if (!isSafeMotionPhotoTrailer(appended) &&
                                        containsBinderOrPayloadBytes(appended, 0)
                                    ) {
                                        return@use SignatureMatch(
                                            key = "dl:jpg_eoi:${lower.hashCode()}",
                                            name = "تصویر جپگ با فایل چسبیده شده ($fname)",
                                            category = "malicious_download",
                                            severity = "critical",
                                            detail = "فایل اجرایی، آرشیو یا بدافزار چسبیده به انتهای تصویر جپگ شناسایی شد.",
                                        )
                                    }
                                }
                            }
                        }
                    }
                    return@use null
                }

                // 3. BMP Declared Size Mismatch & GIF Post-Trailer Check
                if (lower.endsWith(".bmp") && hRead >= 6 &&
                    hdr[0] == 'B'.code.toByte() && hdr[1] == 'M'.code.toByte()
                ) {
                    val declared = (hdr[2].toLong() and 0xFFL) or
                        ((hdr[3].toLong() and 0xFFL) shl 8) or
                        ((hdr[4].toLong() and 0xFFL) shl 16) or
                        ((hdr[5].toLong() and 0xFFL) shl 24)
                    if (declared >= 54L && totalLen > declared + 64L) {
                        val cap = minOf(totalLen - declared, 2L * 1024L * 1024L).toInt()
                        val extra = ByteArray(cap)
                        raf.seek(declared)
                        val tRead = raf.read(extra)
                        if (tRead >= 64) {
                            val slice = if (tRead == cap) extra else extra.copyOf(tRead)
                            if (containsBinderOrPayloadBytes(slice, 0)) {
                                return@use SignatureMatch(
                                    key = "dl:bmp_eof:${lower.hashCode()}",
                                    name = "تصویر بی ام پی با فایل چسبیده شده ($fname)",
                                    category = "malicious_download",
                                    severity = "critical",
                                    detail = "داده یا بدافزار چسبیده شده در انتهای تصویر بی ام پی شناسایی شد.",
                                )
                            }
                        }
                    }
                }
                if (lower.endsWith(".gif") && hRead >= 6 &&
                    hdr[0] == 'G'.code.toByte() && hdr[1] == 'I'.code.toByte() &&
                    hdr[2] == 'F'.code.toByte() && hdr[3] == '8'.code.toByte()
                ) {
                    val win = minOf(totalLen, 1024L * 1024L).toInt()
                    val tail = ByteArray(win)
                    raf.seek(totalLen - win)
                    val tRead = raf.read(tail)
                    if (tRead > 8) {
                        var trailerPos = -1
                        for (i in (tRead - 1) downTo 0) {
                            if (tail[i] == 0x3B.toByte()) {
                                trailerPos = i + 1
                                break
                            }
                        }
                        if (trailerPos > 0 && trailerPos + 64 <= tRead) {
                            var firstNz = trailerPos
                            while (firstNz < tRead && tail[firstNz] == 0.toByte()) firstNz++
                            if (tRead - firstNz >= 64) {
                                val appended = tail.copyOfRange(firstNz, tRead)
                                if (containsBinderOrPayloadBytes(appended, 0)) {
                                    return@use SignatureMatch(
                                        key = "dl:gif_eof:${lower.hashCode()}",
                                        name = "تصویر گیف با فایل چسبیده شده ($fname)",
                                        category = "malicious_download",
                                        severity = "critical",
                                        detail = "داده یا بدافزار چسبیده شده پس از پایان تصویر گیف شناسایی شد.",
                                    )
                                }
                            }
                        }
                    }
                }
                // 4. WebP RIFF Container Size Mismatch (Appended Binder)
                if (lower.endsWith(".webp") && hRead >= 12 &&
                    hdr[0] == 'R'.code.toByte() && hdr[1] == 'I'.code.toByte() &&
                    hdr[2] == 'F'.code.toByte() && hdr[3] == 'F'.code.toByte() &&
                    hdr[8] == 'W'.code.toByte() && hdr[9] == 'E'.code.toByte() &&
                    hdr[10] == 'B'.code.toByte() && hdr[11] == 'P'.code.toByte()
                ) {
                    val riffPayloadSize = (hdr[4].toLong() and 0xFFL) or
                        ((hdr[5].toLong() and 0xFFL) shl 8) or
                        ((hdr[6].toLong() and 0xFFL) shl 16) or
                        ((hdr[7].toLong() and 0xFFL) shl 24)
                    val declared = 8L + riffPayloadSize
                    if (riffPayloadSize >= 12L && totalLen > declared + 64L) {
                        val cap = minOf(totalLen - declared, 2L * 1024L * 1024L).toInt()
                        val extra = ByteArray(cap)
                        raf.seek(declared)
                        val tRead = raf.read(extra)
                        if (tRead >= 64) {
                            val slice = if (tRead == cap) extra else extra.copyOf(tRead)
                            if (containsBinderOrPayloadBytes(slice, 0)) {
                                return@use SignatureMatch(
                                    key = "dl:webp_eof:${lower.hashCode()}",
                                    name = "تصویر وب پی با فایل چسبیده شده ($fname)",
                                    category = "malicious_download",
                                    severity = "critical",
                                    detail = "داده یا بدافزار چسبیده شده در انتهای تصویر وب پی شناسایی شد.",
                                )
                            }
                        }
                    }
                }
                null
            }
        }.getOrNull()
    }

    private fun hasPdfNameToken(buf: ByteArray, tokenLower: String): Boolean {
        val target = tokenLower.lowercase().encodeToByteArray()
        if (target.isEmpty() || buf.size < target.size) return false
        outer@ for (i in 0..(buf.size - target.size)) {
            if (i > 0) {
                val prev = buf[i - 1].toInt() and 0xFF
                val prevAlphaNum = prev in '0'.code..'9'.code ||
                    prev in 'A'.code..'Z'.code ||
                    prev in 'a'.code..'z'.code ||
                    prev == '.'.code || prev == ':'.code || prev == '-'.code || prev == '_'.code
                if (prevAlphaNum) continue
            }
            for (j in target.indices) {
                var b = buf[i + j].toInt() and 0xFF
                if (b in 65..90) b += 32
                if (b != (target[j].toInt() and 0xFF)) continue@outer
            }
            val afterIdx = i + target.size
            if (afterIdx < buf.size) {
                val next = buf[afterIdx].toInt() and 0xFF
                val nextDelim = next == ' '.code || next == '\t'.code || next == '\r'.code ||
                    next == '\n'.code || next == '('.code || next == '<'.code ||
                    next == '['.code || next == '>'.code || next == ']'.code ||
                    next == '/'.code
                if (!nextDelim) continue
                // Skip URL paths such as https://cdn.example.com/js/app.js
                if (next == '/'.code && tokenLower == "/js") continue
            }
            return true
        }
        return false
    }

    private fun inspectPdfPayload(
        sample: ByteArray,
        fname: String,
        lower: String,
        tailSample: ByteArray = sample,
    ): SignatureMatch? {
        val hasJsToken = hasPdfNameToken(sample, "/js") || hasPdfNameToken(sample, "/javascript")
        val hasLaunchToken = hasPdfNameToken(sample, "/launch")
        val hasAutoTrigger = hasPdfNameToken(sample, "/openaction") || hasPdfNameToken(sample, "/aa")
        val hasMaliciousLaunchCmd = hasLaunchToken && (
            containsAsciiCi(sample, "cmd.exe") ||
                containsAsciiCi(sample, "powershell") ||
                containsAsciiCi(sample, "mshta") ||
                containsAsciiCi(sample, "wscript") ||
                containsAsciiCi(sample, "cscript") ||
                containsAsciiCi(sample, ".exe") ||
                containsAsciiCi(sample, ".bat") ||
                containsAsciiCi(sample, ".ps1") ||
                containsAsciiCi(sample, ".vbs") ||
                containsAsciiCi(sample, ".hta")
            )
        val hasMaliciousJsSink = hasJsToken && hasAutoTrigger && (
            containsAsciiCi(sample, "app.launchurl") ||
                containsAsciiCi(sample, "exportdataobject") ||
                containsAsciiCi(sample, "submitform") ||
                containsAsciiCi(sample, "util.printf") ||
                containsAsciiCi(sample, "eval(") ||
                containsAsciiCi(sample, "unescape(") ||
                containsAsciiCi(sample, "fromcharcode") ||
                containsAsciiCi(sample, "activexobject") ||
                containsAsciiCi(sample, "wscript.shell") ||
                containsAsciiCi(sample, "powershell") ||
                containsAsciiCi(sample, "cmd.exe")
            )
        if (hasMaliciousLaunchCmd || hasMaliciousJsSink) {
            return SignatureMatch(
                key = "dl:pdf_act:${lower.hashCode()}",
                name = "سند پی دی اف حاوی اسکریپت یا فرمان مخرب ($fname)",
                category = "malicious_download",
                severity = "critical",
                detail = "فایل پی دی اف حاوی اسکریپت یا فایل اجرایی با اجرای خودکار است.",
            )
        }
        val tailText = String(tailSample, Charsets.ISO_8859_1).lowercase()
        val lastEof = tailText.lastIndexOf("%%eof")
        if (lastEof >= 0 && lastEof + 64 < tailSample.size &&
            containsBinderOrPayloadBytes(tailSample, lastEof + 5)
        ) {
            return SignatureMatch(
                key = "dl:pdf_eof:${lower.hashCode()}",
                name = "فایل چسبیده شده در انتهای سند پی دی اف ($fname)",
                category = "malicious_download",
                severity = "critical",
                detail = "داده مخفی شده پس از پایان رسمی سند پی دی اف شناسایی شد.",
            )
        }
        return null
    }

    private fun hasHiddenPayloadEntriesInApk(
        apkFile: File,
        allowBenignAssetJarDex: Boolean = false,
    ): Boolean {
        return runCatching {
            var count = 0
            ZipInputStream(FileInputStream(apkFile)).use { zis ->
                while (count < 1500) {
                    val entry = zis.nextEntry ?: break
                    count++
                    val eLower = entry.name.lowercase()
                    if (!entry.isDirectory) {
                        val safeSdkAsset = allowBenignAssetJarDex ||
                            eLower.startsWith("assets/dexopt/") ||
                            eLower.startsWith("assets/flutter_assets/") ||
                            eLower.startsWith("assets/webkit/") ||
                            eLower.startsWith("assets/prof/") ||
                            eLower.startsWith("assets/bin/") ||
                            eLower.startsWith("assets/tbs/") ||
                            eLower.startsWith("assets/hms/") ||
                            eLower.startsWith("assets/dynamic/")
                        val inHiddenAssetDir = eLower.startsWith("assets/") || eLower.startsWith("res/raw/")
                        if (inHiddenAssetDir && (eLower.endsWith(".apk") || eLower.endsWith(".exe"))) {
                            return@use true
                        }
                        if (inHiddenAssetDir && !safeSdkAsset &&
                            (eLower.endsWith(".dex") || eLower.endsWith(".jar"))
                        ) {
                            return@use true
                        }
                        if (eLower.contains("craxsrat") ||
                            eLower.contains("spynote") ||
                            eLower.contains("spymax") ||
                            eLower.contains("ahmyth") ||
                            eLower.contains("cypherrat") ||
                            eLower.contains("eaglespy")
                        ) {
                            return@use true
                        }
                    }
                    zis.closeEntry()
                }
                false
            }
        }.getOrDefault(false)
    }

    private fun inspectDownloadedApk(
        context: Context,
        file: File,
        selfPkg: String,
    ): SignatureMatch? {
        if (isProtectedSystemPath(file.absolutePath)) {
            return null
        }
        val fname = file.name
        val lower = fname.lowercase()
        val pm = context.packageManager
        if (isPlatformSignedArchive(pm, file.absolutePath)) {
            return null
        }
        val flags = PackageManager.GET_PERMISSIONS or PackageManager.GET_SERVICES or PackageManager.GET_RECEIVERS
        val pkgInfo = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageArchiveInfo(
                    file.absolutePath,
                    PackageManager.PackageInfoFlags.of(flags.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(file.absolutePath, flags)
            }
        }.getOrNull()

        var checkHiddenDropper = false
        if (pkgInfo != null) {
            val pkgName = pkgInfo.packageName ?: ""
            if (pkgName == selfPkg ||
                pkgName.startsWith("ir.umbrella.") ||
                pkgName == "android"
            ) {
                return null
            }
            val installedApp = runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pm.getApplicationInfo(pkgName, PackageManager.ApplicationInfoFlags.of(0L))
                } else {
                    @Suppress("DEPRECATION")
                    pm.getApplicationInfo(pkgName, 0)
                }
            }.getOrNull()
            if (installedApp != null && isProtectedSystemApp(context, pm, installedApp)) {
                return null
            }
            val appInfo = pkgInfo.applicationInfo
            val label = if (appInfo != null) {
                appInfo.sourceDir = file.absolutePath
                appInfo.publicSourceDir = file.absolutePath
                runCatching { pm.getApplicationLabel(appInfo).toString() }.getOrDefault(pkgName)
            } else {
                pkgName
            }
            val perms = pkgInfo.requestedPermissions?.toSet() ?: emptySet()
            val hasA11yService = pkgInfo.services?.any {
                it.permission == Manifest.permission.BIND_ACCESSIBILITY_SERVICE
            } == true
            val hasDeviceAdmin = pkgInfo.receivers?.any {
                it.permission == Manifest.permission.BIND_DEVICE_ADMIN
            } == true
            val hasSms = perms.contains(Manifest.permission.READ_SMS) ||
                perms.contains(Manifest.permission.RECEIVE_SMS) ||
                perms.contains(Manifest.permission.SEND_SMS)
            val hasOverlay = perms.contains(Manifest.permission.SYSTEM_ALERT_WINDOW)
            val hasMicOrCam = perms.contains(Manifest.permission.RECORD_AUDIO) ||
                perms.contains(Manifest.permission.CAMERA)
            val hasInstallPerm = perms.contains(Manifest.permission.REQUEST_INSTALL_PACKAGES)

            val knownHit = matchKnownPackageOrLabel(
                pkgName,
                "$label $lower",
                selfPkg,
                includeAmbiguousFamilies = !isTrustedOfficialAppPackage(pkgName.lowercase()) &&
                    (hasA11yService || hasDeviceAdmin || hasSms || hasInstallPerm),
            )
            if (knownHit != null) {
                return knownHit.copy(
                    key = "${knownHit.key}:apk:${lower.hashCode()}",
                    name = "${knownHit.name} (فایل نصبی)",
                    detail = "فایل نصبی مخرب یا ناسازگار روی حافظه دستگاه یافت شد.",
                )
            }

            if (hasA11yService &&
                ((hasDeviceAdmin && (hasSms || hasOverlay || hasMicOrCam)) ||
                    (hasOverlay && hasSms && (hasMicOrCam || hasInstallPerm)))
            ) {
                return SignatureMatch(
                    key = "dl:apk_rat:${lower.hashCode()}",
                    name = "فایل نصبی تروجانی با دسترسی کنترل کامل ($fname)",
                    category = "malicious_download",
                    severity = "critical",
                    detail = "این فایل نصبی ترکیبی بسیار پرخطر از سرویس دسترسی پذیری، مدیر دستگاه، پیامک یا روکش صفحه را درخواست می کند.",
                )
            }
            checkHiddenDropper = !isTrustedOfficialAppPackage(pkgName.lowercase()) &&
                (hasA11yService || hasDeviceAdmin || (hasInstallPerm && (hasSms || hasOverlay)))
        } else {
            val nameHit = matchKnownPackageOrLabel(
                lower,
                lower,
                selfPkg,
                includeAmbiguousFamilies = false,
            )
            if (nameHit != null) {
                return nameHit.copy(
                    key = "${nameHit.key}:apk:${lower.hashCode()}",
                    name = "${nameHit.name} (فایل نصبی)",
                    detail = "فایل نصبی مخرب یا ناسازگار روی حافظه دستگاه یافت شد.",
                )
            }
        }

        val trustedOfficialApk = isTrustedOfficialAppPackage((pkgInfo?.packageName ?: "").lowercase())
        if (checkHiddenDropper &&
            hasHiddenPayloadEntriesInApk(file, allowBenignAssetJarDex = trustedOfficialApk)
        ) {
            return SignatureMatch(
                key = "dl:apk_dropper:${lower.hashCode()}",
                name = "فایل نصبی حاوی برنامه یا کد مخفی ($fname)",
                category = "malicious_download",
                severity = "critical",
                detail = "درون منابع این فایل نصبی، کد یا برنامه اجرایی پنهان شده یافت شد.",
            )
        }
        return null
    }

    private fun inspectInstalledAppBehavioralRisk(
        context: Context,
        pm: PackageManager,
        app: ApplicationInfo,
        label: String,
        enabledA11y: String,
    ): SignatureMatch? {
        if (isProtectedSystemApp(context, pm, app)) {
            return null
        }
        val pkg = app.packageName ?: return null
        val pkgLower = pkg.lowercase()
        if (pkgLower.startsWith("com.google.android.") ||
            pkgLower.startsWith("com.samsung.") ||
            pkgLower.startsWith("com.sec.") ||
            pkgLower.startsWith("com.miui.") ||
            pkgLower.startsWith("com.xiaomi.") ||
            pkgLower.startsWith("com.huawei.") ||
            pkgLower.startsWith("com.oppo.") ||
            pkgLower.startsWith("com.vivo.") ||
            pkgLower.startsWith("org.telegram.")
        ) {
            return null
        }

        val flags = PackageManager.GET_PERMISSIONS or PackageManager.GET_SERVICES or PackageManager.GET_RECEIVERS
        val pkgInfo = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(flags.toLong()))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(pkg, flags)
            }
        }.getOrNull() ?: return null

        val perms = pkgInfo.requestedPermissions?.toSet() ?: emptySet()
        val hasA11y = pkgInfo.services?.any {
            it.permission == Manifest.permission.BIND_ACCESSIBILITY_SERVICE
        } == true
        val hasDeviceAdmin = pkgInfo.receivers?.any {
            it.permission == Manifest.permission.BIND_DEVICE_ADMIN
        } == true
        val hasSms = perms.contains(Manifest.permission.READ_SMS) ||
            perms.contains(Manifest.permission.RECEIVE_SMS) ||
            perms.contains(Manifest.permission.SEND_SMS)
        val hasOverlay = perms.contains(Manifest.permission.SYSTEM_ALERT_WINDOW)
        val hasMicOrCam = perms.contains(Manifest.permission.RECORD_AUDIO) ||
            perms.contains(Manifest.permission.CAMERA)
        val hasInstallPerm = perms.contains(Manifest.permission.REQUEST_INSTALL_PACKAGES)

        if (!hasA11y && !(hasInstallPerm && hasSms)) {
            return null
        }

        val installer = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                pm.getInstallSourceInfo(pkg).installingPackageName ?: ""
            } else {
                @Suppress("DEPRECATION")
                pm.getInstallerPackageName(pkg) ?: ""
            }
        }.getOrDefault("").lowercase()
        val trustedStore = isTrustedAppInstaller(installer)

        if (isTrustedOfficialAppPackage(pkgLower) && !(hasA11y && hasDeviceAdmin)) {
            return null
        }

        if (!trustedStore) {
            val ambigHit = matchKnownPackageOrLabel(
                pkg,
                label,
                context.packageName,
                includeAmbiguousFamilies = true,
            )
            if (ambigHit != null && ambigHit.category == "malware") {
                return ambigHit
            }
        }

        if (!trustedStore && hasA11y && hasDeviceAdmin && (hasSms || hasOverlay || hasMicOrCam)) {
            return SignatureMatch(
                key = "malware:rat_behav:${pkgLower.hashCode()}",
                name = "$label (تروجان با دسترسی کامل)",
                category = "malware",
                severity = "critical",
                detail = "اپلیکیشن خارج از فروشگاه رسمی با ترکیب خطرناک دسترسی پذیری، مدیر دستگاه و پیامک یا روکش صفحه شناسایی شد.",
            )
        }

        val isA11yActive = enabledA11y.contains(pkgLower)
        if (!trustedStore && (isA11yActive || hasInstallPerm) && (hasSms || hasOverlay)) {
            val srcPath = app.sourceDir
            if (!srcPath.isNullOrBlank()) {
                val srcFile = File(srcPath)
                if (srcFile.exists() && srcFile.isFile) {
                    val lastUpd = pkgInfo.lastUpdateTime
                    val cached = apkDropperCache[pkg]
                    val hiddenDropper = if (cached != null && cached.first == lastUpd) {
                        cached.second
                    } else {
                        val detected = hasHiddenPayloadEntriesInApk(srcFile)
                        if (apkDropperCache.size >= MAX_LABEL_CACHE_ENTRIES) {
                            apkDropperCache.clear()
                        }
                        apkDropperCache[pkg] = lastUpd to detected
                        detected
                    }
                    if (hiddenDropper) {
                        return SignatureMatch(
                            key = "malware:apk_dropper:${pkgLower.hashCode()}",
                            name = "$label (نصب کننده بدافزار)",
                            category = "malware",
                            severity = "critical",
                            detail = "درون فایل نصبی این برنامه، برنامه مخفی پنهان شده به همراه مجوزهای حساس شناسایی شد.",
                        )
                    }
                }
            }
        }
        return null
    }

    private fun hasPeHeaderAt(buf: ByteArray, offset: Int): Boolean {
        if (offset < 0 || offset + 0x40 > buf.size) return false
        if (buf[offset] != 0x4D.toByte() || buf[offset + 1] != 0x5A.toByte()) return false
        val peRel = (buf[offset + 0x3C].toInt() and 0xFF) or
            ((buf[offset + 0x3D].toInt() and 0xFF) shl 8) or
            ((buf[offset + 0x3E].toInt() and 0xFF) shl 16) or
            ((buf[offset + 0x3F].toInt() and 0xFF) shl 24)
        if (peRel < 0x20 || peRel > 0x2000) return false
        val pe = offset + peRel
        if (pe + 26 > buf.size) return false
        if (buf[pe] != 'P'.code.toByte() ||
            buf[pe + 1] != 'E'.code.toByte() ||
            buf[pe + 2] != 0.toByte() ||
            buf[pe + 3] != 0.toByte()
        ) {
            return false
        }
        val machine = (buf[pe + 4].toInt() and 0xFF) or ((buf[pe + 5].toInt() and 0xFF) shl 8)
        if (machine !in intArrayOf(0x014C, 0x8664, 0xAA64, 0x01C0, 0x01C4)) return false
        val numSections = (buf[pe + 6].toInt() and 0xFF) or ((buf[pe + 7].toInt() and 0xFF) shl 8)
        if (numSections !in 1..96) return false
        val optHdrSize = (buf[pe + 20].toInt() and 0xFF) or ((buf[pe + 21].toInt() and 0xFF) shl 8)
        if (optHdrSize < 96) return false
        val optMagic = (buf[pe + 24].toInt() and 0xFF) or ((buf[pe + 25].toInt() and 0xFF) shl 8)
        return optMagic == 0x010B || optMagic == 0x020B
    }

    private fun hasRloOrDoubleExtension(fname: String): Boolean {
        if (fname.any { it == '\u202E' || it == '\u202D' || it in '\u2066'..'\u2069' }) {
            return true
        }
        val lower = fname.lowercase()
        val dangerExts = listOf(".apk", ".exe", ".scr", ".bat", ".sh", ".vbs", ".js", ".hta", ".ps1", ".cmd", ".msi", ".dll", ".pif")
        val decoyExts = listOf(".jpg.", ".jpeg.", ".png.", ".gif.", ".webp.", ".pdf.", ".mp4.", ".mp3.", ".wav.", ".doc.", ".docx.", ".zip.", ".rar.")
        return dangerExts.any { lower.endsWith(it) } && decoyExts.any { lower.contains(it) }
    }

    private fun isValidZipEntryName(name: String): Boolean {
        if (name.isEmpty() || name.length > 512) return false
        for (ch in name) {
            val code = ch.code
            if (code < 0x20 || code == 0x7F || ch == '\uFFFD') {
                return false
            }
        }
        return true
    }

    private fun hasUnambiguousRatTokenInName(lowerEntry: String): Boolean {
        val strictNames = listOf(
            "spynote", "spymax", "craxsrat", "ahmyth", "cypherrat",
            "droidjack", "androrat", "eaglespy", "xworm", "asyncrat",
            "njrat", "remcos", "nanocore", "darkcomet", "dcrat",
            "lummastealer", "vidarstealer", "redlinestealer", "agenttesla",
            "cobaltstrike", "meterpreter",
        )
        return strictNames.any { tok -> containsIdentifierToken(lowerEntry, tok) || lowerEntry.contains(tok) }
    }

    private fun isArchiveEntryPayloadMalicious(lowerEntry: String, bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        if (containsAsciiCi(bytes, "eicar-standard-antivirus-test-file")) return true
        if (lowerEntry.endsWith("vbaproject.bin")) {
            if (hasPeHeaderAt(bytes, 0)) return true
            val hasAutoExec = containsAsciiCi(bytes, "autoopen") ||
                containsAsciiCi(bytes, "auto_open") ||
                containsAsciiCi(bytes, "document_open") ||
                containsAsciiCi(bytes, "workbook_open") ||
                containsAsciiCi(bytes, "autoexec") ||
                containsAsciiCi(bytes, "shell(")
            val hasDropperApi = containsAsciiCi(bytes, "wscript.shell") ||
                containsAsciiCi(bytes, "urldownloadtofile") ||
                containsAsciiCi(bytes, "powershell") ||
                containsAsciiCi(bytes, "cmd.exe") ||
                containsAsciiCi(bytes, "mshta") ||
                containsAsciiCi(bytes, "adodb.stream") ||
                containsAsciiCi(bytes, "xmlhttp") ||
                containsAsciiCi(bytes, "frombase64string")
            return hasAutoExec && hasDropperApi
        }
        if (hasConfirmedDropperScriptText(bytes)) return true
        val isScriptOrWebEntry = lowerEntry.endsWith(".bat") || lowerEntry.endsWith(".cmd") ||
            lowerEntry.endsWith(".ps1") || lowerEntry.endsWith(".vbs") || lowerEntry.endsWith(".vbe") ||
            lowerEntry.endsWith(".js") || lowerEntry.endsWith(".jse") || lowerEntry.endsWith(".wsf") ||
            lowerEntry.endsWith(".wsh") || lowerEntry.endsWith(".hta") || lowerEntry.endsWith(".sh") ||
            lowerEntry.endsWith(".html") || lowerEntry.endsWith(".htm") ||
            lowerEntry.endsWith(".url") || lowerEntry.endsWith(".lnk") || lowerEntry.endsWith(".svg")
        if (isScriptOrWebEntry) {
            return (containsAsciiCi(bytes, "frombase64string") &&
                (containsAsciiCi(bytes, "invoke-expression") || containsAsciiCi(bytes, "iex("))) ||
                containsAsciiCi(bytes, "eval(atob(") ||
                containsAsciiCi(bytes, "ms-msdt:") ||
                containsAsciiCi(bytes, "search-ms:") ||
                containsAsciiCi(bytes, "grabify.link") ||
                containsAsciiCi(bytes, "iplogger.org") ||
                containsAsciiCi(bytes, "iplogger.com") ||
                (containsAsciiCi(bytes, "powershell") &&
                    (containsAsciiCi(bytes, "-enc") || containsAsciiCi(bytes, "downloadstring") ||
                        containsAsciiCi(bytes, "invoke-webrequest")))
        }
        val isExecEntry = lowerEntry.endsWith(".exe") || lowerEntry.endsWith(".scr") ||
            lowerEntry.endsWith(".pif") || lowerEntry.endsWith(".com") ||
            lowerEntry.endsWith(".dll") || lowerEntry.endsWith(".msi") || lowerEntry.endsWith(".apk")
        if (isExecEntry) {
            val ratMarkers = listOf(
                "xworm", "asyncrat", "remcos", "njrat", "lummastealer",
                "agenttesla", "nanocore", "darkcomet", "cobaltstrike",
                "meterpreter", "spynote", "craxsrat", "ahmyth",
            )
            return ratMarkers.any { containsAsciiCi(bytes, it) }
        }
        // Disguised executable pretending to be doc/image/text inside archive
        val isDocOrMediaEntry = lowerEntry.endsWith(".jpg") || lowerEntry.endsWith(".jpeg") ||
            lowerEntry.endsWith(".png") || lowerEntry.endsWith(".gif") ||
            lowerEntry.endsWith(".webp") || lowerEntry.endsWith(".pdf") ||
            lowerEntry.endsWith(".txt") || lowerEntry.endsWith(".csv") ||
            lowerEntry.endsWith(".doc") || lowerEntry.endsWith(".docx")
        if (isDocOrMediaEntry) {
            return hasPeHeaderAt(bytes, 0) || hasElfHeaderAt(bytes, 0) || hasDexHeaderAt(bytes, 0)
        }
        return false
    }

    private fun isDangerousArchiveEntry(
        lowerEntry: String,
        isOfficeOpenXml: Boolean,
        entryBytes: ByteArray? = null,
        strictMacro: Boolean = false,
    ): Boolean {
        if (lowerEntry.isBlank() || lowerEntry.endsWith("/")) return false
        if (hasRloOrDoubleExtension(lowerEntry)) return true
        if (hasUnambiguousRatTokenInName(lowerEntry)) return true
        if (isOfficeOpenXml) {
            val officeBadExts = listOf(
                ".apk", ".exe", ".scr", ".pif", ".com", ".bat", ".cmd",
                ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh", ".ps1", ".hta", ".msi", ".lnk", ".dll", ".sh", ".jar",
            )
            if (officeBadExts.any { lowerEntry.endsWith(it) }) return true
            if (lowerEntry.endsWith("vbaproject.bin")) {
                return strictMacro ||
                    (entryBytes != null && isArchiveEntryPayloadMalicious(lowerEntry, entryBytes))
            }
            return false
        }
        if (entryBytes != null && isArchiveEntryPayloadMalicious(lowerEntry, entryBytes)) {
            return true
        }
        return false
    }

    private fun inspectZipStreamForPayloads(
        stream: InputStream,
        isOfficeOpenXml: Boolean,
        strictMacro: Boolean = false,
    ): String? {
        return runCatching {
            ZipInputStream(stream).use { zis ->
                var count = 0
                val chunk = ByteArray(16384)
                while (count < 2500) {
                    val entry = zis.nextEntry ?: break
                    count++
                    val entryName = entry.name ?: ""
                    val lowerEntry = entryName.lowercase()
                    if (!entry.isDirectory && isValidZipEntryName(entryName)) {
                        if (isDangerousArchiveEntry(lowerEntry, isOfficeOpenXml, null, strictMacro)) {
                            return@use entryName
                        }
                        val shouldReadContent = lowerEntry.endsWith("vbaproject.bin") ||
                            lowerEntry.endsWith(".bat") || lowerEntry.endsWith(".cmd") ||
                            lowerEntry.endsWith(".ps1") || lowerEntry.endsWith(".vbs") ||
                            lowerEntry.endsWith(".vbe") || lowerEntry.endsWith(".js") ||
                            lowerEntry.endsWith(".jse") || lowerEntry.endsWith(".wsf") ||
                            lowerEntry.endsWith(".wsh") || lowerEntry.endsWith(".hta") ||
                            lowerEntry.endsWith(".sh") || lowerEntry.endsWith(".html") ||
                            lowerEntry.endsWith(".htm") || lowerEntry.endsWith(".url") ||
                            lowerEntry.endsWith(".lnk") || lowerEntry.endsWith(".svg") ||
                            lowerEntry.endsWith(".exe") || lowerEntry.endsWith(".scr") ||
                            lowerEntry.endsWith(".pif") || lowerEntry.endsWith(".com") ||
                            lowerEntry.endsWith(".dll") || lowerEntry.endsWith(".msi") ||
                            lowerEntry.endsWith(".apk") || lowerEntry.endsWith(".txt") ||
                            lowerEntry.endsWith(".jpg") || lowerEntry.endsWith(".jpeg") ||
                            lowerEntry.endsWith(".png") || lowerEntry.endsWith(".pdf")
                        if (shouldReadContent) {
                            val out = ByteArrayOutputStream()
                            var totalRead = 0
                            while (totalRead < 256 * 1024) {
                                val r = zis.read(chunk, 0, minOf(chunk.size, 256 * 1024 - totalRead))
                                if (r <= 0) break
                                out.write(chunk, 0, r)
                                totalRead += r
                            }
                            val entryBytes = out.toByteArray()
                            if (isDangerousArchiveEntry(lowerEntry, isOfficeOpenXml, entryBytes, strictMacro)) {
                                return@use entryName
                            }
                        }
                    }
                    zis.closeEntry()
                }
                ""
            }
        }.getOrNull()
    }

    private fun inspectZipBufferForPayloads(
        buf: ByteArray,
        isOfficeOpenXml: Boolean,
        strictMacro: Boolean = false,
    ): String? {
        if (buf.size < 22) return null
        val validMethods = setOf(0, 8, 9, 12, 14, 93, 98, 99)

        // 1. Prefer Central Directory (uncompressed metadata via EOCD PK\x05\x06) when tail is in buffer
        val minEocd = (buf.size - 65558).coerceAtLeast(0)
        var eocdPos = -1
        for (p in (buf.size - 22) downTo minEocd) {
            if (buf[p] == 'P'.code.toByte() && buf[p + 1] == 'K'.code.toByte() &&
                buf[p + 2] == 0x05.toByte() && buf[p + 3] == 0x06.toByte()
            ) {
                eocdPos = p
                break
            }
        }
        if (eocdPos >= 0) {
            val cdSize = ((buf[eocdPos + 12].toInt() and 0xFF) or
                ((buf[eocdPos + 13].toInt() and 0xFF) shl 8) or
                ((buf[eocdPos + 14].toInt() and 0xFF) shl 16) or
                ((buf[eocdPos + 15].toInt() and 0xFF) shl 24)).toLong() and 0xFFFFFFFFL
            val cdStart = if (cdSize in 46L..eocdPos.toLong()) (eocdPos - cdSize.toInt()) else -1
            if (cdStart >= 0) {
                var cur = cdStart
                var count = 0
                while (cur + 46 <= eocdPos && count < 4000) {
                    if (buf[cur] != 'P'.code.toByte() || buf[cur + 1] != 'K'.code.toByte() ||
                        buf[cur + 2] != 0x01.toByte() || buf[cur + 3] != 0x02.toByte()
                    ) {
                        break
                    }
                    count++
                    val nameLen = (buf[cur + 28].toInt() and 0xFF) or ((buf[cur + 29].toInt() and 0xFF) shl 8)
                    val extraLen = (buf[cur + 30].toInt() and 0xFF) or ((buf[cur + 31].toInt() and 0xFF) shl 8)
                    val commentLen = (buf[cur + 32].toInt() and 0xFF) or ((buf[cur + 33].toInt() and 0xFF) shl 8)
                    val nextOff = cur + 46 + nameLen + extraLen + commentLen
                    if (nextOff > eocdPos) break
                    if (nameLen in 1..512) {
                        val entryName = String(buf, cur + 46, nameLen, Charsets.UTF_8)
                        if (isValidZipEntryName(entryName) &&
                            isDangerousArchiveEntry(entryName.lowercase(), isOfficeOpenXml, null, strictMacro)
                        ) {
                            return entryName
                        }
                    }
                    cur = nextOff
                }
                if (count > 0) return null
            }
        }

        // 2. Fallback: validated sequential/header Local File Headers (PK\x03\x04)
        var i = 0
        while (i + 30 < buf.size) {
            if (buf[i] == 'P'.code.toByte() && buf[i + 1] == 'K'.code.toByte() &&
                buf[i + 2] == 0x03.toByte() && buf[i + 3] == 0x04.toByte()
            ) {
                val verNeeded = (buf[i + 4].toInt() and 0xFF) or ((buf[i + 5].toInt() and 0xFF) shl 8)
                val flags = (buf[i + 6].toInt() and 0xFF) or ((buf[i + 7].toInt() and 0xFF) shl 8)
                val method = (buf[i + 8].toInt() and 0xFF) or ((buf[i + 9].toInt() and 0xFF) shl 8)
                val compSize = ((buf[i + 18].toInt() and 0xFF) or
                    ((buf[i + 19].toInt() and 0xFF) shl 8) or
                    ((buf[i + 20].toInt() and 0xFF) shl 16) or
                    ((buf[i + 21].toInt() and 0xFF) shl 24)).toLong() and 0xFFFFFFFFL
                val nameLen = (buf[i + 26].toInt() and 0xFF) or ((buf[i + 27].toInt() and 0xFF) shl 8)
                val extraLen = (buf[i + 28].toInt() and 0xFF) or ((buf[i + 29].toInt() and 0xFF) shl 8)
                if (verNeeded in 10..63 && method in validMethods &&
                    nameLen in 1..512 && extraLen <= 4096 && i + 30 + nameLen <= buf.size
                ) {
                    val entryName = String(buf, i + 30, nameLen, Charsets.UTF_8)
                    if (isValidZipEntryName(entryName)) {
                        val dataStart = i + 30 + nameLen + extraLen
                        val storedBytes = if (method == 0 && compSize in 1L..(512L * 1024L) &&
                            dataStart.toLong() + compSize <= buf.size.toLong()
                        ) {
                            buf.copyOfRange(dataStart, dataStart + compSize.toInt())
                        } else {
                            null
                        }
                        if (isDangerousArchiveEntry(entryName.lowercase(), isOfficeOpenXml, storedBytes, strictMacro)) {
                            return entryName
                        }
                        if ((flags and 0x08) == 0 && compSize > 0L &&
                            dataStart.toLong() + compSize <= buf.size.toLong()
                        ) {
                            i = dataStart + compSize.toInt()
                            continue
                        }
                    }
                }
            }
            i++
        }
        return null
    }

    private fun candidateWatchDirectories(context: Context, quick: Boolean = false): List<File> {
        val publicDownloads = runCatching {
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        }.getOrNull()
        val extStorage = runCatching { Environment.getExternalStorageDirectory() }.getOrNull()
        if (quick) {
            return listOfNotNull(
                context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
                publicDownloads,
                publicDownloads?.let { File(it, "Telegram") },
                extStorage?.let { File(it, "Telegram/Telegram Documents") },
                extStorage?.let { File(it, "Telegram/Telegram Images") },
                extStorage?.let { File(it, "Telegram/Telegram Video") },
                runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES) }.getOrNull(),
                runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES) }.getOrNull(),
            )
        }
        return listOfNotNull(
            context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
            publicDownloads,
            publicDownloads?.let { File(it, "Telegram") },
            extStorage?.let { File(it, "Telegram/Telegram Images") },
            extStorage?.let { File(it, "Telegram/Telegram Documents") },
            extStorage?.let { File(it, "Telegram/Telegram Audio") },
            extStorage?.let { File(it, "Telegram/Telegram Video") },
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES) }.getOrNull(),
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES) }.getOrNull(),
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC) }.getOrNull(),
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS) }.getOrNull(),
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM) }.getOrNull(),
        )
    }

    private val activeObservers = mutableListOf<FileObserver>()
    private val observerHandler = Handler(Looper.getMainLooper())
    private var observerRunnable: Runnable? = null

    fun startFileObservers(onChanged: (String) -> Unit): Boolean {
        stopFileObservers()
        val publicDownloads = runCatching {
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        }.getOrNull()
        val extStorage = runCatching { Environment.getExternalStorageDirectory() }.getOrNull()
        val dirs = listOfNotNull(
            publicDownloads,
            publicDownloads?.let { File(it, "Telegram") },
            extStorage?.let { File(it, "Telegram/Telegram Images") },
            extStorage?.let { File(it, "Telegram/Telegram Documents") },
            extStorage?.let { File(it, "Telegram/Telegram Audio") },
            extStorage?.let { File(it, "Telegram/Telegram Video") },
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES) }.getOrNull(),
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES) }.getOrNull(),
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC) }.getOrNull(),
            runCatching { Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS) }.getOrNull(),
        ).distinctBy { it.absolutePath.lowercase() }

        val mask = FileObserver.CREATE or FileObserver.MOVED_TO or FileObserver.CLOSE_WRITE
        for (dir in dirs) {
            if (!dir.exists() || !dir.isDirectory) continue
            runCatching {
                val handleEvent = { relativePath: String? ->
                    val name = relativePath.orEmpty()
                    val lower = name.lowercase()
                    if (name.isNotBlank() &&
                        !lower.endsWith(".tmp") &&
                        !lower.endsWith(".crdownload") &&
                        !lower.endsWith(".part")
                    ) {
                        val full = File(dir, name).absolutePath
                        observerHandler.post {
                            observerRunnable?.let { observerHandler.removeCallbacks(it) }
                            val r = Runnable { onChanged(full) }
                            observerRunnable = r
                            observerHandler.postDelayed(r, 650L)
                        }
                    }
                }
                val obs: FileObserver = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    object : FileObserver(dir, mask) {
                        override fun onEvent(event: Int, path: String?) = handleEvent(path)
                    }
                } else {
                    @Suppress("DEPRECATION")
                    object : FileObserver(dir.absolutePath, mask) {
                        override fun onEvent(event: Int, path: String?) = handleEvent(path)
                    }
                }
                obs.startWatching()
                activeObservers.add(obs)
            }
        }
        return activeObservers.isNotEmpty()
    }

    fun stopFileObservers() {
        observerRunnable?.let { observerHandler.removeCallbacks(it) }
        observerRunnable = null
        for (obs in activeObservers) {
            runCatching { obs.stopWatching() }
        }
        activeObservers.clear()
    }

    private fun collectFilesBounded(
        root: File,
        depth: Int,
        maxDepth: Int,
        maxFiles: Int,
        out: MutableList<File>,
    ) {
        if (out.size >= maxFiles || depth > maxDepth) return
        val children = runCatching { root.listFiles() }.getOrNull() ?: return
        val subdirs = mutableListOf<File>()
        for (child in children) {
            val lower = child.name.lowercase()
            if (child.isDirectory) {
                if (depth < maxDepth &&
                    lower != ".git" &&
                    lower != "node_modules" &&
                    !lower.startsWith(".trash")
                ) {
                    subdirs.add(child)
                }
                continue
            }
            if (child.isFile) {
                out.add(child)
                if (out.size >= maxFiles) break
            }
        }
        for (sub in subdirs) {
            if (out.size >= maxFiles) break
            collectFilesBounded(sub, depth + 1, maxDepth, maxFiles, out)
        }
    }

    private data class SafDocumentEntry(
        val docUri: Uri,
        val name: String,
        val size: Long,
        val lastModified: Long,
        val supportsDelete: Boolean,
    )

    private fun readSafSampleBytes(context: Context, docUri: Uri, limitBytes: Int = 2 * 1024 * 1024): ByteArray {
        return runCatching {
            context.contentResolver.openInputStream(docUri)?.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(16384)
                var remaining = limitBytes
                while (remaining > 0) {
                    val toRead = remaining.coerceAtMost(buf.size)
                    val r = input.read(buf, 0, toRead)
                    if (r <= 0) break
                    out.write(buf, 0, r)
                    remaining -= r
                }
                out.toByteArray()
            } ?: ByteArray(0)
        }.getOrDefault(ByteArray(0))
    }

    private fun readSafHeadAndTailBytes(
        context: Context,
        docUri: Uri,
        totalSize: Long,
        headBytes: Int = 256 * 1024,
        tailBytes: Int = 512 * 1024,
    ): ByteArray {
        if (totalSize <= 0L) return ByteArray(0)
        val maxCombined = headBytes.toLong() + tailBytes.toLong()
        if (totalSize <= maxCombined) {
            return readSafSampleBytes(context, docUri, totalSize.toInt())
        }
        return runCatching {
            context.contentResolver.openFileDescriptor(docUri, "r")?.use { pfd ->
                FileInputStream(pfd.fileDescriptor).use { fis ->
                    val channel = fis.channel
                    val head = ByteArray(headBytes)
                    val headLen = fis.read(head).coerceAtLeast(0)
                    channel.position(totalSize - tailBytes.toLong())
                    val tail = ByteArray(tailBytes)
                    var tailLen = 0
                    while (tailLen < tailBytes) {
                        val r = fis.read(tail, tailLen, tailBytes - tailLen)
                        if (r <= 0) break
                        tailLen += r
                    }
                    val combined = ByteArray(headLen + tailLen)
                    System.arraycopy(head, 0, combined, 0, headLen)
                    System.arraycopy(tail, 0, combined, headLen, tailLen)
                    combined
                }
            } ?: readSafSampleBytes(context, docUri, headBytes + tailBytes)
        }.getOrDefault(readSafSampleBytes(context, docUri, headBytes + tailBytes))
    }

    private fun safFileSha256(context: Context, docUri: Uri): String {
        return runCatching {
            val md = MessageDigest.getInstance("SHA-256")
            context.contentResolver.openInputStream(docUri)?.use { input ->
                val buf = ByteArray(16384)
                var total = 0L
                while (total < 16L * 1024L * 1024L) {
                    val r = input.read(buf)
                    if (r <= 0) break
                    md.update(buf, 0, r)
                    total += r
                }
            }
            md.digest().joinToString("") { "%02x".format(it) }
        }.getOrDefault("")
    }

    private fun safDocumentExists(context: Context, docUri: Uri): Boolean {
        return runCatching {
            context.contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
                null,
                null,
                null,
            )?.use { it.moveToFirst() } == true
        }.getOrDefault(false)
    }

    private fun collectSafDocumentsBounded(
        context: Context,
        treeUri: Uri,
        docId: String,
        depth: Int,
        maxDepth: Int,
        maxFiles: Int,
        out: MutableList<SafDocumentEntry>,
    ) {
        if (out.size >= maxFiles || depth > maxDepth) return
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            DocumentsContract.Document.COLUMN_FLAGS,
        )
        val subdirs = mutableListOf<String>()
        runCatching {
            context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                val flagsIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS)
                while (cursor.moveToNext()) {
                    if (idIdx < 0) continue
                    val childId = cursor.getString(idIdx) ?: continue
                    val childName = if (nameIdx >= 0) cursor.getString(nameIdx) ?: "" else ""
                    val childMime = if (mimeIdx >= 0) cursor.getString(mimeIdx) ?: "" else ""
                    val childSize = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                    val childMod = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx) else 0L
                    val docFlags = if (flagsIdx >= 0 && !cursor.isNull(flagsIdx)) cursor.getInt(flagsIdx) else DocumentsContract.Document.FLAG_SUPPORTS_DELETE
                    val supportsDelete = (docFlags and DocumentsContract.Document.FLAG_SUPPORTS_DELETE) != 0
                    val lower = childName.lowercase()
                    val childIdLower = childId.lowercase()
                    if (isProtectedSystemPath(childIdLower) ||
                        childIdLower.contains("android/obb") ||
                        childIdLower.contains("android/data/com.android.")
                    ) {
                        continue
                    }
                    if (childMime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        if (depth < maxDepth &&
                            lower != ".git" &&
                            lower != "node_modules" &&
                            !lower.startsWith(".trash")
                        ) {
                            subdirs.add(childId)
                        }
                        continue
                    }
                    if (childName.isBlank()) continue
                    val childUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                    out.add(
                        SafDocumentEntry(
                            docUri = childUri,
                            name = childName,
                            size = childSize,
                            lastModified = childMod,
                            supportsDelete = supportsDelete,
                        ),
                    )
                    if (out.size >= maxFiles) break
                }
            }
        }
        for (subId in subdirs) {
            if (out.size >= maxFiles) break
            collectSafDocumentsBounded(context, treeUri, subId, depth + 1, maxDepth, maxFiles, out)
        }
    }

    private fun inspectImageTailBuffer(sample: ByteArray, fname: String, lower: String): SignatureMatch? {
        if (lower.endsWith(".png")) {
            val iendSig = byteArrayOf(
                'I'.code.toByte(), 'E'.code.toByte(), 'N'.code.toByte(), 'D'.code.toByte(),
            )
            for (pos in (sample.size - 8) downTo 8) {
                if (sample[pos] == iendSig[0] && sample[pos + 1] == iendSig[1] &&
                    sample[pos + 2] == iendSig[2] && sample[pos + 3] == iendSig[3]
                ) {
                    val afterEof = pos + 8
                    if (afterEof < sample.size) {
                        var firstNz = afterEof
                        while (firstNz < sample.size && sample[firstNz] == 0.toByte()) firstNz++
                        if (sample.size - firstNz >= 16) {
                            val sub = sample.copyOfRange(firstNz, sample.size)
                            if (containsBinderOrPayloadBytes(sub, 0)) {
                                return SignatureMatch(
                                    key = "dl:png_eof:${lower.hashCode()}",
                                    name = "تصویر پی ان جی با فایل چسبیده شده ($fname)",
                                    category = "malicious_download",
                                    severity = "critical",
                                    detail = "فایل اجرایی، آرشیو یا داده مخرب پس از پایان تصویر پی ان جی شناسایی شد.",
                                )
                            }
                        }
                    }
                    break
                }
            }
        } else if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) {
            for (pos in (sample.size - 2) downTo 12) {
                if (sample[pos] == 0xFF.toByte() && sample[pos + 1] == 0xD9.toByte()) {
                    var firstNz = pos + 2
                    while (firstNz < sample.size && sample[firstNz] == 0.toByte()) firstNz++
                    if (sample.size - firstNz >= 64) {
                        val sub = sample.copyOfRange(firstNz, sample.size)
                        if (!isSafeMotionPhotoTrailer(sub) &&
                            containsBinderOrPayloadBytes(sub, 0)
                        ) {
                            return SignatureMatch(
                                key = "dl:jpg_eoi:${lower.hashCode()}",
                                name = "تصویر جپگ با فایل چسبیده شده ($fname)",
                                category = "malicious_download",
                                severity = "critical",
                                detail = "فایل اجرایی، آرشیو یا بدافزار چسبیده به انتهای تصویر جپگ شناسایی شد.",
                            )
                        }
                    }
                    break
                }
            }
        }
        return null
    }

    private fun readTailBytes(file: File, tailBytes: Int = 1024 * 1024): ByteArray {
        return runCatching {
            val totalSize = file.length()
            if (totalSize <= 0L) return@runCatching ByteArray(0)
            if (totalSize <= tailBytes.toLong()) {
                return@runCatching readSampleBytes(file, totalSize.toInt())
            }
            val tail = ByteArray(tailBytes)
            RandomAccessFile(file, "r").use { raf ->
                raf.seek(totalSize - tailBytes.toLong())
                raf.readFully(tail)
            }
            tail
        }.getOrDefault(ByteArray(0))
    }

    private fun inspectDownloadedFile(context: Context, file: File, selfPkg: String): SignatureMatch? {
        if (isProtectedSystemPath(file.absolutePath)) {
            return null
        }
        val fname = file.name
        val lower = fname.lowercase()
        if (hasRloOrDoubleExtension(fname)) {
            return SignatureMatch(
                key = "dl:masq:${lower.hashCode()}",
                name = "فایل تروجانی با نام فریبنده ($fname)",
                category = "malicious_download",
                severity = "critical",
                detail = "این فایل با پسوند دوگانه یا کاراکتر تغییر جهت سعی در پنهان کردن فایل اجرایی یا نصبی به جای تصویر یا سند دارد.",
            )
        }
        if (lower.endsWith(".apk")) {
            return inspectDownloadedApk(context, file, selfPkg)
        }
        if (lower.endsWith(".png") || lower.endsWith(".jpg") || lower.endsWith(".jpeg") ||
            lower.endsWith(".bmp") || lower.endsWith(".gif") || lower.endsWith(".webp")
        ) {
            inspectImagePolyglotFile(file, fname, lower)?.let { return it }
        }
        return inspectDownloadedPayload(
            fname = fname,
            totalLength = file.length(),
            selfPkg = selfPkg,
            readHead = { readSampleBytes(file, 64 * 1024) },
            readSample = { limit -> readSampleBytes(file, limit) },
            readHeadAndTail = { head, tail -> readHeadAndTailBytes(file, head, tail) },
            readTail = { tail -> readTailBytes(file, tail) },
            openZipStream = { runCatching { FileInputStream(file) }.getOrNull() },
        )
    }

    private fun inspectSafDocument(context: Context, doc: SafDocumentEntry, selfPkg: String): SignatureMatch? {
        if (!doc.supportsDelete) {
            return null
        }
        return inspectDownloadedPayload(
            fname = doc.name,
            totalLength = doc.size,
            selfPkg = selfPkg,
            readHead = { readSafSampleBytes(context, doc.docUri, 64 * 1024) },
            readSample = { limit -> readSafSampleBytes(context, doc.docUri, limit) },
            readHeadAndTail = { head, tail -> readSafHeadAndTailBytes(context, doc.docUri, doc.size, head, tail) },
            readTail = { tail -> readSafHeadAndTailBytes(context, doc.docUri, doc.size, 0, tail) },
            openZipStream = { runCatching { context.contentResolver.openInputStream(doc.docUri) }.getOrNull() },
        )
    }

    private fun inspectDownloadedPayload(
        fname: String,
        totalLength: Long,
        selfPkg: String,
        readHead: () -> ByteArray,
        readSample: (Int) -> ByteArray,
        readHeadAndTail: (Int, Int) -> ByteArray,
        readTail: ((Int) -> ByteArray)? = null,
        openZipStream: (() -> InputStream?)? = null,
    ): SignatureMatch? {
        val lower = fname.lowercase()

        if (hasRloOrDoubleExtension(fname)) {
            return SignatureMatch(
                key = "dl:masq:${lower.hashCode()}",
                name = "فایل تروجانی با نام فریبنده ($fname)",
                category = "malicious_download",
                severity = "critical",
                detail = "این فایل با پسوند دوگانه یا کاراکتر تغییر جهت سعی در پنهان کردن فایل اجرایی یا نصبی به جای تصویر یا سند دارد.",
            )
        }

        if (lower.endsWith(".apk")) {
            val hit = matchKnownPackageOrLabel(lower, lower, selfPkg, includeAmbiguousFamilies = false)
            if (hit != null) {
                return hit.copy(
                    key = "${hit.key}:apk:${lower.hashCode()}",
                    name = "${hit.name} (فایل نصبی)",
                    detail = "فایل نصبی مخرب یا ناسازگار روی حافظه دستگاه یافت شد.",
                )
            }
            return null
        }

        val isImage = lower.endsWith(".jpg") || lower.endsWith(".jpeg") ||
            lower.endsWith(".png") || lower.endsWith(".gif") ||
            lower.endsWith(".webp") || lower.endsWith(".bmp") ||
            lower.endsWith(".svg") || lower.endsWith(".ico")
        val isMedia = lower.endsWith(".mp4") || lower.endsWith(".mkv") ||
            lower.endsWith(".avi") || lower.endsWith(".mov") ||
            lower.endsWith(".webm") || lower.endsWith(".mp3") ||
            lower.endsWith(".wav") || lower.endsWith(".flac") ||
            lower.endsWith(".ogg") || lower.endsWith(".m4a") ||
            lower.endsWith(".aac") || lower.endsWith(".opus")
        val isZipArchive = lower.endsWith(".zip")
        val isArchive = isZipArchive || lower.endsWith(".rar") ||
            lower.endsWith(".7z") || lower.endsWith(".tar") ||
            lower.endsWith(".gz") || lower.endsWith(".iso")
        val isOfficeOpenXml = lower.endsWith(".docx") || lower.endsWith(".xlsx") ||
            lower.endsWith(".pptx") || lower.endsWith(".docm") ||
            lower.endsWith(".xlsm") || lower.endsWith(".pptm")
        val isOffice = isOfficeOpenXml || lower.endsWith(".doc") ||
            lower.endsWith(".xls") || lower.endsWith(".ppt") || lower.endsWith(".rtf")
        val isScriptOrWeb = lower.endsWith(".html") || lower.endsWith(".htm") ||
            lower.endsWith(".url") || lower.endsWith(".js") ||
            lower.endsWith(".sh") || lower.endsWith(".hta")

        val header = readHead()
        if (header.isEmpty()) return null

        if (lower.endsWith(".svg")) {
            val sample = if (totalLength in 1L..header.size.toLong()) header else readSample(2 * 1024 * 1024)
            val hasMaliciousSvgScript = containsAsciiCi(sample, "<script") && (
                containsAsciiCi(sample, "eval(") ||
                    containsAsciiCi(sample, "atob(") ||
                    containsAsciiCi(sample, "frombase64string") ||
                    containsAsciiCi(sample, "activexobject") ||
                    containsAsciiCi(sample, "wscript.shell") ||
                    containsAsciiCi(sample, "window.location") ||
                    containsAsciiCi(sample, "document.location") ||
                    containsAsciiCi(sample, "document.write") ||
                    containsAsciiCi(sample, "createobjecturl") ||
                    containsAsciiCi(sample, "new blob(") ||
                    containsAsciiCi(sample, "xmlhttprequest") ||
                    containsAsciiCi(sample, "fetch(") ||
                    containsAsciiCi(sample, "<form")
                )
            val hasMaliciousSvgHandler = (containsAsciiCi(sample, "onload=") || containsAsciiCi(sample, "onerror=")) && (
                containsAsciiCi(sample, "eval(") ||
                    containsAsciiCi(sample, "atob(") ||
                    containsAsciiCi(sample, "window.location") ||
                    containsAsciiCi(sample, "document.location") ||
                    containsAsciiCi(sample, "fetch(") ||
                    containsAsciiCi(sample, "xmlhttprequest") ||
                    containsAsciiCi(sample, "activexobject")
                )
            val hasMaliciousJsUri = containsAsciiCi(sample, "javascript:") && (
                containsAsciiCi(sample, "eval(") ||
                    containsAsciiCi(sample, "atob(") ||
                    containsAsciiCi(sample, "document.") ||
                    containsAsciiCi(sample, "window.") ||
                    containsAsciiCi(sample, "alert(")
                )
            if (containsAsciiCi(sample, "eicar-standard-antivirus-test-file") ||
                hasMaliciousSvgScript ||
                hasMaliciousSvgHandler ||
                hasMaliciousJsUri
            ) {
                return SignatureMatch(
                    key = "dl:svg:${lower.hashCode()}",
                    name = "تصویر اس وی جی حاوی کد تروجانی ($fname)",
                    category = "malicious_download",
                    severity = "critical",
                    detail = "فایل تصویر اس وی جی حاوی اسکریپت یا کد مخرب است.",
                )
            }
            return null
        }

        if (isImage) {
            val validMagic = when {
                lower.endsWith(".jpg") || lower.endsWith(".jpeg") ->
                    header.size >= 3 && header[0] == 0xFF.toByte() && header[1] == 0xD8.toByte() && header[2] == 0xFF.toByte()
                lower.endsWith(".png") ->
                    header.size >= 8 && header[0] == 0x89.toByte() && header[1] == 0x50.toByte() &&
                        header[2] == 0x4E.toByte() && header[3] == 0x47.toByte()
                lower.endsWith(".gif") ->
                    header.size >= 6 && header[0] == 'G'.code.toByte() && header[1] == 'I'.code.toByte() &&
                        header[2] == 'F'.code.toByte() && header[3] == '8'.code.toByte()
                lower.endsWith(".webp") ->
                    header.size >= 12 && header[0] == 'R'.code.toByte() && header[1] == 'I'.code.toByte() &&
                        header[2] == 'F'.code.toByte() && header[3] == 'F'.code.toByte() &&
                        header[8] == 'W'.code.toByte() && header[9] == 'E'.code.toByte() &&
                        header[10] == 'B'.code.toByte() && header[11] == 'P'.code.toByte()
                lower.endsWith(".ico") ->
                    header.size >= 4 && header[0] == 0.toByte() && header[1] == 0.toByte() &&
                        header[2] == 1.toByte() && header[3] == 0.toByte()
                else -> header.size >= 2 && header[0] == 'B'.code.toByte() && header[1] == 'M'.code.toByte()
            }
            val sample = if (validMagic && totalLength > 768L * 1024L) {
                readHeadAndTail(256 * 1024, 512 * 1024)
            } else if (totalLength in 1L..header.size.toLong()) {
                header
            } else {
                readSample(2 * 1024 * 1024)
            }

            if (!validMagic &&
                (hasPeHeaderAt(sample, 0) ||
                    hasElfHeaderAt(sample, 0) ||
                    hasDexHeaderAt(sample, 0) ||
                    containsAsciiCi(sample, "<script") ||
                    hasConfirmedDropperScriptText(sample))
            ) {
                return SignatureMatch(
                    key = "dl:fake_img:${lower.hashCode()}",
                    name = "بدافزار در پوشش تصویر ($fname)",
                    category = "malicious_download",
                    severity = "critical",
                    detail = "فایل با نام تصویر ذخیره شده اما در واقع حاوی کد اجرایی یا نصبی مخرب است.",
                )
            }

            if (containsBinderOrPayloadBytes(sample, if (validMagic) 16 else 0)) {
                return SignatureMatch(
                    key = "dl:poly_img:${lower.hashCode()}",
                    name = "تصویر آلوده به برنامه تروجانی ($fname)",
                    category = "malicious_download",
                    severity = "critical",
                    detail = "کد اجرایی یا اسکریپت تروجانی پنهان شده داخل تصویر شناسایی شد.",
                )
            }
            if (validMagic) {
                inspectImageTailBuffer(sample, fname, lower)?.let { return it }
            }
            return null
        }

        if (isMedia) {
            val binaryHeader = hasPeHeaderAt(header, 0) ||
                hasElfHeaderAt(header, 0) ||
                hasDexHeaderAt(header, 0)
            val sample = if (!binaryHeader && totalLength > 768L * 1024L) {
                readHeadAndTail(256 * 1024, 512 * 1024)
            } else if (totalLength in 1L..header.size.toLong()) {
                header
            } else {
                readSample(768 * 1024)
            }
            if (binaryHeader || containsBinderOrPayloadBytes(sample, 16)) {
                return SignatureMatch(
                    key = "dl:media:${lower.hashCode()}",
                    name = "فایل رسانه ای حاوی بدافزار ($fname)",
                    category = "malicious_download",
                    severity = "critical",
                    detail = "این فایل صوتی یا ویدیویی حاوی کد اجرایی یا برنامه تروجانی است.",
                )
            }
            return null
        }

        val sample = if (totalLength in 1L..header.size.toLong()) {
            header
        } else if (isArchive || isOffice || lower.endsWith(".pdf")) {
            readSample(4 * 1024 * 1024)
        } else {
            readSample(2 * 1024 * 1024)
        }

        if (isArchive || isOffice || lower.endsWith(".pdf")) {
            val looksLikeZip = sample.size >= 4 &&
                sample[0] == 'P'.code.toByte() && sample[1] == 'K'.code.toByte() &&
                (sample[2] == 0x03.toByte() || sample[2] == 0x05.toByte())
            val strictMacro = lower.endsWith(".docx") ||
                lower.endsWith(".xlsx") || lower.endsWith(".pptx")
            val badEntry = if ((isZipArchive || isOfficeOpenXml) && looksLikeZip) {
                val streamResult = openZipStream?.invoke()?.let { zipStream ->
                    inspectZipStreamForPayloads(zipStream, isOfficeOpenXml, strictMacro)
                }
                when {
                    streamResult == null -> inspectZipBufferForPayloads(sample, isOfficeOpenXml, strictMacro)
                    streamResult.isNotEmpty() -> streamResult
                    else -> null
                }
            } else {
                null
            }
            if (badEntry != null) {
                return SignatureMatch(
                    key = "dl:archive:${lower.hashCode()}",
                    name = "بسته یا سند حاوی فایل مخرب ($fname)",
                    category = "malicious_download",
                    severity = "critical",
                    detail = "درون آرشیو یا سند، فایل مشکوک و مخرب شناسایی شد: $badEntry",
                )
            }
            if (lower.endsWith(".pdf")) {
                val tailSample = if (totalLength > sample.size.toLong() && readTail != null) {
                    readTail(1024 * 1024)
                } else {
                    sample
                }
                inspectPdfPayload(sample, fname, lower, tailSample)?.let { return it }
            }
            if (hasPeHeaderAt(sample, 0) ||
                hasElfHeaderAt(sample, 0) ||
                hasDexHeaderAt(sample, 0) ||
                containsAsciiCi(sample, "eicar-standard-antivirus-test-file")
            ) {
                return SignatureMatch(
                    key = "dl:doc:${lower.hashCode()}",
                    name = "سند یا بسته دانلودی آلوده ($fname)",
                    category = "malicious_download",
                    severity = "critical",
                    detail = "امضای بدافزار، کد اجرایی یا اسکریپت مخرب درون سند دانلود شده یافت شد.",
                )
            }
            return null
        }

        // Web/script downloads & phishing link payloads
        if (isScriptOrWeb) {
            if (hasPeHeaderAt(sample, 0) ||
                hasElfHeaderAt(sample, 0) ||
                hasConfirmedDropperScriptText(sample) ||
                containsAsciiCi(sample, "grabify.link") ||
                containsAsciiCi(sample, "iplogger.org") ||
                containsAsciiCi(sample, "iplogger.com") ||
                containsAsciiCi(sample, "2no.co") ||
                containsAsciiCi(sample, "blasze.com") ||
                containsAsciiCi(sample, "ms-msdt:") ||
                containsAsciiCi(sample, "search-ms:")
            ) {
                return SignatureMatch(
                    key = "dl:web:${lower.hashCode()}",
                    name = "فایل لینک یا اسکریپت تروجانی ($fname)",
                    category = "malicious_download",
                    severity = "high",
                    detail = "فایل دانلود شده حاوی لینک یا اسکریپت تروجانی و فیشینگ است.",
                )
            }
            return null
        }

        // Remaining / unknown / extensionless files & standalone executables
        val isWindowsInstaller = lower.endsWith(".exe") || lower.endsWith(".msi")
        val isLureExec = lower.endsWith(".scr") || lower.endsWith(".pif") ||
            lower.endsWith(".com") || lower.endsWith(".vbs") || lower.endsWith(".vbe") ||
            lower.endsWith(".jse") || lower.endsWith(".wsf") || lower.endsWith(".wsh") ||
            lower.endsWith(".ps1")
        val isBatchScript = lower.endsWith(".bat") || lower.endsWith(".cmd")
        val isDisguisedDataExt = lower.endsWith(".txt") || lower.endsWith(".csv") ||
            lower.endsWith(".json") || lower.endsWith(".xml") || lower.endsWith(".log") ||
            lower.endsWith(".md") || lower.endsWith(".ini") || lower.endsWith(".cfg") ||
            lower.endsWith(".srt") || lower.endsWith(".vcf") || lower.endsWith(".ics") ||
            lower.endsWith(".yaml") || lower.endsWith(".yml")
        val hasPe = hasPeHeaderAt(sample, 0)
        val hasElf = hasElfHeaderAt(sample, 0)
        val hasDex = hasDexHeaderAt(sample, 0)
        val hasEicar = containsAsciiCi(sample, "eicar-standard-antivirus-test-file")

        val isExecFile = isWindowsInstaller || isLureExec || isBatchScript || lower.endsWith(".dll")
        val hit = if (isExecFile) {
            matchKnownPackageOrLabel(lower, lower, selfPkg, includeAmbiguousFamilies = false)
        } else {
            null
        }
        if (hit != null) {
            return hit.copy(
                key = "${hit.key}:bin:${lower.hashCode()}",
                category = if (hit.category == "conflicting_vpn") "conflicting_vpn" else "malicious_download",
            )
        }

        val hasDropperScript = (isBatchScript || isLureExec) && (
            hasConfirmedDropperScriptText(sample) ||
                (containsAsciiCi(sample, "mshta ") &&
                    (containsAsciiCi(sample, "http://") || containsAsciiCi(sample, "https://")))
            )

        val hasRatMarkerInBin = isWindowsInstaller && (
            containsAsciiCi(sample, "xworm") ||
                containsAsciiCi(sample, "asyncrat") ||
                containsAsciiCi(sample, "remcos") ||
                containsAsciiCi(sample, "njrat") ||
                containsAsciiCi(sample, "lummastealer") ||
                containsAsciiCi(sample, "agenttesla") ||
                containsAsciiCi(sample, "nanocore") ||
                containsAsciiCi(sample, "darkcomet") ||
                containsAsciiCi(sample, "cobaltstrike") ||
                containsAsciiCi(sample, "meterpreter") ||
                containsAsciiCi(sample, "spynote") ||
                containsAsciiCi(sample, "craxsrat")
            )

        if (hasEicar ||
            hasDropperScript ||
            hasRatMarkerInBin ||
            (isDisguisedDataExt && (hasPe || hasElf || hasDex))
        ) {
            return SignatureMatch(
                key = "dl:bin:${lower.hashCode()}",
                name = "فایل اجرایی یا برنامه مشکوک ($fname)",
                category = "malicious_download",
                severity = "critical",
                detail = "فایل اجرایی مخرب یا برنامه تروجانی در پوشه دانلودها شناسایی شد.",
            )
        }
        return null
    }

    fun persistSafTreeUri(context: Context, treeUri: Uri, intentFlags: Int = 0) {
        val takeFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
            (intentFlags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        runCatching {
            context.contentResolver.takePersistableUriPermission(
                treeUri,
                takeFlags or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        }.recoverCatching {
            context.contentResolver.takePersistableUriPermission(
                treeUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        }
    }

    fun invalidateAllCleanCache() {
        cleanFileCache.clear()
    }

    private fun hasSafTreeAccess(context: Context): Boolean {
        return runCatching {
            context.contentResolver.persistedUriPermissions.any { it.isReadPermission }
        }.getOrDefault(false)
    }

    private fun canOpenAllFilesSettings(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val appIntent = Intent(
            AndroidSettings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
            Uri.fromParts("package", context.packageName, null),
        )
        if (appIntent.resolveActivity(context.packageManager) != null) return true
        val allIntent = Intent(AndroidSettings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
        return allIntent.resolveActivity(context.packageManager) != null
    }

    fun hasMediaScanAccess(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && Environment.isExternalStorageManager()) {
            return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.READ_MEDIA_IMAGES,
            ) == PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.READ_MEDIA_VIDEO,
                ) == PackageManager.PERMISSION_GRANTED
        }
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.READ_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun hasStorageScanAccess(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            if (Environment.isExternalStorageManager()) {
                return true
            }
            return !canOpenAllFilesSettings(context) && hasSafTreeAccess(context)
        }
        val readGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.READ_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
        val writeGranted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.WRITE_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
        return readGranted && writeGranted
    }

    fun requestStorageScanAccess(activity: Activity): Boolean {
        if (hasStorageScanAccess(activity)) return true
        if (activity is MainActivity) {
            return activity.launchAllFilesAccessSettings()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val opened = runCatching {
                activity.startActivity(
                    Intent(
                        AndroidSettings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.fromParts("package", activity.packageName, null),
                    ),
                )
                true
            }.recoverCatching {
                activity.startActivity(
                    Intent(AndroidSettings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                )
                true
            }.getOrDefault(false)
            if (opened) return true
        } else {
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(
                    Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE,
                ),
                2006,
            )
            return true
        }
        return runCatching {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
            activity.startActivity(intent)
            true
        }.getOrDefault(false)
    }

    fun scan(context: Context, quick: Boolean = false): Map<String, Any> {
        val pm = context.packageManager
        val selfPkg = context.packageName
        val findings = linkedMapOf<String, MutableMap<String, Any>>()

        val packages = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.getInstalledApplications(PackageManager.GET_META_DATA)
            }
        }.getOrDefault(emptyList())

        val enabledA11y = if (quick) {
            ""
        } else {
            runCatching {
                AndroidSettings.Secure.getString(
                    context.contentResolver,
                    AndroidSettings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
                ) ?: ""
            }.getOrDefault("").lowercase()
        }

        var scannedFiles = 0
        for (app in packages) {
            if (isProtectedSystemApp(context, pm, app)) continue

            val sourceKey = app.sourceDir ?: ""
            val cachedLabel = appLabelCache[app.packageName]
            val label = if (cachedLabel != null && cachedLabel.first == sourceKey) {
                cachedLabel.second
            } else {
                val loaded = runCatching { pm.getApplicationLabel(app).toString() }
                    .getOrDefault(app.packageName)
                if (appLabelCache.size >= MAX_LABEL_CACHE_ENTRIES) {
                    appLabelCache.clear()
                }
                appLabelCache[app.packageName] = sourceKey to loaded
                loaded
            }
            val hit = matchKnownPackageOrLabel(
                app.packageName,
                label,
                selfPkg,
                includeAmbiguousFamilies = false,
            )
                ?: (if (!quick) inspectInstalledAppBehavioralRisk(context, pm, app, label, enabledA11y) else null)
                ?: continue
            val sha = packageSigningSha256(pm, app.packageName)
            findings.putIfAbsent(
                hit.key,
                mutableMapOf(
                    "key" to hit.key,
                    "name" to hit.name,
                    "category" to hit.category,
                    "severity" to hit.severity,
                    "target" to "${app.packageName} ($label)",
                    "detail" to hit.detail,
                    "remediationKind" to "uninstall",
                    "packageName" to app.packageName,
                    "path" to (app.sourceDir ?: ""),
                    "sha256" to sha,
                    "active" to true,
                    "signedValid" to true,
                    "blockedByPolicy" to true,
                ),
            )
        }

        if (!quick) {
        // Recursive bounded scan across accessible app-private, downloads, Telegram, media, and documents folders
        val candidateDirs = candidateWatchDirectories(context, quick = quick)
        val dirMaxDepth = if (quick) 1 else 3
        val dirMaxFiles = if (quick) 200 else 800
        val visited = hashSetOf<String>()
        for (dir in candidateDirs) {
            if (!dir.exists() || !dir.isDirectory) continue
            val files = mutableListOf<File>()
            collectFilesBounded(dir, 0, dirMaxDepth, dirMaxFiles, files)
            for (file in files) {
                if (!file.isFile) continue
                val abs = file.absolutePath
                if (isProtectedSystemPath(abs)) continue
                val absLower = abs.lowercase()
                if (!visited.add(absLower)) continue
                val fname = file.name.lowercase()
                if (fname.endsWith(".tmp") ||
                    fname.endsWith(".crdownload") ||
                    fname.endsWith(".part")
                ) {
                    continue
                }

                scannedFiles++
                val fsize = file.length()
                val fmtime = file.lastModified()
                if (isCleanFileCached(absLower, fsize, fmtime)) {
                    continue
                }
                val hit = inspectDownloadedFile(context, file, selfPkg)
                if (hit == null) {
                    recordCleanFileCache(absLower, fsize, fmtime)
                    continue
                }
                val sha = fileSha256(file)
                val findingKey = if (sha.isNotEmpty()) "${hit.key}:${sha.take(12)}" else hit.key
                val isAppPkg = hit.category == "conflicting_vpn"
                findings.putIfAbsent(
                    findingKey,
                    mutableMapOf(
                        "key" to findingKey,
                        "name" to hit.name,
                        "category" to hit.category,
                        "severity" to hit.severity,
                        "target" to abs,
                        "detail" to hit.detail,
                        "remediationKind" to "file",
                        "path" to abs,
                        "packageName" to "",
                        "sha256" to sha,
                        "active" to isAppPkg,
                        "signedValid" to false,
                        "blockedByPolicy" to true,
                    ),
                )
            }
        }

        // Scan user-approved Storage Access Framework (SAF) folders via DocumentsContract
        val safEntries = mutableListOf<SafDocumentEntry>()
        val safTrees = runCatching { context.contentResolver.persistedUriPermissions }.getOrDefault(emptyList())
        for (perm in safTrees) {
            if (!perm.isReadPermission) continue
            val rootDocId = runCatching { DocumentsContract.getTreeDocumentId(perm.uri) }.getOrNull() ?: continue
            collectSafDocumentsBounded(context, perm.uri, rootDocId, 0, dirMaxDepth, dirMaxFiles, safEntries)
            if (safEntries.size >= dirMaxFiles) break
        }
        for (doc in safEntries) {
            val uriStr = doc.docUri.toString()
            val uriLower = uriStr.lowercase()
            if (!visited.add(uriLower)) continue
            val fname = doc.name.lowercase()
            if (fname.endsWith(".tmp") ||
                fname.endsWith(".crdownload") ||
                fname.endsWith(".part")
            ) {
                continue
            }
            scannedFiles++
            if (isCleanFileCached(uriLower, doc.size, doc.lastModified)) {
                continue
            }
            val hit = inspectSafDocument(context, doc, selfPkg)
            if (hit == null) {
                recordCleanFileCache(uriLower, doc.size, doc.lastModified)
                continue
            }
            val sha = safFileSha256(context, doc.docUri)
            val findingKey = if (sha.isNotEmpty()) "${hit.key}:${sha.take(12)}" else hit.key
            val isAppPkg = hit.category == "conflicting_vpn"
            findings.putIfAbsent(
                findingKey,
                mutableMapOf(
                    "key" to findingKey,
                    "name" to hit.name,
                    "category" to hit.category,
                    "severity" to hit.severity,
                    "target" to doc.name,
                    "detail" to hit.detail,
                    "remediationKind" to "file",
                    "path" to uriStr,
                    "packageName" to "",
                    "sha256" to sha,
                    "active" to isAppPkg,
                    "signedValid" to false,
                    "blockedByPolicy" to true,
                ),
            )
        }
        }

        // Live conflicting VPN tunnel detection when Umbrella itself is disconnected
        if (isOtherVpnTransportActive(context)) {
            findings.putIfAbsent(
                "vpn:active_other_tunnel",
                mutableMapOf(
                    "key" to "vpn:active_other_tunnel",
                    "name" to "تونل وی پی ان فعال دیگر در سیستم",
                    "category" to "conflicting_vpn",
                    "severity" to "high",
                    "target" to "سرویس وی پی ان فعال دیگر در اندروید",
                    "detail" to "یک فیلترشکن دیگر هم اکنون در اندروید فعال است؛ هنگام اتصال تونل آمبرلا اتصال قبلی خودکار بسته می شود، مگر اینکه وی پی ان همیشه روشن سیستم فعال باشد.",
                    "remediationKind" to "vpn_settings",
                    "active" to true,
                    "signedValid" to true,
                    "blockedByPolicy" to true,
                ),
            )
        }

        val sortedThreats = findings.values.sortedWith(
            compareBy<Map<String, Any>> {
                when (it["severity"]) {
                    "critical" -> 0
                    "high" -> 1
                    else -> 2
                }
            }.thenBy { it["name"]?.toString() ?: "" },
        )

        return mapOf(
            "clean" to sortedThreats.isEmpty(),
            "scannedProcesses" to packages.size,
            "scannedApps" to packages.size,
            "scannedFiles" to scannedFiles,
            "scannedAtMs" to System.currentTimeMillis(),
            "storageAccessGranted" to hasStorageScanAccess(context),
            "mediaAccessGranted" to hasMediaScanAccess(context),
            "threats" to sortedThreats,
        )
    }

    fun deleteTargetInBackground(context: Context, path: String): Boolean {
        if (path.isBlank() || isProtectedSystemPath(path)) return false
        val deleted = if (path.startsWith("content://")) {
            val docUri = Uri.parse(path)
            runCatching {
                DocumentsContract.deleteDocument(context.contentResolver, docUri)
            }.getOrDefault(false)
        } else {
            val file = File(path)
            !file.exists() || runCatching { file.delete() }.getOrDefault(false)
        }
        invalidateCleanFileCache(path)
        return deleted
    }

    fun remediate(
        activity: Activity,
        key: String,
        remediationKind: String,
        packageName: String,
        path: String,
    ): Map<String, Any> {
        var actionTaken = false
        val pm = activity.packageManager

        if (packageName.isNotBlank()) {
            val targetApp = runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pm.getApplicationInfo(packageName, PackageManager.ApplicationInfoFlags.of(0L))
                } else {
                    @Suppress("DEPRECATION")
                    pm.getApplicationInfo(packageName, 0)
                }
            }.getOrNull()
            if (targetApp != null && isProtectedSystemApp(activity, pm, targetApp)) {
                return mapOf(
                    "ok" to true,
                    "actionTaken" to false,
                    "stillPresent" to false,
                    "message" to "این برنامه جزو اجزای سیستمی مجاز دستگاه است.",
                )
            }
        }
        if (remediationKind == "file" && isProtectedSystemPath(path)) {
            return mapOf(
                "ok" to true,
                "actionTaken" to false,
                "stillPresent" to false,
                "message" to "این فایل جزو فایل های سیستمی مجاز دستگاه است.",
            )
        }

        if (remediationKind == "file" && path.isNotBlank()) {
            if (path.startsWith("content://")) {
                val docUri = Uri.parse(path)
                val deleted = runCatching {
                    DocumentsContract.deleteDocument(activity.contentResolver, docUri)
                }.getOrDefault(false)
                if (deleted) {
                    actionTaken = true
                }
            } else {
                val file = File(path)
                if (file.exists() && file.delete()) {
                    actionTaken = true
                }
            }
        }
        invalidateCleanFileCache(path)

        if (packageName.isNotBlank() && packageName != activity.packageName) {
            if (isPackageInstalled(activity, packageName)) {
                val intent = Intent(
                    AndroidSettings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", packageName, null),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                runCatching {
                    activity.startActivity(intent)
                    actionTaken = true
                }
            }
        }

        if (remediationKind == "vpn_settings") {
            if (isOtherVpnTransportActive(activity)) {
                runCatching {
                    activity.startActivity(
                        Intent(AndroidSettings.ACTION_VPN_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    )
                    actionTaken = true
                }
            }
        }

        val stillInstalled = if (packageName.isNotBlank()) {
            isPackageInstalled(activity, packageName)
        } else if (remediationKind == "file" && path.isNotBlank()) {
            if (path.startsWith("content://")) {
                safDocumentExists(activity, Uri.parse(path))
            } else {
                File(path).exists()
            }
        } else if (remediationKind == "vpn_settings") {
            isOtherVpnTransportActive(activity)
        } else {
            false
        }

        val ok = !stillInstalled
        val message = when {
            ok -> "تهدید با موفقیت متوقف و حذف شد."
            packageName.isNotBlank() ->
                "صفحه تنظیمات برنامه باز شد؛ پس از تایید حذف برنامه، وضعیت امنیتی خودکار تایید می شود."
            remediationKind == "vpn_settings" ->
                "تنظیمات وی پی ان سیستم باز شد؛ فیلترشکن دیگر را قطع کنید تا سپر امنیتی سبز شود."
            actionTaken ->
                "فرآیند متوقف شد اما فایل هنوز باقی است."
            else ->
                "حذف خودکار کامل نشد؛ لطفاً برنامه را از تنظیمات گوشی حذف کنید."
        }

        return mapOf(
            "ok" to ok,
            "actionTaken" to actionTaken,
            "stillPresent" to stillInstalled,
            "message" to message,
        )
    }
}
