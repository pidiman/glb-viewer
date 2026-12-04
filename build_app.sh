#!/bin/bash
# Zostaví "GLB Viewer.app" do ./build
#   --install  ukončí bežiacu verziu, skopíruje do /Applications a spustí novú
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --disable-keychain
BIN="$(swift build -c release --disable-keychain --show-bin-path)"
APP="build/GLB Viewer.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"

cp "$BIN/GLBViewer" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"

# ikona appky (Resources/AppIcon.icns)
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$APP/Contents/Info.plist"
fi

# dynamické frameworky (GLTFKit2 je xcframework) + SPM resource bundly
find "$BIN" -maxdepth 1 -name "*.framework" -exec cp -R {} "$APP/Contents/Frameworks/" \;
find "$BIN" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \;
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/GLBViewer" 2>/dev/null || true

# ad-hoc podpis (lokálne použitie)
codesign --force --deep --sign - "$APP"

echo "✅ Hotovo: $APP"

if [[ "${1:-}" == "--install" ]]; then
  # stará verzia beží ďalej v menu bare → treba ju ukončiť, inak sa spustí stará
  osascript -e 'tell application "GLB Viewer" to quit' 2>/dev/null || true
  sleep 1
  pkill -x GLBViewer 2>/dev/null || true

  rm -rf "/Applications/GLB Viewer.app"
  cp -R "$APP" /Applications/
  xattr -dr com.apple.quarantine "/Applications/GLB Viewer.app" 2>/dev/null || true
  touch "/Applications/GLB Viewer.app"   # obnoví ikonu vo Finderi/Docku
  echo "✅ Nainštalované do /Applications"

  open "/Applications/GLB Viewer.app"
fi
