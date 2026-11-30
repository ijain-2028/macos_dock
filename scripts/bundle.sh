#!/usr/bin/env bash
# Builds GlassDock.app from the Swift package.
#
#   scripts/bundle.sh                     # release build -> dist/GlassDock.app
#   scripts/bundle.sh --with-nowplaying   # also bundle mediaremote-adapter (Now Playing for every app; needs cmake)
#   CONFIG=debug scripts/bundle.sh        # debug build
#   SIGN_IDENTITY="GlassDock Dev" scripts/bundle.sh   # sign with a stable certificate (keeps Accessibility permission across rebuilds)
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
WITH_NOWPLAYING=0
for arg in "$@"; do
  case "$arg" in
    --with-nowplaying) WITH_NOWPLAYING=1 ;;
    *) echo "unknown option: $arg"; exit 1 ;;
  esac
done

echo "==> Building ($CONFIG)"
swift build -c "$CONFIG" --product GlassDock
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="dist/GlassDock.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/GlassDock" "$APP/Contents/MacOS/GlassDock"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [[ "$WITH_NOWPLAYING" == 1 ]]; then
  echo "==> Building mediaremote-adapter (BSD-3, github.com/ungive/mediaremote-adapter)"
  command -v cmake >/dev/null || { echo "cmake is required: brew install cmake"; exit 1; }
  mkdir -p vendor
  if [[ ! -d vendor/mediaremote-adapter ]]; then
    git clone --depth 1 https://github.com/ungive/mediaremote-adapter.git vendor/mediaremote-adapter
  fi
  (cd vendor/mediaremote-adapter && cmake -S . -B build -DCMAKE_BUILD_TYPE=Release >/dev/null && cmake --build build --config Release)
  FRAMEWORK="$(find vendor/mediaremote-adapter/build -maxdepth 3 -name 'MediaRemoteAdapter.framework' -type d | head -1)"
  SCRIPT="$(find vendor/mediaremote-adapter -maxdepth 3 -name 'mediaremote-adapter.pl' -type f | head -1)"
  if [[ -z "$FRAMEWORK" || -z "$SCRIPT" ]]; then
    echo "!! Couldn't find the adapter build output; Now Playing will use the AppleScript fallback."
  else
    mkdir -p "$APP/Contents/Resources/mediaremote-adapter"
    cp -R "$FRAMEWORK" "$APP/Contents/Resources/mediaremote-adapter/"
    cp "$SCRIPT" "$APP/Contents/Resources/mediaremote-adapter/"
    echo "    bundled $(basename "$FRAMEWORK")"
  fi
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  echo "==> Signing with \"$SIGN_IDENTITY\""
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"
else
  # Ad-hoc signing normally ties macOS privacy permissions (Accessibility!) to the binary's hash,
  # so every rebuild silently loses them. An explicit designated requirement that names only the
  # bundle id makes TCC recognise every build as the same app.
  echo "==> Signing ad-hoc (stable identity: dev.glassdock.GlassDock)"
  codesign --force --deep --sign - -r='designated => identifier "dev.glassdock.GlassDock"' "$APP"
fi

echo "==> Done: $APP"
echo "    Run it:    open $APP"
echo "    Install:   cp -R $APP /Applications/"
