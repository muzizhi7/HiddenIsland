#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/history-tests
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -emit-library -static -emit-module -enable-testing -module-name IslandCore \
  Sources/IslandCore/TaskState.swift -o .build/history-tests/libIslandCore.a \
  -emit-module-path .build/history-tests/IslandCore.swiftmodule
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -I .build/history-tests -L .build/history-tests -lIslandCore \
  Sources/HiddenIsland/TaskHistoryStore.swift Tests/HistoryTests/main.swift \
  -o .build/history-tests/run
.build/history-tests/run
