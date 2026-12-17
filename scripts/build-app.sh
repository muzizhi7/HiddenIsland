#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ISLAND_STAGE="$(mktemp -d "${TMPDIR:-/tmp/}hidden-island-build.XXXXXX")"
trap 'rm -rf "$ISLAND_STAGE"' EXIT
ISLAND_APP="$ISLAND_STAGE/HiddenIsland.app"
ISLAND_OUTPUT="$PWD/dist/HiddenIsland.app"
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
ISLAND_SOURCES=()
for source in Sources/HiddenIsland/*.swift; do
  if [[ "$source" != */"OverlayController 2.swift" ]]; then ISLAND_SOURCES+=("$source"); fi
done
bash scripts/build-media.sh
mkdir -p .build/native "$ISLAND_APP/Contents/MacOS" "$ISLAND_APP/Contents/Resources/bridge"
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -O -emit-library -static -emit-module -module-name IslandCore \
  Sources/IslandCore/*.swift -o .build/native/libIslandCore.a \
  -emit-module-path .build/native/IslandCore.swiftmodule
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -O -I .build/native -L .build/native -lIslandCore \
  "${ISLAND_SOURCES[@]}" -o "$ISLAND_APP/Contents/MacOS/HiddenIsland"
cp Resources/Info.plist "$ISLAND_APP/Contents/Info.plist"
cp bridge/island_bridge.py bridge/opencode-plugin.mjs "$ISLAND_APP/Contents/Resources/bridge/"
if [[ -f docs/integrations.md ]]; then cp docs/integrations.md "$ISLAND_APP/Contents/Resources/integrations.md"; fi
if [[ -f Resources/AppIcon.icns ]]; then cp Resources/AppIcon.icns "$ISLAND_APP/Contents/Resources/"; fi
mkdir -p "$ISLAND_APP/Contents/Resources/MediaRemoteAdapter"
ditto --norsrc --noextattr .build/media/MediaRemoteAdapter.framework "$ISLAND_APP/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework"
cp .build/media/mediaremote-adapter.pl .build/media/LICENSE "$ISLAND_APP/Contents/Resources/MediaRemoteAdapter/"
xattr -cr "$ISLAND_APP"
codesign --force --sign - "$ISLAND_APP/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework"
codesign --force --sign - "$ISLAND_APP"
codesign --verify --deep --strict "$ISLAND_APP"
mkdir -p dist
rm -rf "$ISLAND_OUTPUT"
ditto --norsrc --noextattr "$ISLAND_APP" "$ISLAND_OUTPUT"
printf '%s\n' "$ISLAND_OUTPUT"
