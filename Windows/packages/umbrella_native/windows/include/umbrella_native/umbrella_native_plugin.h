#ifndef UMBRELLA_NATIVE_PLUGIN_PUBLIC_H_
#define UMBRELLA_NATIVE_PLUGIN_PUBLIC_H_

#include <flutter/plugin_registrar_windows.h>

#ifdef __cplusplus
extern "C" {
#endif

__declspec(dllexport) void UmbrellaNativePluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);

#ifdef __cplusplus
}
#endif

#endif  // UMBRELLA_NATIVE_PLUGIN_PUBLIC_H_
