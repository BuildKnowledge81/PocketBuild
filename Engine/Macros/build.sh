#!/bin/bash
# Builds macros for iPhone and collects the libraries they need: Apple's (SwiftUI, SwiftData, Foundation, on-device AI),
# and those of well-known packages, because iOS only runs code that was signed with PocketBuild.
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
# Packages look for modules with these names to find out which version of the syntax library they get.
for version in 509 510 600 601 602 603 604; do
    mkdir "$work/include/SwiftSyntax$version.swiftmodule"
    sed "s/-module-name _Concurrency/-module-name SwiftSyntax$version/" "$sdk/swift/_Concurrency.swiftmodule/arm64-apple-ios.swiftinterface" \
        > "$work/include/SwiftSyntax$version.swiftmodule/arm64-apple-ios.swiftinterface"
done
# Apple doesn't publish most of its macros. This open-source project recreates them and compares its results with Apple's.
others=$work/others
fetch() { # <folder> <repository on GitHub> <commit>
    git init -q "$1"
    git -C "$1" fetch -q --depth 1 "https://github.com/$2" "$3"
    git -C "$1" checkout -q FETCH_HEAD
}
fetch "$others" xtool-org/OpenAppleMacros 4c5d7cad3c01f50629ac06141a112bcdaf17a77e
find "$others/Sources" -name '*.swift' -exec sed -i \
    's/^import OpenAppleMacrosBase$/import SwiftSyntax; import SwiftSyntaxMacros; import SwiftSyntaxBuilder/' {} +

# Symbols that every class written in Swift needs, and that the small link files leave out.
stub() { printf '%s\n' "--- !tapi-tbd" "tbd-version: 4" "targets: [ arm64-ios ]" "install-name: '$2'" "exports:" \
    "  - targets: [ arm64-ios ]" "    symbols: [ $3 ]" "..." > "$sdk/lib$1.tbd"; }
stub MacroClasses /usr/lib/swift/libswiftCore.dylib '"_OBJC_CLASS_$__TtCs12_SwiftObject", "_OBJC_METACLASS_$__TtCs12_SwiftObject"'
stub MacroCache /usr/lib/libobjc.A.dylib __objc_empty_cache

# compile <module> <sources...>
# Nothing in a library uses the macros, so -enable-testing is what keeps the compiler from leaving them out.
compile() {
    local module=$1; shift
    "$swift/bin/swift-frontend" -frontend -c -O -wmo -target arm64-apple-ios17.0 -sdk "$work/sdk" -resource-dir "$stdlib/resources" \
        -module-cache-path "$work/cache" -module-name "$module" -swift-version 5 -enable-objc-interop -parse-as-library \
        -runtime-compatibility-version none -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import \
        -enable-testing -package-name macros -D CasePaths -D FOUNDATION_FRAMEWORK -suppress-warnings -I "$work/include" "$@" \
        -emit-module-path "$work/include/$module.swiftmodule" -o "$work/$module.o"
}
# link <module> <modules that go in the same library...>: every macro's library is called after the module that Apple's frameworks ask for.
link() {
    local module=$1; shift
    "$linker" -dylib -arch arm64 -platform_version ios 17.0 26.0 -headerpad 0x1000 -dead_strip -dead_strip_dylibs \
        -syslibroot "$work/sdk" -L"$sdk/swift" -L"$host" \
        -install_name "@rpath/lib$module.dylib" -rpath /usr/lib/swift -o "$output/lib$module.dylib" "$work/$module.o" "${@/#/$work/}" \
        -lSystem -lobjc -lswiftCore -lSwiftSyntax -lSwiftSyntaxMacros -lSwiftSyntaxBuilder -lSwiftDiagnostics -lSwiftIfConfig \
        -lSwiftParser -lSwiftOperators -lSwiftSyntaxMacroExpansion -lSwiftBasicFormat -lMacroClasses -lMacroCache
}
make() { compile "$@" && link "$1"; }
theirs=$others/Sources base=$others/Sources/OpenAppleMacrosBase
sed -i 's/^private struct AnimatableContext: Codable/struct AnimatableContext/' "$theirs/SwiftUIMacros/AnimatableMacro.swift"
make SwiftUIMacros "$here"/{SwiftUIMacros,AnimatableNote}.swift "$theirs/SwiftUIMacros/AnimatableMacro.swift" "$base/MacroError.swift"
make SwiftDataMacros "$theirs"/SwiftDataMacros/{StubMacros,PersistedPropertyMacro,PersistentModelMacro}.swift
make FoundationMacros "$theirs"/FoundationMacros/Vendored/{PredicateMacro,BundleMacro}.swift
# The conditions of tips work like #Predicate, and can also count when something happened. TipKit has its own code for that.
sed -e 's/\\(raw: moduleName())::build_/build_/' -e 's/^private let _knownSupportedFunctions.*/&\
    FunctionStructure("donatedWithin", arguments: [.unlabeled]),/' "$theirs/FoundationMacros/Vendored/PredicateMacro.swift" > "$work/TipConditions.swift"
