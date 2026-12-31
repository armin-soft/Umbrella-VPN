#!/usr/bin/env bash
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
case "$VERSION" in
  *-*) PRERELEASE="${VERSION#*-}" ;;
  *) PRERELEASE="" ;;
esac
ARCH="$(uname -m)"
APP="build/macos/Build/Products/Release/UmbrellaVPN.app"

if grep -q "com.apple.security.app-sandbox" \
    macos/Runner/Release.entitlements; then
  echo "Release.entitlements enables the App Sandbox; TUN would break" >&2
  exit 1
fi

if [ "$BUILD" = 1 ]; then
  "$FLUTTER" build macos --release \
    --dart-define=UMBRELLA_PRERELEASE="$PRERELEASE"
fi
[ -d "$APP" ] || {
  echo ".app not found at $APP (build first, or drop --no-build)" >&2
  exit 1
}

cmake -S native -B build/native -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PWD/$APP/Contents/Mac-OS"
cmake --build build/native
cmake --install build/native
for launcher in UmbrellaCli UmbrellaCoreEngine UmbrellaAdmin; do
  [ -x "$APP/Contents/Mac-OS/$launcher" ] || {
    echo "launcher $launcher missing from $APP/Contents/Mac-OS" >&2
    exit 1
  }
done

CORE_LIB="${UMBRELLA_CORE_LIB:-cores/umbrella/libUmbrellaCore.dylib}"
if [ -f "$CORE_LIB" ]; then
  mkdir -p "$APP/Contents/Mac-OS/cores/umbrella"
  cp "$CORE_LIB" "$APP/Contents/Mac-OS/cores/umbrella/libUmbrellaCore.dylib"
  chmod 755 "$APP/Contents/Mac-OS/cores/umbrella/libUmbrellaCore.dylib"
  CRONET="$(dirname "$CORE_LIB")/libcronet.dylib"
  if [ -f "$CRONET" ]; then
    cp "$CRONET" "$APP/Contents/Mac-OS/cores/umbrella/libcronet.dylib"
    chmod 755 "$APP/Contents/Mac-OS/cores/umbrella/libcronet.dylib"
    echo "staged cronet: $CRONET"
  fi
  echo "staged core: $CORE_LIB -> $APP/Contents/Mac-OS/cores/umbrella/"
elif [ "$REQUIRE_CORE" = 1 ]; then
  echo "core library not found: $CORE_LIB" >&2
  echo "set UMBRELLA_CORE_LIB to the official libUmbrellaCore.dylib" >&2
  exit 1
else
  echo "WARNING: no core library at $CORE_LIB;" >&2
  echo "         packaging a UI-only .app (it will report the missing" >&2
  echo "         core). Set UMBRELLA_CORE_LIB for a release." >&2
fi

if [ -n "${CODESIGN_IDENTITY:-}" ]; then
  for nested in \
      "$APP/Contents/Mac-OS/cores/umbrella/libUmbrellaCore.dylib" \
      "$APP/Contents/Mac-OS/UmbrellaCli" \
      "$APP/Contents/Mac-OS/UmbrellaCoreEngine" \
      "$APP/Contents/Mac-OS/UmbrellaAdmin"; do
    if [ -e "$nested" ]; then
      codesign --force --options runtime --timestamp \
        --entitlements macos/Runner/Release.entitlements \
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
ZIP="dist/UmbrellaVPN-$VERSION-macos-$ARCH.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
(cd dist && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")
echo "zip: $ZIP"

if [ "$DMG" = 1 ]; then
  DMG_PATH="dist/UmbrellaVPN-$VERSION-macos-$ARCH.dmg"
  rm -f "$DMG_PATH"
  hdiutil create -volname "UmbrellaVPN" -srcfolder "$APP" \
    -ov -format UDZO "$DMG_PATH"
  (cd dist && shasum -a 256 "$(basename "$DMG_PATH")" \
    > "$(basename "$DMG_PATH").sha256")
  echo "dmg: $DMG_PATH"
fi
