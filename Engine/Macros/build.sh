#!/bin/bash
# Builds Apple's macros for iPhone (SwiftUI, SwiftData, Foundation, on-device AI) and collects the libraries they need.
# Works on Linux: apt install lld llvm
#
# Usage: build.sh <compiler folder> <standard library folder from build-stdlib.sh> <output folder>
# The output goes in the app's Frameworks folder, and Licenses.txt in the app itself. SWIFT is the matching Swift toolchain's usr folder.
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
# Apple doesn't publish most of its macros. This open-source project recreates them and compares its results with Apple's.
others=$work/others
git init -q "$others"
git -C "$others" fetch -q --depth 1 https://github.com/xtool-org/OpenAppleMacros 4c5d7cad3c01f50629ac06141a112bcdaf17a77e
git -C "$others" checkout -q FETCH_HEAD
find "$others/Sources" -name '*.swift' -exec sed -i \
    's/^import OpenAppleMacrosBase$/import SwiftSyntax; import SwiftSyntaxMacros; import SwiftSyntaxBuilder/' {} +

# Symbols that every class written in Swift needs, and that the small link files leave out.
stub() { printf '%s\n' "--- !tapi-tbd" "tbd-version: 4" "targets: [ arm64-ios ]" "install-name: '$2'" "exports:" \
    "  - targets: [ arm64-ios ]" "    symbols: [ $3 ]" "..." > "$sdk/lib$1.tbd"; }
stub MacroClasses /usr/lib/swift/libswiftCore.dylib '"_OBJC_CLASS_$__TtCs12_SwiftObject", "_OBJC_METACLASS_$__TtCs12_SwiftObject"'
stub MacroCache /usr/lib/libobjc.A.dylib __objc_empty_cache

# make <module> <sources...>: every macro's library is called after the module that Apple's frameworks ask for.
# Nothing in a library uses the macros, so -enable-testing is what keeps the compiler from leaving them out.
make() {
    local module=$1; shift
    "$swift/bin/swift-frontend" -frontend -c -O -wmo -target arm64-apple-ios17.0 -sdk "$work/sdk" -resource-dir "$stdlib/resources" \
        -module-cache-path "$work/cache" -module-name "$module" -swift-version 5 -enable-objc-interop -parse-as-library \
        -runtime-compatibility-version none -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import \
        -enable-testing -D FOUNDATION_FRAMEWORK -suppress-warnings -I "$work/include" "$@" -o "$work/$module.o"
    "$linker" -dylib -arch arm64 -platform_version ios 17.0 26.0 -headerpad 0x1000 -dead_strip -dead_strip_dylibs \
        -syslibroot "$work/sdk" -L"$sdk/swift" -L"$host" \
        -install_name "@rpath/lib$module.dylib" -rpath /usr/lib/swift -o "$output/lib$module.dylib" "$work/$module.o" \
        -lSystem -lobjc -lswiftCore -lSwiftSyntax -lSwiftSyntaxMacros -lSwiftSyntaxBuilder -lSwiftDiagnostics -lSwiftIfConfig -lMacroClasses -lMacroCache
}
theirs=$others/Sources base=$others/Sources/OpenAppleMacrosBase
sed -i 's/^private struct AnimatableContext: Codable/struct AnimatableContext/' "$theirs/SwiftUIMacros/AnimatableMacro.swift"
make SwiftUIMacros "$here"/{SwiftUIMacros,AnimatableNote}.swift "$theirs/SwiftUIMacros/AnimatableMacro.swift" "$base/MacroError.swift"
make SwiftDataMacros "$theirs"/SwiftDataMacros/{StubMacros,PersistedPropertyMacro,PersistentModelMacro}.swift
make FoundationMacros "$theirs"/FoundationMacros/Vendored/{PredicateMacro,BundleMacro}.swift
make FoundationModelsMacros "$theirs"/FoundationModelsMacros/{GenerableMacro,GuideMacro,SessionPropertyEntryMacro}.swift "$base/MacroError.swift"
sed '/^package var all/,/^}/d' "$theirs/PreviewsMacros/Macros.swift" > "$work/Previews.swift"
make PreviewsMacros "$work/Previews.swift"
cp "$host"/*.dylib "$host"/plugins/*.dylib "$output/"
echo "Made $output"
