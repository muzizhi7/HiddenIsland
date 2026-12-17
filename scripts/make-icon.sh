#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/AppIcon.iconset
xcrun swiftc scripts/make-icon.swift -o .build/make-icon
.build/make-icon .build/AppIcon-1024.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" .build/AppIcon-1024.png --out ".build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" .build/AppIcon-1024.png --out ".build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns .build/AppIcon.iconset -o Resources/AppIcon.icns
