#!/usr/bin/env bash
# Package UmbrellaVPN for macOS. MUST run on a Mac with Xcode + Flutter;
# there is no cross-build path for the .app bundle.
#
# Usage:
#   packaging/package-macos.sh [--no-build] [--dmg] [--require-core]
#
# Environment:
#   UMBRELLA_CORE_LIB   Path to the official libUmbrellaCore.dylib to stage
#                       into UmbrellaVPN.app/Contents/MacOS/cores/umbrella/.
#                       Default: cores/umbrella/libUmbrellaCore.dylib next
#                       to this project if present. Without it the .app is
#                       UI-only and will report the missing core; pass
#                       --require-core to make that a hard error.
#   FLUTTER             flutter executable (default: flutter from PATH).
#   CODESIGN_IDENTITY   e.g. "Developer ID Application: ... (TEAMID)".
#                       When set, the core dylib, the three launchers and
#                       finally the .app are signed inside-out with the
#                       hardened runtime. When unset, signing is skipped
#                       and the result only runs locally (Gatekeeper will
#                       block it elsewhere).
#
# Output: dist/UmbrellaVPN-<version>-macos.zip (+ .sha256), and with --dmg
#         dist/UmbrellaVPN-<version>-macos.dmg.
#
# .app layout (matching what the Dart side expects: appDir =
# Contents/MacOS, bundledDir = appDir/cores):
#   UmbrellaVPN.app/Contents/MacOS/UmbrellaVPN        (Flutter binary)
#   UmbrellaVPN.app/Contents/MacOS/UmbrellaCli        (native/ launchers)
#   UmbrellaVPN.app/Contents/MacOS/UmbrellaCoreEngine
#   UmbrellaVPN.app/Contents/MacOS/UmbrellaAdmin
#   UmbrellaVPN.app/Contents/MacOS/cores/umbrella/libUmbrellaCore.dylib
# The launcher also accepts Contents/Resources/cores/umbrella/ if the core
# is ever moved there; Contents/MacOS is the default because the Dart
# locateBinary() candidates are all under appDir.
#
# Notarization (after signing, before distributing):
#   xcrun notarytool submit dist/UmbrellaVPN-<version>-macos.zip \
#     --keychain-profile <profile> --wait
#   xcrun stapler staple build/macos/Build/Products/Release/UmbrellaVPN.app
# then re-zip / rebuild the dmg from the stapled .app.
set -euo pipefail

cd "$(dirname "$0")/.."
FLUTTER="${FLUTTER:-flutter}"
BUILD=1
DMG=0
REQUIRE_CORE=0
for arg in "$@"; do
  case "$arg" in
    --no-build) BUILD=0 ;;
    --dmg) DMG=1 ;;
    --require-core) REQUIRE_CORE=1 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  echo "package-macos.sh must run on macOS (Xcode required); nothing built." >&2
  exit 1
fi

VERSION="$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml | head -1 | cut -d+ -f1)"
APP="build/macos/Build/Products/Release/UmbrellaVPN.app"

if [ "$BUILD" = 1 ]; then
  "$FLUTTER" build macos --release
fi
[ -d "$APP" ] || {
  echo ".app not found at $APP (build first, or drop --no-build)" >&2
  exit 1
}

# Build the POSIX launchers straight into Contents/MacOS.
cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PWD/$APP/Contents/MacOS"
cmake --build build/native
cmake --install build/native
for launcher in UmbrellaCli UmbrellaCoreEngine UmbrellaAdmin; do
  [ -x "$APP/Contents/MacOS/$launcher" ] || {
    echo "launcher $launcher missing from $APP/Contents/MacOS" >&2
    exit 1
  }
done

CORE_LIB="${UMBRELLA_CORE_LIB:-cores/umbrella/libUmbrellaCore.dylib}"
if [ -f "$CORE_LIB" ]; then
  mkdir -p "$APP/Contents/MacOS/cores/umbrella"
  cp "$CORE_LIB" "$APP/Contents/MacOS/cores/umbrella/libUmbrellaCore.dylib"
  chmod 755 "$APP/Contents/MacOS/cores/umbrella/libUmbrellaCore.dylib"
  echo "staged core: $CORE_LIB -> $APP/Contents/MacOS/cores/umbrella/"
elif [ "$REQUIRE_CORE" = 1 ]; then
  echo "core library not found: $CORE_LIB" >&2
  echo "set UMBRELLA_CORE_LIB to the official libUmbrellaCore.dylib" >&2
  exit 1
else
  echo "WARNING: no core library at $CORE_LIB;" >&2
  echo "         packaging a UI-only .app (it will report the missing" >&2
  echo "         core). Set UMBRELLA_CORE_LIB for a release." >&2
fi

# Sign inside-out: nested code first, the .app last. The core dylib and
# launchers must carry the same team identity as the app, otherwise the
# hardened runtime's library validation refuses the dlopen() (the only
# alternative is com.apple.security.cs.disable-library-validation, which
# weakens the app and is not set by default).
if [ -n "${CODESIGN_IDENTITY:-}" ]; then
  for nested in \
      "$APP/Contents/MacOS/cores/umbrella/libUmbrellaCore.dylib" \
      "$APP/Contents/MacOS/UmbrellaCli" \
      "$APP/Contents/MacOS/UmbrellaCoreEngine" \
      "$APP/Contents/MacOS/UmbrellaAdmin"; do
    if [ -e "$nested" ]; then
      codesign --force --options runtime --timestamp \
        --sign "$CODESIGN_IDENTITY" "$nested"
    fi
  done
  codesign --force --options runtime --timestamp \
    --entitlements macos/Runner/Release.entitlements \
    --sign "$CODESIGN_IDENTITY" "$APP"
  codesign --verify --deep --strict "$APP"
  echo "signed: $APP"
else
  echo "WARNING: CODESIGN_IDENTITY unset; .app is unsigned/ad-hoc and" >&2
  echo "         Gatekeeper will block it on other Macs." >&2
fi

mkdir -p dist
ZIP="dist/UmbrellaVPN-$VERSION-macos.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
(cd dist && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
echo "zip: $ZIP"

if [ "$DMG" = 1 ]; then
  DMG_PATH="dist/UmbrellaVPN-$VERSION-macos.dmg"
  rm -f "$DMG_PATH"
  hdiutil create -volname "UmbrellaVPN" -srcfolder "$APP" \
    -ov -format UDZO "$DMG_PATH"
  (cd dist && shasum -a 256 "$(basename "$DMG_PATH")" \
    > "$(basename "$DMG_PATH").sha256")
  echo "dmg: $DMG_PATH"
fi
