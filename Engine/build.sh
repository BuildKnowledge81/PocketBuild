#!/bin/bash
# Builds BuildEngine.framework: the Swift compiler, Clang and LLD in one library for iPhones. Needs a Mac with Xcode.
# Usage: build.sh <compiler folder> <output folder>
# The compiler folder is what SwiftCompiler/build.sh makes, unpacked from swift-for-iphone.tar.gz.
set -euo pipefail
compiler=$(cd "${1:?Usage: build.sh <compiler folder> <output folder>}" && pwd)
mkdir -p "${2:?Usage: build.sh <compiler folder> <output folder>}" && output=$(cd "$2" && pwd)
cd "$(dirname "$0")"
library="$compiler/LLVM.xcframework/ios-arm64"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
work=$(mktemp -d)
target=(-target arm64-apple-ios16.0 -isysroot "$sdk")

xcrun clang++ "${target[@]}" -std=c++17 -Os -fvisibility=hidden -w -DWITH_SWIFT -isystem "$library/Headers" -c Engine.cpp -o "$work/Engine.o"
framework="$output/BuildEngine.framework"
rm -rf "$output"/* && mkdir -p "$framework"
# The parts of the compiler written in Swift stay as separate libraries. The header space is for the signing tool.
xcrun clang++ "${target[@]}" -dynamiclib -Wl,-dead_strip -Wl,-headerpad,0x4000 -Wl,-S -Wl,-x \
    -install_name @rpath/BuildEngine.framework/BuildEngine \
    -Wl,-exported_symbol,_pb_clang -Wl,-exported_symbol,_pb_link -Wl,-exported_symbol,_pb_swift \
    "$work/Engine.o" "$library/llvm.a" "$compiler"/CoreCompilerSupportLibs/*.dylib \
    -L"$sdk/usr/lib/swift" -lswiftCore -lobjc -lz -o "$framework/BuildEngine"
cp "$compiler"/CoreCompilerSupportLibs/*.dylib "$output/"
for file in "$output"/*.dylib; do xcrun strip -x "$file" 2>/dev/null || true; done
cat > "$framework/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleExecutable</key><string>BuildEngine</string>
	<key>CFBundleIdentifier</key><string>com.pocketbuild.engine</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>BuildEngine</string>
	<key>CFBundlePackageType</key><string>FMWK</string>
	<key>CFBundleShortVersionString</key><string>2.0</string>
	<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
	<key>CFBundleVersion</key><string>2</string>
	<key>MinimumOSVersion</key><string>16.0</string>
</dict></plist>
P
xcrun nm -gU "$framework/BuildEngine"
ls -la "$output" "$framework"
