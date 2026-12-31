#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
PROJECT_DIR="$PWD"
FLUTTER="${FLUTTER:-flutter}"
BUILD=1
APPIMAGE=0
REQUIRE_CORE=0
for arg in "$@"; do
  case "$arg" in
    --no-build) BUILD=0 ;;
    --appimage) APPIMAGE=1 ;;
    --require-core) REQUIRE_CORE=1 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

VERSION="$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml | head -1 | cut -d+ -f1)"
case "$VERSION" in
  *-*) PRERELEASE="${VERSION#*-}" ;;
  *) PRERELEASE="" ;;
esac
ARCH="$(uname -m)"
case "$ARCH" in
  x86_64) FLUTTER_ARCH=x64 ;;
  aarch64|arm64) FLUTTER_ARCH=arm64 ;;
  *) echo "unsupported architecture: $ARCH" >&2; exit 1 ;;
esac
BUNDLE="build/linux/$FLUTTER_ARCH/release/bundle"

if [ "$BUILD" = 1 ]; then
  "$FLUTTER" build linux --release \
    --dart-define=UMBRELLA_PRERELEASE="$PRERELEASE"
fi
[ -x "$BUNDLE/UmbrellaVPN" ] || {
  echo "bundle not found at $BUNDLE (build first, or drop --no-build)" >&2
  exit 1
}
for launcher in UmbrellaCli UmbrellaCoreEngine UmbrellaAdmin; do
  chmod 755 "$BUNDLE/$launcher" 2>/dev/null || true
  [ -x "$BUNDLE/$launcher" ] || {
    echo "launcher $launcher missing from bundle; linux/CMakeLists.txt" \
         "should have built it from native/" >&2
    exit 1
  }
done

CORE_LIB="${UMBRELLA_CORE_LIB:-cores/umbrella/libUmbrellaCore.so}"
if [ -f "$CORE_LIB" ]; then
  mkdir -p "$BUNDLE/cores/umbrella"
  cp "$CORE_LIB" "$BUNDLE/cores/umbrella/libUmbrellaCore.so"
  chmod 755 "$BUNDLE/cores/umbrella/libUmbrellaCore.so"
  CRONET="$(dirname "$CORE_LIB")/libcronet.so"
  if [ -f "$CRONET" ]; then
    cp "$CRONET" "$BUNDLE/cores/umbrella/libcronet.so"
    chmod 755 "$BUNDLE/cores/umbrella/libcronet.so"
    echo "staged cronet: $CRONET"
  fi
  echo "staged core: $CORE_LIB -> $BUNDLE/cores/umbrella/libUmbrellaCore.so"
elif [ "$REQUIRE_CORE" = 1 ]; then
  echo "core library not found: $CORE_LIB" >&2
  echo "set UMBRELLA_CORE_LIB to the official libUmbrellaCore.so" >&2
  exit 1
else
  echo "WARNING: no core library at $CORE_LIB;" >&2
  echo "         packaging a UI-only bundle (the app will report the" >&2
  echo "         missing core). Set UMBRELLA_CORE_LIB for a release." >&2
fi

mkdir -p dist
STAGE="dist/UmbrellaVPN-$VERSION-linux-$ARCH"
rm -rf "$STAGE"
cp -a "$BUNDLE" "$STAGE"
tar -czf "$STAGE.tar.gz" -C dist "$(basename "$STAGE")"
(cd dist && sha256sum "$(basename "$STAGE").tar.gz" > "$(basename "$STAGE").tar.gz.sha256")
echo "tarball: $STAGE.tar.gz"

if [ "$APPIMAGE" = 1 ]; then
  APPDIR="dist/UmbrellaVPN-$VERSION-linux-$ARCH.AppDir"
  rm -rf "$APPDIR"
  cp -a "$BUNDLE" "$APPDIR"
  cp packaging/ir.umbrella.vpn.desktop "$APPDIR/ir.umbrella.vpn.desktop"
  cp "$APPDIR/share/icons/hicolor/512x512/apps/ir.umbrella.vpn.png" \
     "$APPDIR/ir.umbrella.vpn.png"
  ln -sf ir.umbrella.vpn.png "$APPDIR/.DirIcon"
  cat > "$APPDIR/AppRun" <<'APPRUN'
#!/bin/sh
# Everything in the bundle is relative to the UmbrellaVPN binary
# (lib/, data/, cores/), so just exec it from the AppDir root.
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/UmbrellaVPN" "$@"
APPRUN
  chmod 755 "$APPDIR/AppRun"
  if command -v appimagetool >/dev/null 2>&1; then
    ARCH="$ARCH" appimagetool "$APPDIR" \
      "dist/UmbrellaVPN-$VERSION-linux-$ARCH.AppImage"
    (cd dist && sha256sum "UmbrellaVPN-$VERSION-linux-$ARCH.AppImage" \
      > "UmbrellaVPN-$VERSION-linux-$ARCH.AppImage.sha256")
    echo "appimage: dist/UmbrellaVPN-$VERSION-linux-$ARCH.AppImage"
  else
    echo "appimagetool not found: AppDir staged at $APPDIR" >&2
    echo "install appimagetool (https://appimage.github.io/appimagetool/)" >&2
    echo "then run: ARCH=$ARCH appimagetool $APPDIR" \
         "dist/UmbrellaVPN-$VERSION-linux-$ARCH.AppImage" >&2
  fi
fi
echo "done (project: $PROJECT_DIR)"
