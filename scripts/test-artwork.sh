#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ISLAND_ARTWORK_BUILD="$PWD/.build/artwork-tests"
mkdir -p "$ISLAND_ARTWORK_BUILD"
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$ISLAND_SDK" -emit-library -static -emit-module -module-name IslandCore \
  Sources/IslandCore/*.swift -o "$ISLAND_ARTWORK_BUILD/libIslandCore.a" \
  -emit-module-path "$ISLAND_ARTWORK_BUILD/IslandCore.swiftmodule"
ISLAND_SOURCES=()
for source in Sources/HiddenIsland/*.swift; do
  if [[ "$source" != */main.swift && "$source" != */"OverlayController 2.swift" ]]; then ISLAND_SOURCES+=("$source"); fi
done
xcrun swiftc -sdk "$ISLAND_SDK" -I "$ISLAND_ARTWORK_BUILD" -L "$ISLAND_ARTWORK_BUILD" -lIslandCore \
  "${ISLAND_SOURCES[@]}" Tests/ArtworkTests/main.swift -o "$ISLAND_ARTWORK_BUILD/run"
"$ISLAND_ARTWORK_BUILD/run"
