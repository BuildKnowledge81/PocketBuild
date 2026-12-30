#!/bin/bash
# Builds the library that runs downloaded macros on the iPhone. Works on Linux: apt install clang lld llvm
#
# Usage: build.sh <PocketBuild's Frameworks folder, for Swift's own macro server> <output folder>
set -euo pipefail
frameworks=$(realpath "$1") output=$(realpath -m "$2") here=$(cd "$(dirname "$0")" && pwd)
tool() { command -v "$1-18" || command -v "$1"; }
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
wasm3=${WASM3:-$work/wasm3} version=28ecb9af6d2040e474a70f7cb7f43666740141fb
if [ ! -d "$wasm3" ]; then
    git init -q "$wasm3" && git -C "$wasm3" fetch -q --depth 1 https://github.com/wasm3/wasm3 "$version" && git -C "$wasm3" checkout -q FETCH_HEAD
fi
mkdir -p "$work/include" "$output"
for name in assert ctype dlfcn errno inttypes math signal stdio stdlib string time unistd; do
    echo "#include \"$here/System.h\"" > "$work/include/$name.h"
done
objects=()
for file in "$wasm3"/source/m3_{bind,code,compile,core,env,exec,function,info,module,parse,validate,xxh64}.c "$here/MacroServer.c"; do
    object="$work/$(basename "$file" .c).o" && objects+=("$object")
    "$(tool clang)" -target arm64-apple-ios16.0 -ffreestanding -nostdlibinc -O3 -DNDEBUG -DTARGET_OS_IPHONE=1 -Dd_m3HasPosixHost=0 -fvisibility=hidden \
        -Werror=implicit-function-declaration -I "$work/include" -I "$wasm3/source" -c "$file" -o "$object"
done
# The original takes a new name, and this library takes its place.
"$(tool ld64.lld)" -dylib -arch arm64 -platform_version ios 16.0 17.0 -headerpad 0x4000 -dead_strip \
    -install_name @rpath/libSwiftInProcPluginServer.dylib -o "$output/libSwiftInProcPluginServer.dylib" "${objects[@]}" "$here/../MiniSDK/usr/lib/libSystem.tbd"
original="$frameworks/libSwiftPluginServer.dylib"
[ -f "$original" ] || original="$frameworks/libSwiftInProcPluginServer.dylib"
cp "$original" "$output/libSwiftPluginServer.dylib"
"$(tool llvm-install-name-tool)" -id @rpath/libSwiftPluginServer.dylib "$output/libSwiftPluginServer.dylib"
"$(tool llvm-strip)" -x "$output"/libSwift{InProc,}PluginServer.dylib
ls -la "$output"
