#!/bin/bash
# Builds libswiftCompatibilitySpan.dylib for iPhone from Swift's public source code. Apps that use Swift's Span types and
# also work on iOS versions before 26 need it inside them. Newer versions of iOS have their own. Works on Linux: apt install lld llvm
#
# Usage: build-span.sh <Swift source code from build-stdlib.sh> <standard library folder from build-stdlib.sh> <output file>
# The output goes in the app's Frameworks folder. SWIFT is the matching Swift toolchain's usr folder.
set -euo pipefail
source=$(realpath "$1") stdlib=$(realpath "$2") output=$(realpath -m "$3")
here=$(cd "$(dirname "$0")" && pwd)
swift=${SWIFT:-/usr}
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
mkdir -p "$work/sdk/usr/lib/swift" && cp "$here"/MiniSDK/usr/lib/*.tbd "$work/sdk/usr/lib/" && cp -r "$stdlib"/lib/. "$work/sdk/usr/lib/swift/"
versions=()
while read -r line; do versions+=(-define-availability "$line"); done < <(grep '^SwiftCompatibilitySpan' "$source/utils/availability-macros.def")
features=()
for name in Lifetimes LifetimeDependence BuiltinModule AllowUnsafeAttribute AddressableTypes AddressableParameters; do features+=(-enable-experimental-feature $name); done
cd "$source/stdlib"
"$swift/bin/swift-frontend" -frontend -c -O -wmo -parse-as-library -parse-stdlib -module-abi-name Swift -module-name swiftCompatibilitySpan \
    -DSPAN_COMPATIBILITY_STUB -target arm64-apple-ios15.0 -sdk "$work/sdk" -resource-dir "$stdlib/resources" -module-cache-path "$work/cache" \
    -swift-version 5 -enable-library-evolution -enable-objc-interop -runtime-compatibility-version none -suppress-warnings \
    -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import -disable-availability-checking \
    "${versions[@]}" "${features[@]}" toolchain/CompatibilitySpan/FakeStdlib.swift \
    public/core/Span/{MutableRawSpan,MutableSpan,OutputRawSpan,OutputSpan,RawSpan,Span}.swift -o "$work/span.o"
# Only the Span types themselves; the rest is in every iPhone's own library.
printf '%s\n' '_$ss4SpanV*' '_$ss7RawSpanV*' '_$ss10OutputSpanV*' '_$ss11MutableSpanV*' '_$ss13OutputRawSpanV*' '_$ss14MutableRawSpanV*' > "$work/exports"
"$(command -v ld64.lld-18 || command -v ld64.lld)" -dylib -arch arm64 -platform_version ios 15.0 26.0 -headerpad 0x1000 -dead_strip -x \
    -syslibroot "$work/sdk" -L"$work/sdk/usr/lib/swift" -install_name @rpath/libswiftCompatibilitySpan.dylib -exported_symbols_list "$work/exports" \
    -o "$output" "$work/span.o" -lSystem -lobjc -lswiftCore
echo "Made $output"
