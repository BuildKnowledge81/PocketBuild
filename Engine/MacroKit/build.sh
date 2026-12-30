#!/bin/bash
# Makes the parts that PocketBuild needs to make a package's own macros on the phone: Swift's standard library for WebAssembly, and
# the swift-syntax package, which macros are written with. Macros made with them are run by Engine/MacroServer.
# Works on Linux: apt install clang lld llvm zip
#
# Usage: build.sh <Swift toolchain's usr folder> <Swift's official SDK for WebAssembly: the folder with WASI.sdk in it> <output.zip>
# Both have to be the same version as PocketBuild's compiler, because compiled modules only work with the version that made them.
set -euo pipefail
swift=$(realpath "$1") theirs=$(realpath "$2") output=$(realpath -m "$3") here=$(cd "$(dirname "$0")" && pwd)
version=604.0.0
tool() { command -v "$1-18" || command -v "$1"; }
work=${WORK:-$(mktemp -d)} && [ -n "${WORK:-}" ] || trap 'rm -rf "$work"' EXIT
library=$theirs/swift.xctoolchain/usr/lib/swift_static target=wasm32-unknown-wasip1 kit=$work/kit
rm -rf "$kit" && mkdir -p "$kit"/{resources/wasi/wasm32,resources/clang,sdk/lib/wasm32-wasip1,sdk/include,modules}

# Swift's own library, Foundation, and C's.
for module in Swift SwiftOnoneSupport _Concurrency _StringProcessing _RegexParser RegexBuilder Synchronization Observation _Builtin_float \
    WASILibc Foundation FoundationEssentials FoundationInternationalization _FoundationCollections _Volatile; do
    mkdir "$kit/resources/wasi/$module.swiftmodule"
    cp "$library/wasi/$module.swiftmodule/$target.swiftmodule" "$kit/resources/wasi/$module.swiftmodule/"
done
cp -r "$library"/{shims,apinotes,CoreFoundation,_FoundationCShims,_foundation_unicode} "$kit/resources/"
cp "$library"/wasi/wasm32/* "$kit/resources/wasi/wasm32/"
mkdir -p "$kit/resources/clang/include" "$kit/resources/clang/lib/wasip1"
cp "$library"/clang/include/{__std,std,__float,float,limits,inttypes,iso646,tgmath,varargs,module}* "$kit/resources/clang/include/"
cp "$library/clang/lib/wasip1/libclang_rt.builtins-wasm32.a" "$kit/resources/clang/lib/wasip1/"
for name in swiftCore swift_Concurrency swift_StringProcessing swift_RegexParser swiftRegexBuilder swiftSynchronization swiftObservation \
    swift_Builtin_float swiftWASILibc swiftSwiftOnoneSupport Foundation FoundationEssentials FoundationInternationalization \
    _FoundationICU _FoundationCShims _FoundationCollections CoreFoundation; do
    cp "$library/wasi/lib$name.a" "$kit/resources/wasi/"
done
cp -rL "$theirs/WASI.sdk/include/wasm32-wasip1" "$kit/sdk/include/"
cp "$theirs"/WASI.sdk/lib/wasm32-wasip1/{crt1-command.o,lib{c,m,dl,c++,c++abi,wasi-emulated-mman,wasi-emulated-signal,wasi-emulated-process-clocks,wasi-emulated-getpid}.a} "$kit/sdk/lib/wasm32-wasip1/"

# Most of Foundation is a table about the world's languages, which macros don't need.
(
    mkdir -p "$work/icu" && cd "$work/icu"
    "$(tool llvm-ar)" x "$kit/resources/wasi/lib_FoundationICU.a" icu_packaged_data.cpp.obj
    python3 -I "$here/icudata.py" icu_packaged_data.cpp.obj small.dat
    printf '%s\n' '.section .rodata.icudt76_dat,"",@' '.globl icudt76_dat' '.p2align 4' '.type icudt76_dat,@object' 'icudt76_dat:' \
        '.incbin "small.dat"' ".size icudt76_dat, $(stat -c %s small.dat)" > data.S
    "$(tool clang)" -target $target -c data.S -o data.o
    "$(tool llvm-ar)" d "$kit/resources/wasi/lib_FoundationICU.a" icu_packaged_data.cpp.obj
    "$(tool llvm-ar)" q "$kit/resources/wasi/lib_FoundationICU.a" data.o
)

syntax=$work/swift-syntax
[ -d "$syntax" ] || git clone -q --depth 1 --branch $version https://github.com/swiftlang/swift-syntax "$syntax"
cp -r "$syntax/Sources/_SwiftSyntaxCShims" "$kit/modules/"
mkdir -p "$work/objects" "$work/modules"
compile() { # <module> <files...>
    local module=$1 objects=() file number=0; shift
    # With a folder of its own, this can go on where it stopped before.
    [ -f "$work/modules/$module.swiftmodule" ] && return
    for file in "$@"; do objects+=(-o "$work/objects/$module-$((number++)).o"); done
    "$swift/bin/swift-frontend" -frontend -c -Osize -wmo -num-threads 4 -target $target -sdk "$kit/sdk" -resource-dir "$kit/resources" -use-static-resource-dir \
        -Xcc --sysroot="$kit/sdk" -Xcc -fmodule-map-file="$kit/modules/_SwiftSyntaxCShims/include/module.modulemap" -I "$work/modules" -module-cache-path "$work/cache" \
        -module-name "$module" -package-name swift-syntax -swift-version 6 -parse-as-library -function-sections -suppress-warnings \
        -emit-module-path "$work/modules/$module.swiftmodule" "$@" "${objects[@]}"
}
# In the order that they need each other. The empty ones tell packages which version they get.
for number in 509 510 600 601 602 603 604; do compile SwiftSyntax$number "$syntax/Sources/VersionMarkerModules/SwiftSyntax$number"/*.swift; done
for module in SwiftSyntax SwiftBasicFormat SwiftDiagnostics SwiftParser SwiftParserDiagnostics SwiftOperators SwiftSyntaxBuilder SwiftIfConfig SwiftLexicalLookup \
    SwiftSyntaxMacros SwiftSyntaxMacroExpansion SwiftRefactor SwiftIDEUtils SwiftCompilerPluginMessageHandling SwiftCompilerPlugin; do
    mapfile -t files < <(find "$syntax/Sources/$module" -name '*.swift' -not -path '*.docc/*' | LC_ALL=C sort)
    compile $module "${files[@]}"
    echo "Made $module"
done
for file in "$syntax"/Sources/_SwiftSyntaxCShims/*.c; do
    "$(tool clang)" -target $target --sysroot="$kit/sdk" -resource-dir "$kit/resources/clang" -Os -ffunction-sections -I "$syntax/Sources/_SwiftSyntaxCShims/include" \
        -c "$file" -o "$work/objects/$(basename "$file" .c).o"
done
cp "$work"/modules/*.swiftmodule "$kit/modules/"
rm -f "$kit/modules/libSwiftSyntax.a" && find "$work/objects" -name '*.o' -print0 | LC_ALL=C sort -z | xargs -0 "$(tool llvm-ar)" qcs "$kit/modules/libSwiftSyntax.a"
cp "$syntax/LICENSE.txt" "$kit/LICENSE.txt"
echo "$version" > "$kit/version.txt"
rm -f "$output" && (cd "$kit" && find . -exec touch -h -d 2026-01-01T00:00Z {} + && find . -type f | LC_ALL=C sort | zip -q -9 -X "$output" -@)
ls -la "$output" && sha256sum "$output"
