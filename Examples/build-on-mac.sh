#!/bin/bash
# Builds one of the examples with Xcode, to compare it with what PocketBuild makes.
# Leaves two files on the Desktop: <name>-xcode.ipa to sign and install, and <name>-xcode-details.zip with
# the IPA, Xcode's messages, a list of its pictures, and what the compiler wrote about App Intents. The user's name is taken out of the messages.
set -euo pipefail
name=${1:-WidgetReport}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
echo "Getting the $name example"
curl -fsSL https://codeload.github.com/BuildKnowledge81/PocketBuild/tar.gz/refs/heads/phone-compiler-next | tar xz
cd PocketBuild-*/Examples/"$name"
system=iOS sdk=iphoneos
grep -q appletvos "$name.xcodeproj/project.pbxproj" && system=tvOS sdk=appletvos
echo "Building, which can take a few minutes"
if ! xcodebuild -project "$name.xcodeproj" -scheme "$name" -configuration Release -destination "generic/platform=$system" \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO build > build.log 2>&1; then
    cp build.log ~/Desktop/"$name"-errors.txt
    grep -E 'error:' build.log | sort -u | head -20 || tail -20 build.log
    echo "It didn't build. The details are in $name-errors.txt on the Desktop."
    exit 1
fi
mkdir -p Payload details
cp -R "build/Build/Products/Release-$sdk/$name.app" Payload/
rm -f ~/Desktop/"$name"-xcode.ipa ~/Desktop/"$name"-xcode-details.zip
zip -qry ~/Desktop/"$name"-xcode.ipa Payload
sed -e "s|$HOME|~|g" -e "s|$(id -un)|user|g" build.log > details/build-log.txt
find build/Build/Intermediates.noindex -name '*.swiftconstvalues' -exec cp {} details/ \;
for catalog in $(find Payload -name Assets.car); do xcrun assetutil --info "$catalog" > "details/$(basename "$(dirname "$catalog")")-assets.json" || true; done
cp ~/Desktop/"$name"-xcode.ipa details/
(cd details && zip -qr ~/Desktop/"$name"-xcode-details.zip .)
echo "Done. $name-xcode.ipa and $name-xcode-details.zip are on the Desktop."
