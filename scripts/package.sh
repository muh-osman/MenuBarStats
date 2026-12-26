#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="$root/.build/release/MenuBarStats"
app="$root/MenuBarStats.app"

if [[ ! -x "$binary" ]]; then
  echo "Build the release binary first: swift build -c release" >&2
  exit 1
fi

icon="$root/Support/AppIcon.icns"
if [[ ! -f "$icon" ]]; then
  echo "Missing app icon: $icon" >&2
  exit 1
fi

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/MenuBarStats"
cp "$root/Support/Info.plist" "$app/Contents/Info.plist"
cp "$icon" "$app/Contents/Resources/AppIcon.icns"
chmod +x "$app/Contents/MacOS/MenuBarStats"
codesign --force --sign - "$app"
echo "Packaged $app"
