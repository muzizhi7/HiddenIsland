#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

BUILD_DIR="$PWD/.build/media-tests"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
TARGET_ARCH="$(uname -m)-apple-macosx13.0"

mkdir -p "$BUILD_DIR"
xcrun swiftc -sdk "$SDK_PATH" -target "$TARGET_ARCH" \
  -emit-library -static -emit-module -enable-testing -module-name IslandCore \
  Sources/IslandCore/*.swift -o "$BUILD_DIR/libIslandCore.a" \
  -emit-module-path "$BUILD_DIR/IslandCore.swiftmodule"
xcrun swiftc -sdk "$SDK_PATH" -target "$TARGET_ARCH" \
  -I "$BUILD_DIR" -L "$BUILD_DIR" -lIslandCore \
  Sources/HiddenIsland/MediaMonitor.swift Tests/MediaTests/main.swift \
  -o "$BUILD_DIR/run"
"$BUILD_DIR/run"
