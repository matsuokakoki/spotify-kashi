#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --disable-sandbox -c release --product QuickLyrics
app="$PWD/dist/QuickLyrics.app"
mkdir -p "$app/Contents/MacOS" "$HOME/Applications"
cp "$(swift build --disable-sandbox -c release --show-bin-path)/QuickLyrics" "$app/Contents/MacOS/QuickLyrics"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
ditto "$app" "$HOME/Applications/QuickLyrics.app"
open "$HOME/Applications/QuickLyrics.app"
echo "Installed: $HOME/Applications/QuickLyrics.app"
