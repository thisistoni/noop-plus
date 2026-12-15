#!/bin/sh
# Makes Noop+.ipa without a signature, for Feather, Sideloadly, AltStore and the like. They sign it for you.
cd "$(dirname "$0")/.." && xcodegen generate -q && xcodebuild -project Noop.xcodeproj -scheme Noop -configuration Release -destination 'generic/platform=iOS' -derivedDataPath DerivedData -quiet CODE_SIGNING_ALLOWED=NO APP_ID=dev.noopplus.app build || exit 1
T=$(mktemp -d) && mkdir "$T/Payload" && cp -R DerivedData/Build/Products/Release-iphoneos/Noop.app "$T/Payload/" && (cd "$T" && zip -qry Noop+.ipa Payload) && mv "$T/Noop+.ipa" . && rm -r "$T" && echo "Noop+.ipa is ready."
