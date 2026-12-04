#!/bin/bash
# Použitie: bash make_icon.sh icon/icon_B_wireframe.png
# Vyrobí Resources/AppIcon.icns (všetky veľkosti pre macOS)
set -euo pipefail
cd "$(dirname "$0")"

SRC="${1:?Zadaj PNG 1024x1024, napr. icon/icon_B_wireframe.png}"
SET="build/AppIcon.iconset"
rm -rf "$SET"; mkdir -p "$SET"

for s in 16 32 128 256 512; do
  sips -z $s $s           "$SRC" --out "$SET/icon_${s}x${s}.png"     >/dev/null
  sips -z $((s*2)) $((s*2)) "$SRC" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done

iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "✅ Resources/AppIcon.icns – teraz spusti: bash build_app.sh --install"
