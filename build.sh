#!/bin/zsh
set -euo pipefail

APP_NAME="SamsungMonitor"
WIDGET_NAME="SamsungMonitorWidget"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
WIDGET_BUNDLE="$APP_BUNDLE/Contents/PlugIns/$WIDGET_NAME.appex"
ARCH="$(uname -m)"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
mkdir -p "$WIDGET_BUNDLE/Contents/MacOS"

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

echo "Compiling native macOS WidgetKit extension ($WIDGET_NAME.appex)..."
swiftc -O \
    -parse-as-library \
    -application-extension \
    -target "${ARCH}-apple-macosx14.0" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -framework WidgetKit \
    -framework SwiftUI \
    -framework AppKit \
    -framework Foundation \
    "$SCRIPT_DIR/Widget/SamsungMonitorWidget.swift" \
    -o "$WIDGET_BUNDLE/Contents/MacOS/$WIDGET_NAME"

cp "$SCRIPT_DIR/Widget/Info.plist" "$WIDGET_BUNDLE/Contents/Info.plist"

echo "Signing widget extension and app bundle (ad-hoc)..."
codesign --force --sign - --entitlements "$SCRIPT_DIR/Widget/Widget.entitlements" "$WIDGET_BUNDLE"
codesign --force --sign - "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"
du -sh "$APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
    echo "Installing to /Applications/$APP_NAME.app..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    rm -rf "/Applications/$APP_NAME.app"
    ditto "$APP_BUNDLE" "/Applications/$APP_NAME.app"
    tccutil reset Accessibility com.local.SamsungMonitor >/dev/null 2>&1 || true
    echo "Registering native macOS WidgetKit extension..."
    pluginkit -a "/Applications/$APP_NAME.app/Contents/PlugIns/$WIDGET_NAME.appex" || true
    echo "Launching $APP_NAME..."
    open "/Applications/$APP_NAME.app"
    echo "Done! Add the widget via right-click Desktop → Edit Widgets → Samsung Monitor."
fi