make TipKitMacros "$here/TipKitMacros.swift" "$work/TipConditions.swift"
make FoundationModelsMacros "$theirs"/FoundationModelsMacros/{GenerableMacro,GuideMacro,SessionPropertyEntryMacro}.swift "$base/MacroError.swift"
sed '/^package var all/,/^}/d' "$theirs/PreviewsMacros/Macros.swift" > "$work/Previews.swift"
make PreviewsMacros "$work/Previews.swift"

# sources <folder>: the code in a folder, without the part that makes a program of it.
sources() {
    local file
    find -L "$1" -name '*.swift' | LC_ALL=C sort | while read -r file; do
        grep -q '^@main' "$file" && continue
        sed -i -E -e '/^ *(public |package |internal )?import (SwiftCompilerPlugin|Foundation)$/d' -e 's/^( *)(public|package|internal) import /\1import /' "$file"
        echo "$file"
    done
}
# package <module> <repository> [module that it needs...]: the macros of a package. The text it shows goes in PackageMacros.swift.
# CasePaths is an optional feature of some packages that adds to their macros without changing the rest.
package() {
    local module=$1 repository=$2 folder=$work/packages/$2/Sources files; shift 2
    # The end of a gzip file has a code that changes when the macros do.
    echo "$module $repository $(find -L "$folder/$module" -name '*.swift' | LC_ALL=C sort | tr '\n' '\0' | xargs -0 cat | gzip -c | tail -c 8 | head -c 4 | od -An -tx4 | tr -d ' ')"
    mapfile -t files < <(sources "$folder/$module")
    [ ${#files[@]} -gt 0 ] || { echo "$repository has no $module"; return 1; }
    compile "$module" "$here/PackageText.swift" "${files[@]}" && link "$module" "${@/%/.o}"
}
get() { mkdir -p "$work/packages/$1" && fetch "$work/packages/$1" "pointfreeco/swift-$1" "$2"; }
# all <commands...>: runs them at the same time.
all() {
    local jobs=() command job
    for command in "$@"; do $command & jobs+=($!); done
    for job in "${jobs[@]}"; do wait "$job"; done
}
all "get case-paths 62b28ae0c444549f8a9ea398fbe3d809937737e8" "get perception 597afd46249f4a71885b95d26b26cc5b893daf32" \
    "get dependencies 2f83b70a6fbf45795dd40ccaa907bad3c8d93fe1" "get navigation 7e95e5e9ff0a64f6ad8bca59083f8d6ba381b6ff" \
    "get composable-architecture c4dad0517b008811670a2a6a984b6334d044d070" "get debug-snapshots a55c8408bec0b8bdeab281fcecc7b9bc5a4ae46c" \
    "get structured-queries 72d536d5f0319097612bea961e356f4223efd926"
# These are 1.11.1, 2.0.12, 1.17.2, 2.11.2, 1.27.1, 0.5.4 and 0.39.2.
compile CasePathsMacrosSupport $(sources "$work/packages/case-paths/Sources/CasePathsMacrosSupport")
compile DebugSnapshotsMacrosSupport $(sources "$work/packages/debug-snapshots/Sources/DebugSnapshotsMacrosSupport")
all "package CasePathsMacros case-paths CasePathsMacrosSupport" "package PerceptionMacros perception" \
    "package DependenciesMacrosPlugin dependencies" "package SwiftNavigationMacros navigation CasePathsMacrosSupport" \
    "package ComposableArchitectureMacros composable-architecture" "package DebugSnapshotsMacros debug-snapshots DebugSnapshotsMacrosSupport" \
    "package StructuredQueriesMacros structured-queries CasePathsMacrosSupport" "package StructuredQueriesSQLiteMacros structured-queries"

cp "$host"/*.dylib "$host"/plugins/*.dylib "$output/"
echo "Made $output"
