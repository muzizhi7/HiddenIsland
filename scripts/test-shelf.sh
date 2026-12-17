#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

BUILD_DIR="$PWD/.build/shelf-tests"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
TARGET_ARCH="$(uname -m)-apple-macosx13.0"

mkdir -p "$BUILD_DIR"
xcrun swiftc -sdk "$SDK_PATH" -target "$TARGET_ARCH" -typecheck \
  Sources/HiddenIsland/ShelfStore.swift Sources/HiddenIsland/ShelfView.swift \
  Sources/HiddenIsland/AuxiliaryInteractionTracker.swift Sources/HiddenIsland/ShelfDragSource.swift
xcrun swiftc -sdk "$SDK_PATH" -target "$TARGET_ARCH" \
  Sources/HiddenIsland/ShelfStore.swift Tests/ShelfTests/main.swift \
  -o "$BUILD_DIR/run"
"$BUILD_DIR/run"
