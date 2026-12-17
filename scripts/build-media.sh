#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

ROOT_DIR="$PWD"
SOURCE_DIR="$ROOT_DIR/Vendor/MediaRemoteAdapter"
CMAKE_DIR="$ROOT_DIR/.build/media-cmake"
OUTPUT_DIR="$ROOT_DIR/.build/media"
FRAMEWORK_NAME="MediaRemoteAdapter.framework"
FRAMEWORK_OUTPUT="$OUTPUT_DIR/$FRAMEWORK_NAME"

test -f "$SOURCE_DIR/CMakeLists.txt"
test -f "$SOURCE_DIR/bin/mediaremote-adapter.pl"
test -f "$SOURCE_DIR/LICENSE"
mkdir -p "$CMAKE_DIR" "$OUTPUT_DIR"

cmake -S "$SOURCE_DIR" -B "$CMAKE_DIR" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES="$(uname -m)" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0
cmake --build "$CMAKE_DIR" --target MediaRemoteAdapter --parallel

case "$FRAMEWORK_OUTPUT" in
  "$ROOT_DIR/.build/media/"*) rm -rf "$FRAMEWORK_OUTPUT" ;;
  *) printf 'Refusing unsafe framework output path: %s\n' "$FRAMEWORK_OUTPUT" >&2; exit 1 ;;
esac
ditto "$CMAKE_DIR/$FRAMEWORK_NAME" "$FRAMEWORK_OUTPUT"
cp "$SOURCE_DIR/bin/mediaremote-adapter.pl" "$OUTPUT_DIR/mediaremote-adapter.pl"
cp "$SOURCE_DIR/LICENSE" "$OUTPUT_DIR/LICENSE"
chmod 755 "$OUTPUT_DIR/mediaremote-adapter.pl"
codesign --force --deep --sign - "$FRAMEWORK_OUTPUT"

printf '%s\n' \
  "$FRAMEWORK_OUTPUT" \
  "$OUTPUT_DIR/mediaremote-adapter.pl" \
  "$OUTPUT_DIR/LICENSE"
