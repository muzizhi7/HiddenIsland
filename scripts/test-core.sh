#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/core-tests
ISLAND_SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -emit-library -static -emit-module -enable-testing -module-name IslandCore \
  Sources/IslandCore/*.swift -o .build/core-tests/libIslandCore.a \
  -emit-module-path .build/core-tests/IslandCore.swiftmodule
xcrun swiftc -sdk "$ISLAND_SDK" -target "$(uname -m)-apple-macosx13.0" \
  -I .build/core-tests -L .build/core-tests -lIslandCore \
  Tests/IslandCoreTests/TaskStateTests.swift Tests/CLTRunner/main.swift \
  -o .build/core-tests/run
.build/core-tests/run
