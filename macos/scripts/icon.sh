#!/bin/zsh
# Regenerates Resources/AppIcon/AppIcon.icns from AppIcon.svg (needs librsvg: brew install librsvg).
# The .icns is committed, so building the app does not need this step.
set -euo pipefail
cd "${0:A:h}/../Resources/AppIcon"
SET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$SET"
for s in 16 32 128 256 512; do
  rsvg-convert -w $s -h $s AppIcon.svg -o "$SET/icon_${s}x${s}.png"
  rsvg-convert -w $((s * 2)) -h $((s * 2)) AppIcon.svg -o "$SET/icon_${s}x${s}@2x.png"
done
iconutil -c icns "$SET" -o AppIcon.icns
rm -rf "${SET:h}"
echo "Resources/AppIcon/AppIcon.icns"
