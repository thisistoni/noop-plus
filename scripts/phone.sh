#!/bin/sh
# Builds the fast version, signs it and installs it on your iPhone.
# The phone's id comes as an argument or from the file Config/phone. `xcrun devicectl list devices` shows it.
cd "$(dirname "$0")/.." && P=${1:-$(cat Config/phone)} && xcodegen generate -q && xcodebuild -project Noop.xcodeproj -scheme Noop -configuration Release -destination "id=$P" -derivedDataPath DerivedData -quiet build && xcrun devicectl device install app --device "$P" DerivedData/Build/Products/Release-iphoneos/Noop.app
