#!/bin/bash
# Builds Gizmo.
#   build.sh           "Gizmo.app" for this Mac, in the build folder
#   build.sh --share   "Gizmo.dmg" to give to someone else, in the build folder
#
# The app was first called Mac Thingz. Its internal ID keeps that name on purpose: macOS ties the
# presets, the permissions and the fan helper to it. The copy for others has its own ID, so opening it
# on this Mac doesn't touch any of that. It also comes without the fan helper; see Edition.swift.
set -euo pipefail
cd "$(dirname "$0")/.."

share=false
[[ "${1:-}" == "--share" ]] && share=true

if ! xcrun --find actool >/dev/null 2>&1; then
    echo "This needs Xcode, free in the App Store. Open it once after installing. If it's already there, run:" >&2
    echo "  sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi

swift build -c release

if $share; then
    id=local.gizmo
    disk="$(mktemp -d)/Gizmo"
    app="$disk/Gizmo.app"
else
    id=local.macthingz
    app="build/Gizmo.app"
fi
products="$(swift build -c release --show-bin-path)"
mkdir -p build "$app/Contents/MacOS" "$app/Contents/Resources"
cp -X "$products/MacThingz" "$app/Contents/MacOS/Gizmo"
if $share; then
    # The compiler leaves notes for debugging that include where the source files are on this Mac.
    strip -S -x "$app/Contents/MacOS/Gizmo"
    if grep -qaF "$HOME" "$app/Contents/MacOS/Gizmo"; then
        echo "The app still mentions $HOME" >&2
        exit 1
    fi
else
    cp -X "$products/FanHelper" "$app/Contents/MacOS/"
    cp -X scripts/fan-helper.sh "$app/Contents/Resources/"
fi
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target 15.0 --output-partial-info-plist /dev/null >/dev/null
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Gizmo</string>
    <key>CFBundleIdentifier</key><string>$id</string>
    <key>CFBundleName</key><string>Gizmo</string>
    <key>CFBundleDisplayName</key><string>Gizmo</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.6</string>
    <key>CFBundleVersion</key><string>6</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <!-- Lives in the notch only: no Dock icon. -->
    <key>LSUIElement</key><true/>
    <key>GizmoSharedCopy</key><$share/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Shows what Spotify is playing and lets you control it from the notch.</string>
</dict>
</plist>
PLIST

# There is no Apple developer certificate here, so the app is signed "ad hoc". The fixed
# requirement lets macOS recognise a new build as the same app; otherwise it would ask for
# permission to control Spotify again after every build.
$share || codesign --force --sign - --identifier local.macthingz.fanhelper "$app/Contents/MacOS/FanHelper"
codesign --force --sign - --requirements "=designated => identifier \"$id\"" "$app"

if $share; then
    # Opens as a window with the app, a shortcut to drag it onto, and the steps to get it running.
    ln -s /Applications "$disk/Applications"
    cp "Resources/Read me first.txt" "$disk/"
    hdiutil create -volname Gizmo -srcfolder "$disk" -format UDZO -ov -quiet build/Gizmo.dmg
    echo "Built build/Gizmo.dmg"
else
    echo "Built $app"
fi
