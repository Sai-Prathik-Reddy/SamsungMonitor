#!/bin/zsh
set -euo pipefail

APP_NAME="SamsungMonitor"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
ARCH="$(uname -m)"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

echo "Compiling $APP_NAME for $ARCH (macOS 13+)..."
swiftc -O \
    -target "${ARCH}-apple-macosx13.0" \
    -framework AppKit \
    -framework SwiftUI \
    -framework CoreAudio \
    -framework ApplicationServices \
    -framework ServiceManagement \
    "$SCRIPT_DIR/Sources/AudioOutputMonitor.swift" \
    "$SCRIPT_DIR/Sources/SamsungDisplayClient.swift" \
    "$SCRIPT_DIR/Sources/MediaKeyInterceptor.swift" \
    "$SCRIPT_DIR/Sources/RemoteWindowController.swift" \
    "$SCRIPT_DIR/Sources/AppDelegate.swift" \
    "$SCRIPT_DIR/Sources/main.swift" \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cp "$SCRIPT_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

echo "Signing $APP_NAME.app (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"
du -sh "$APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
    echo "Installing to /Applications/$APP_NAME.app..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    rm -rf "/Applications/$APP_NAME.app"
    ditto "$APP_BUNDLE" "/Applications/$APP_NAME.app"
    tccutil reset Accessibility com.local.SamsungMonitor >/dev/null 2>&1 || true
    echo "Launching $APP_NAME..."
    open "/Applications/$APP_NAME.app"
    echo "Done! Click the speaker icon in your menu bar to finish setup."
fi
