#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ISLAND_INTERACTION_BUILD="$PWD/.build/interaction-tests"
mkdir -p "$ISLAND_INTERACTION_BUILD"
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$ISLAND_SDK" -emit-library -static -emit-module -module-name IslandCore \
  Sources/IslandCore/*.swift -o "$ISLAND_INTERACTION_BUILD/libIslandCore.a" \
  -emit-module-path "$ISLAND_INTERACTION_BUILD/IslandCore.swiftmodule"
ISLAND_SOURCES=()
for source in Sources/HiddenIsland/*.swift; do
  if [[ "$source" != */main.swift && "$source" != */"OverlayController 2.swift" ]]; then ISLAND_SOURCES+=("$source"); fi
done
xcrun swiftc -sdk "$ISLAND_SDK" -I "$ISLAND_INTERACTION_BUILD" -L "$ISLAND_INTERACTION_BUILD" -lIslandCore \
  "${ISLAND_SOURCES[@]}" Tests/InteractionTests/main.swift -o "$ISLAND_INTERACTION_BUILD/run"
"$ISLAND_INTERACTION_BUILD/run"
