#!/bin/bash
# Builds SwiftUIMacros.swift for iPhone and collects the other macro libraries. Works on Linux: apt install lld llvm
#
# Usage: build.sh <compiler folder> <standard library folder from build-stdlib.sh> <output folder>
# The output goes in the app's Frameworks folder. SWIFT is the matching Swift toolchain's usr folder.
set -euo pipefail
host=$(realpath "$1")/SwiftToolchain-iphoneos/lib/swift/host
stdlib=$(realpath "$2") output=$(realpath -m "$3")
here=$(cd "$(dirname "$0")" && pwd)
swift=${SWIFT:-/usr}
linker=$(command -v ld64.lld-18 || command -v ld64.lld)
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
sdk=$work/sdk/usr/lib
mkdir -p "$sdk/swift/_Concurrency.swiftmodule" "$work/include" "$output"
cp "$here"/../MiniSDK/usr/lib/*.tbd "$sdk/" && cp -r "$stdlib"/lib/. "$sdk/swift/"

flags=(-target arm64-apple-ios17.0 -enable-library-evolution -swift-version 5 -O
    -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import)
# The syntax library mentions this module, but nothing here uses it.
printf '%s\n' "// swift-interface-format-version: 1.0" "// swift-compiler-version: Swift version 6.4" \
    "// swift-module-flags: ${flags[*]} -module-name _Concurrency" "import Swift" > "$sdk/swift/_Concurrency.swiftmodule/arm64-apple-ios.swiftinterface"
for module in "$host"/*.swiftmodule; do
    mkdir "$work/include/$(basename "$module")"
    cp "$module/arm64-apple-ios.swiftinterface" "$work/include/$(basename "$module")/"
done
"$swift/bin/swift-frontend" -frontend -c -O -target arm64-apple-ios17.0 -sdk "$work/sdk" -resource-dir "$stdlib/resources" \
    -module-cache-path "$work/cache" -module-name SwiftUIMacros -swift-version 5 -enable-objc-interop -parse-as-library \
    -runtime-compatibility-version none -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import \
    -I "$work/include" "$here/SwiftUIMacros.swift" -o "$work/macros.o"
"$linker" -dylib -arch arm64 -platform_version ios 17.0 26.0 -headerpad 0x1000 -dead_strip -syslibroot "$work/sdk" -L"$sdk/swift" -L"$host" \
    -install_name @rpath/libSwiftUIMacros.dylib -rpath /usr/lib/swift -o "$output/libSwiftUIMacros.dylib" "$work/macros.o" \
    -lSystem -lobjc -lswiftCore -lSwiftSyntax -lSwiftSyntaxMacros -lSwiftSyntaxBuilder -lSwiftDiagnostics
cp "$host"/*.dylib "$host"/plugins/*.dylib "$output/"
echo "Made $output"
