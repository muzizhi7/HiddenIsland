#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ISLAND_DEST="$HOME/Applications/HiddenIsland.app"
if [[ -e "$ISLAND_DEST" ]]; then
  ISLAND_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$ISLAND_DEST/Contents/Info.plist")"
  if [[ "$ISLAND_BUNDLE_ID" != "local.hiddenisland.app" ]]; then
    printf '%s\n' 'Destination belongs to another application; installation stopped.' >&2
    exit 1
  fi
fi
mkdir -p "$HOME/Applications"
ditto --norsrc --noextattr dist/HiddenIsland.app "$ISLAND_DEST"
xattr -cr "$ISLAND_DEST"
codesign --verify --deep --strict "$ISLAND_DEST"
ditto -c -k --keepParent --norsrc --noextattr "$ISLAND_DEST" dist/HiddenIsland-macOS.zip
printf '%s\n' "$ISLAND_DEST"
