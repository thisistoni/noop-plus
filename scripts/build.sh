#!/bin/sh
# Builds for the simulator with one shared cache. Extra arguments go to xcodebuild.
cd "$(dirname "$0")/.." && xcodegen generate -q && xcodebuild -project Noop.xcodeproj -scheme Noop -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath DerivedData -quiet CODE_SIGNING_ALLOWED=NO "$@"
