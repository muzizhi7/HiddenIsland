#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/countdown-tests
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
TARGET="$(uname -m)-apple-macosx13.0"
xcrun swiftc -sdk "$ISLAND_SDK" -target "$TARGET" \
  -emit-library -static -emit-module -enable-testing -module-name IslandCore \
  Sources/IslandCore/CountdownState.swift \
  -o .build/countdown-tests/libIslandCore.a \
  -emit-module-path .build/countdown-tests/IslandCore.swiftmodule
xcrun swiftc -sdk "$ISLAND_SDK" -target "$TARGET" \
  -I .build/countdown-tests -L .build/countdown-tests -lIslandCore \
  Sources/HiddenIsland/CountdownStore.swift \
  Sources/HiddenIsland/CountdownView.swift \
  Tests/CountdownTests/main.swift \
  -o .build/countdown-tests/run
.build/countdown-tests/run
