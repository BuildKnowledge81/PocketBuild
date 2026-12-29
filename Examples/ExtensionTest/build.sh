#!/bin/bash
# Makes ExtensionTest.ipa on Linux or macOS: an app with an extension in it, to see whether a signing service can sign both.
# Needs clang and LLVM's own ld64.lld (apt install lld-18), but no Xcode or Apple SDK. Usage: build.sh [output.ipa]
set -euo pipefail
output=$(realpath -m "${1:-ExtensionTest.ipa}")
cd "$(dirname "$0")"
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
linker=${LD64_LLD:-$(command -v ld64.lld-18 || command -v ld64.lld)}
stubs=../HelloPhone/stubs
# Where an extension starts, instead of in a main function of its own.
printf '%s\n' "--- !tapi-tbd" "tbd-version: 4" "targets: [ arm64-ios ]" \
    "install-name: '/System/Library/Frameworks/Foundation.framework/Foundation'" "exports:" \
    "  - targets: [ arm64-ios ]" "    symbols: [ _NSExtensionMain ]" "..." > "$work/Foundation.tbd"
app=$work/Payload/ExtensionTest.app inner=$work/Payload/ExtensionTest.app/PlugIns/ShareTest.appex
mkdir -p "$inner"
for name in app extension; do
    ${CC:-clang} -target arm64-apple-ios15.0 -ffreestanding -Os -Wall -Wno-unused-parameter -Wno-unused-function -c $name.c -o "$work/$name.o"
done
link() { "$linker" -arch arm64 -platform_version ios 15.0 17.0 -headerpad 0x1000 -dead_strip "$@" $stubs/libSystem.tbd $stubs/libobjc.tbd -needed_library $stubs/UIKit.tbd; }
link -o "$app/ExtensionTest" "$work/app.o" -needed_library $stubs/Foundation.tbd
link -application_extension -e _NSExtensionMain -o "$inner/ShareTest" "$work/extension.o" -needed_library "$work/Foundation.tbd"
python3 - "$app" "$inner" <<'P'
import plistlib, sys
def write(folder, name, identifier, kind, extra):
    plistlib.dump({"CFBundleExecutable": name, "CFBundleIdentifier": identifier, "CFBundleName": name, "CFBundleDisplayName": "Extension Test",
        "CFBundlePackageType": kind, "CFBundleInfoDictionaryVersion": "6.0", "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0",
        "CFBundleSupportedPlatforms": ["iPhoneOS"], "CFBundleDevelopmentRegion": "en", "MinimumOSVersion": "15.0", "UIDeviceFamily": [1], **extra},
        open(folder + "/Info.plist", "wb"), fmt=plistlib.FMT_BINARY)
write(sys.argv[1], "ExtensionTest", "com.pocketbuild.extensiontest", "APPL", {"LSRequiresIPhoneOS": True, "UILaunchScreen": {},
    "UIRequiredDeviceCapabilities": ["arm64"], "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"]})
write(sys.argv[2], "ShareTest", "com.pocketbuild.extensiontest.share", "XPC!", {"NSExtension": {
    "NSExtensionPointIdentifier": "com.apple.share-services", "NSExtensionPrincipalClass": "ShareScreen",
    "NSExtensionAttributes": {"NSExtensionActivationRule": {"NSExtensionActivationSupportsText": True}}}})
P
rm -f "$output"
(cd "$work" && zip -qry "$output" Payload)
echo "Made $output"
