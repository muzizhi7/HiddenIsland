#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/auxiliary-tests
xcrun swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macosx13.0" \
  Sources/HiddenIsland/AuxiliaryInteractionTracker.swift Tests/AuxiliaryTests/main.swift \
  -o .build/auxiliary-tests/run
.build/auxiliary-tests/run
