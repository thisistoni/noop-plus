#!/bin/sh
# Makes Noop+.ipa without a signature, for Feather, Sideloadly, AltStore and the like. They sign it for you.
# Nothing in it may say where it was built, because that folder carries the name of the account:
# the prefix maps and ConciseMagicFile keep the folder out of the code, and strip takes the debug symbols, which name it too.
cd "$(dirname "$0")/.." || exit 1
xcodegen generate -q && xcodebuild -project Noop.xcodeproj -scheme Noop -configuration Release -destination 'generic/platform=iOS' -derivedDataPath DerivedData -quiet \
  CODE_SIGNING_ALLOWED=NO APP_ID=dev.noopplus.app \
  "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map $PWD=. -enable-upcoming-feature ConciseMagicFile" \
  "OTHER_CFLAGS=\$(inherited) -ffile-prefix-map=$PWD=." build || exit 1
T=$(mktemp -d) && mkdir "$T/Payload" && cp -R DerivedData/Build/Products/Release-iphoneos/Noop.app "$T/Payload/" || exit 1
A="$T/Payload/Noop.app"
xcrun strip -S -x "$A/Noop" || exit 1
for X in "$A"/PlugIns/*.appex; do xcrun strip -S -x "$X/$(basename "$X" .appex)" || exit 1; done
if grep -r -q -a -F "$HOME" "$A"; then echo "The app still names $HOME, so no .ipa was made."; rm -r "$T"; exit 1; fi
(cd "$T" && zip -qry Noop+.ipa Payload) && mv "$T/Noop+.ipa" . && rm -r "$T" && echo "Noop+.ipa is ready."
