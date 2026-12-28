#!/bin/bash
# Builds the PocketBuild app on a Mac with Xcode, without the compiler, which is added afterwards.
# Leaves PocketBuild-app.zip on the Desktop. It only has PocketBuild in it, nothing of Apple's.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
echo "Getting PocketBuild's code"
curl -fsSL https://codeload.github.com/BuildKnowledge81/PocketBuild/tar.gz/refs/heads/phone-compiler-next | tar xz
cd PocketBuild-*
echo "Building, which can take a few minutes"
if ! xcodebuild -project App/PocketBuild.xcodeproj -scheme PocketBuild -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO build > build.log 2>&1; then
    cp build.log ~/Desktop/PocketBuild-errors.txt
    grep -E 'error:' build.log | sort -u | head -20 || tail -20 build.log
    echo "It didn't build. The details are in PocketBuild-errors.txt on the Desktop."
    exit 1
fi
mkdir Payload && cp -R build/Build/Products/Release-iphoneos/PocketBuild.app Payload/
rm -f ~/Desktop/PocketBuild-app.zip
zip -qry ~/Desktop/PocketBuild-app.zip Payload
echo "Done. PocketBuild-app.zip is on the Desktop."
