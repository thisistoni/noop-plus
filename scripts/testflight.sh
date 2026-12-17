#!/bin/sh
# Builds a release, signs it for the App Store and uploads it to TestFlight.
# Needs an App Store Connect API key and App Store profiles; the paths come from the environment:
#   ASC_KEY (.p8 file), ASC_KEY_ID, ASC_ISSUER, EXPORT_OPTIONS (plist)
set -e
cd "$(dirname "$0")/.."
xcodegen generate -q
A=DerivedData/Noop.xcarchive
rm -rf "$A"
xcodebuild -project Noop.xcodeproj -scheme Noop -configuration Release -destination generic/platform=iOS -derivedDataPath DerivedData -archivePath "$A" -quiet CURRENT_PROJECT_VERSION="$(date +%y%m%d%H%M)" archive
rm -rf DerivedData/Build/Intermediates.noindex/ArchiveIntermediates
xcodebuild -exportArchive -archivePath "$A" -exportOptionsPlist "$EXPORT_OPTIONS" -exportPath DerivedData/export -authenticationKeyPath "$ASC_KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER"
