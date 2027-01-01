package ir.umbrella.vpn.utils

import com.hiddify.core.SetupOptions
import ir.umbrella.vpn.Settings
import ir.umbrella.vpn.bg.Bugs

fun coreSetupOptions(mode: Int, listen: String) = SetupOptions(
    basePath = Settings.baseDir,
    workingDir = Settings.workingDir,
    tempDir = Settings.tempDir,
    listen = listen,
    secret = "",
    debug = Settings.debugMode,
    mode = mode,
    fixAndroidStack = Bugs.fixAndroidStack,
    memoryLimit = DeviceMemory.limit,
    lowMemory = DeviceMemory.isLow,
    appVersion = "",
    appMarketingVersion = "",
)
