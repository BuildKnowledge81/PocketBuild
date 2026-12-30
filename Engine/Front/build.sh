#!/bin/bash
# Puts Front.c in front of the compiler inside an unpacked app, and adds Runtime.c for the apps it makes.
# Works on Linux: apt install clang lld llvm
#
# Usage: build.sh <PocketBuild.app>
set -euo pipefail
app=$(realpath "${1:?Usage: build.sh <PocketBuild.app>}")
here=$(cd "$(dirname "$0")" && pwd)
tool() { command -v "$1-18" || command -v "$1"; }
work=$(mktemp -d) && trap 'rm -rf "$work"' EXIT
flags=(-ffreestanding -fno-builtin -Os -Wall -Werror -fvisibility=hidden)

compiler="$app/Frameworks/libPocketCompiler.dylib"
[ -f "$compiler" ] && { echo "This app already has it"; exit 1; }
mv "$app/Frameworks/BuildEngine.framework/BuildEngine" "$compiler"
"$(tool llvm-install-name-tool)" -id @rpath/libPocketCompiler.dylib "$compiler"
cat > "$work/compiler.tbd" <<'T'
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios ]
install-name: '@rpath/libPocketCompiler.dylib'
...
T
"$(tool clang)" -target arm64-apple-ios16.0 "${flags[@]}" -DCOMPILER='"@rpath/libPocketCompiler.dylib"' -c "$here/Front.c" -o "$work/front.o"
"$(tool ld64.lld)" -dylib -arch arm64 -platform_version ios 16.0 17.0 -headerpad 0x1000 \
    -install_name @rpath/BuildEngine.framework/BuildEngine -rpath @executable_path/Frameworks \
    -o "$app/Frameworks/BuildEngine.framework/BuildEngine" "$work/front.o" "$here/../MiniSDK/usr/lib/libSystem.tbd" -needed_library "$work/compiler.tbd"
for system in ios: tvos:TV; do
    "$(tool clang)" -target arm64-apple-${system%:*}12.0 -ffreestanding -fno-builtin -Os -Wall -Werror -c "$here/Runtime.c" -o "$work/runtime.o"
    rm -f "$app/SwiftResources/libPocketRuntime${system#*:}.a"
    "$(tool llvm-ar)" --format=darwin rcs "$app/SwiftResources/libPocketRuntime${system#*:}.a" "$work/runtime.o"
done
cp "$here/PocketBuildImages.swift" "$app/SwiftResources/"
echo "Added to $app"
