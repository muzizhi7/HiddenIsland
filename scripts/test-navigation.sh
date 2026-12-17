#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ISLAND_NAV_BUILD="$PWD/.build/navigation-tests"
mkdir -p "$ISLAND_NAV_BUILD"
xcrun swiftc -emit-library -static -emit-module -module-name IslandCore Sources/IslandCore/*.swift \
  -o "$ISLAND_NAV_BUILD/libIslandCore.a" -emit-module-path "$ISLAND_NAV_BUILD/IslandCore.swiftmodule"
xcrun swiftc -I "$ISLAND_NAV_BUILD" -L "$ISLAND_NAV_BUILD" -lIslandCore \
  Tests/NavigationTests/main.swift -o "$ISLAND_NAV_BUILD/run"
"$ISLAND_NAV_BUILD/run"
