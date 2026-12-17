#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ISLAND_SURFACE_BUILD="$PWD/.build/surface-tests"
mkdir -p "$ISLAND_SURFACE_BUILD"
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$ISLAND_SDK" -emit-library -static -emit-module -module-name IslandCore \
  Sources/IslandCore/*.swift -o "$ISLAND_SURFACE_BUILD/libIslandCore.a" \
  -emit-module-path "$ISLAND_SURFACE_BUILD/IslandCore.swiftmodule"
ISLAND_SOURCES=()
for source in Sources/HiddenIsland/*.swift; do
  if [[ "$source" != */main.swift && "$source" != */"OverlayController 2.swift" ]]; then ISLAND_SOURCES+=("$source"); fi
done
xcrun swiftc -sdk "$ISLAND_SDK" -I "$ISLAND_SURFACE_BUILD" -L "$ISLAND_SURFACE_BUILD" -lIslandCore \
  "${ISLAND_SOURCES[@]}" Tests/SurfaceTests/main.swift -o "$ISLAND_SURFACE_BUILD/run"
HIDDEN_ISLAND_DATA_DIR="$ISLAND_SURFACE_BUILD/data" "$ISLAND_SURFACE_BUILD/run"
