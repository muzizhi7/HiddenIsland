#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/integration-tests
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -emit-library -static -emit-module -module-name IslandCore \
  Sources/IslandCore/*.swift -o .build/integration-tests/libIslandCore.a \
  -emit-module-path .build/integration-tests/IslandCore.swiftmodule
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -I .build/integration-tests -L .build/integration-tests -lIslandCore \
  Sources/HiddenIsland/AppModel.swift Sources/HiddenIsland/AppCatalog.swift \
  Sources/HiddenIsland/MediaMonitor.swift Sources/HiddenIsland/ShelfStore.swift \
  Sources/HiddenIsland/TaskHistoryStore.swift Sources/HiddenIsland/CountdownStore.swift \
  Tests/IntegrationTests/main.swift -o .build/integration-tests/run
.build/integration-tests/run
