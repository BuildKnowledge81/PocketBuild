#!/bin/bash
# Builds the linker for macros. Works on Linux: apt install clang lld llvm
#
# Usage: build.sh <compiler folder that SwiftCompiler/build.sh makes> <libPocketCompiler.dylib> <output folder>
set -euo pipefail
library=$(realpath "$1")/LLVM.xcframework/ios-arm64/llvm.a compiler=$(realpath "$2") output=$(realpath -m "$3") here=$(cd "$(dirname "$0")" && pwd)
tool() { command -v "$1-18" || command -v "$1"; }
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
mkdir -p "$output" "$work/x"
cp "$library" "$work/llvm.a"
# Files in the library can have the same name, so this looks for the right one.
for number in 1 2 3 4 5 6 7 8; do
    (cd "$work/x" && "$(tool llvm-ar)" xN $number "$work/llvm.a" LTO.cpp.o 2>/dev/null) || break
    "$(tool llvm-nm)" --defined-only "$work/x/LTO.cpp.o" | grep 3lto9InputFile6create > /dev/null || continue
    "$(tool llvm-ar)" dN $number "$work/llvm.a" LTO.cpp.o && break
done
# The compiler uses the same system libraries, so what it finds in them is there on every iPhone that it works on.
for name in System.B:libSystem c++.1:libc++ z.1:libz; do
    symbols=$("$(tool llvm-nm)" -m -u "$compiler" | grep -F "(from ${name#*:})" | sed -E 's/.*external ([^ ]+) .*/"\1"/' | sort -u | paste -sd,)
    printf '%s\n' "--- !tapi-tbd" "tbd-version: 4" "targets: [ arm64-ios ]" "install-name: '/usr/lib/lib${name%:*}.dylib'" "exports:" \
        "  - targets: [ arm64-ios ]" "    symbols: [ $symbols, \"${name%%.*}_unused\" ]" "..." > "$work/${name#*:}.tbd"
done
sed -i 's/symbols: \[/symbols: [ dyld_stub_binder, _environ,/' "$work/libSystem.tbd"
"$(tool clang)" -target arm64-apple-ios16.0 -ffreestanding -Os -Wall -Werror -fvisibility=hidden -c "$here/MacroLinker.c" -o "$work/MacroLinker.o"
"$(tool ld64.lld)" -dylib -arch arm64 -platform_version ios 16.0 17.0 -headerpad 0x4000 -dead_strip -install_name @rpath/libSwiftMacroLinker.dylib \
    -exported_symbol _pb_wasm_link -o "$output/libSwiftMacroLinker.dylib" "$work/MacroLinker.o" "$work/llvm.a" "$work"/lib{System,c++,z}.tbd
"$(tool llvm-strip)" -x "$output/libSwiftMacroLinker.dylib"
ls -la "$output/libSwiftMacroLinker.dylib"
