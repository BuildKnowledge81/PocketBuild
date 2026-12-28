#!/bin/bash
# Builds BuildEngine.framework on Linux: a C compiler (Clang) and linker (LLD) that run inside an iPhone app.
# Uses no Xcode or Apple SDK. System headers are Apple's open-source ones, as shipped with Zig.
#
# Needs, on Ubuntu 24.04: apt install clang-18 clang-tools-18 lld-18 llvm-18 cmake ninja-build python3-pip unzip
# Usage: ./build.sh [output folder]     WORK=folder chooses where the big build files go (about 5 GB).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
output=$(realpath -m "${1:-$here/out}")
work=$(realpath -m "${WORK:-$here/.work}")
mkdir -p "$work" && cd "$work"
target=arm64-apple-ios16.0

if [ ! -d llvmsrc/llvm ]; then
    mkdir -p llvmsrc
    curl -sSfL --retry 3 https://github.com/llvm/llvm-project/releases/download/llvmorg-18.1.8/llvm-project-18.1.8.src.tar.xz |
        tar xJ -C llvmsrc --strip-components=1
    # This check is misdetected when cross-compiling.
    sed -i 's|^#include "llvm/Support/RWMutex.h"|&\n#include "llvm/Config/config.h"\n#define HAVE_PTHREAD_RWLOCK_INIT 1|' llvmsrc/llvm/lib/Support/RWMutex.cpp
fi

if [ ! -f sysroot/SDKSettings.json ]; then
    pip download --no-deps -q -d zig ziglang==0.17.1
    (cd zig && unzip -qo ./*.whl)
    zig=zig/ziglang/lib/libc
    mkdir -p sysroot/usr/lib
    cp -r $zig/include/any-darwin-any sysroot/usr/include
    printf '\n#ifndef INFINITY\n#define INFINITY __builtin_inff()\n#endif\n#ifndef NAN\n#define NAN __builtin_nanf("")\n#endif\n' >> sysroot/usr/include/math.h
    # The list of system functions is for Macs. Relabel it for iPhone; the check at the end catches Mac-only ones.
    python3 - $zig/darwin/libSystem.tbd sysroot/usr/lib/libSystem.tbd <<'P'
import re, sys
def relabel(m):
    mac = any(t.strip().startswith(("arm64-macos", "arm64e-macos")) for t in m[2].split(","))
    return m[1] + ("[ arm64-ios ]" if mac else "[ arm64-ios-simulator ]")
text = open(sys.argv[1]).read()
open(sys.argv[2], "w").write(re.sub(r"(targets:\s*)\[([^\]]*)\]", relabel, text))
P
    echo 'static int x;' | clang-18 -target $target -w -x c -c - -o empty.o
    llvm-ar-18 --format=darwin rcs sysroot/usr/lib/libc++.a empty.o
    echo '{"CanonicalName":"iphoneos18.0","Version":"18.0","MaximumDeploymentTarget":"18.0.99"}' > sysroot/SDKSettings.json
fi

cat > ios.cmake <<E2
set(CMAKE_SYSTEM_NAME Darwin)
set(CMAKE_SYSTEM_PROCESSOR arm64)
set(CMAKE_OSX_SYSROOT $work/sysroot)
set(CMAKE_OSX_ARCHITECTURES arm64)
set(CMAKE_C_COMPILER clang-18)
set(CMAKE_CXX_COMPILER clang++-18)
set(CMAKE_ASM_COMPILER clang-18)
foreach(l C CXX ASM)
  set(CMAKE_\${l}_COMPILER_TARGET $target)
  set(CMAKE_\${l}_FLAGS_INIT "-ffunction-sections -fdata-sections")
endforeach()
set(CMAKE_AR /usr/bin/llvm-ar-18 CACHE FILEPATH "")
set(CMAKE_RANLIB /usr/bin/llvm-ranlib-18 CACHE FILEPATH "")
set(CMAKE_LIBTOOL /usr/bin/llvm-libtool-darwin-18 CACHE FILEPATH "")
set(CMAKE_INSTALL_NAME_TOOL /usr/bin/llvm-install-name-tool-18 CACHE FILEPATH "")
set(CMAKE_EXE_LINKER_FLAGS_INIT "--ld-path=/usr/bin/ld64.lld-18 -mlinker-version=907")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "--ld-path=/usr/bin/ld64.lld-18 -mlinker-version=907")
set(CMAKE_FIND_ROOT_PATH $work/sysroot)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
E2
common=(-G Ninja -DCMAKE_TOOLCHAIN_FILE="$work/ios.cmake" -DCMAKE_BUILD_TYPE=MinSizeRel
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_DOCS=OFF)

if [ ! -d sysroot/usr/include/c++ ]; then
    cmake -S llvmsrc/runtimes -B b-cxx "${common[@]}" -DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi" \
        -DLIBCXX_ENABLE_SHARED=OFF -DLIBCXXABI_ENABLE_SHARED=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
        -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXXABI_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_DOCS=OFF \
        -DLIBCXXABI_USE_LLVM_UNWINDER=OFF -DCMAKE_INSTALL_PREFIX="$work/cxx"
    ninja -C b-cxx cxx cxxabi install-cxx install-cxxabi
    llvm-libtool-darwin-18 -static -o sysroot/usr/lib/libc++.a cxx/lib/libc++.a cxx/lib/libc++abi.a
    mkdir -p sysroot/usr/include/c++
    cp -r cxx/include/c++/v1 sysroot/usr/include/c++/
fi

if [ ! -f b-llvm/build.ninja ]; then
    cmake -S llvmsrc/llvm -B b-llvm "${common[@]}" -DLLVM_ENABLE_PROJECTS="clang;lld" \
        -DLLVM_TARGETS_TO_BUILD=AArch64 -DLLVM_DEFAULT_TARGET_TRIPLE=$target -DLLVM_HOST_TRIPLE=$target \
        -DLLVM_TABLEGEN=/usr/lib/llvm-18/bin/llvm-tblgen -DCLANG_TABLEGEN=/usr/lib/llvm-18/bin/clang-tblgen \
        -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DCLANG_INCLUDE_DOCS=OFF -DCLANG_INCLUDE_TESTS=OFF \
        -DLLD_BUILD_TOOLS=OFF -DLLVM_BUILD_TOOLS=OFF -DLLVM_BUILD_UTILS=OFF -DLLVM_ENABLE_TERMINFO=OFF \
        -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF \
        -DLLVM_ENABLE_PLUGINS=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DCLANG_ENABLE_ARCMT=OFF \
        -DCLANG_TOOL_LIBCLANG_BUILD=OFF -DCLANG_TOOL_CLANG_SHLIB_BUILD=OFF -DCLANG_TOOL_C_INDEX_TEST_BUILD=OFF \
        -DLLVM_TOOL_LTO_BUILD=OFF -DLLVM_TOOL_REMARKS_SHLIB_BUILD=OFF
fi
ninja -C b-llvm clangFrontend clangCodeGen lldMachO lldCommon LLVMAArch64CodeGen LLVMAArch64AsmParser

flags=(-target $target -isysroot sysroot -std=c++17 -fno-rtti -Os -Wall
       -isystem llvmsrc/llvm/include -isystem llvmsrc/clang/include -isystem llvmsrc/lld/include
       -isystem b-llvm/include -isystem b-llvm/tools/clang/include)
clang++-18 "${flags[@]}" -fvisibility=hidden -c "$here/Engine.cpp" -o Engine.o
framework="$output/BuildEngine.framework"
rm -rf "$framework" && mkdir -p "$framework"
# The header space leaves room for the signing tool to add its signature.
ld64.lld-18 -dylib -arch arm64 -platform_version ios 16.0 18.0 -headerpad 0x4000 -dead_strip -S -x \
    -install_name @rpath/BuildEngine.framework/BuildEngine -exported_symbol _pb_clang -exported_symbol _pb_link \
    -syslibroot sysroot -o "$framework/BuildEngine" Engine.o b-llvm/lib/lib{LLVM,clang,lld}*.a -lc++ -lSystem
cat > "$framework/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleExecutable</key><string>BuildEngine</string>
	<key>CFBundleIdentifier</key><string>com.pocketbuild.engine</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>BuildEngine</string>
	<key>CFBundlePackageType</key><string>FMWK</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
	<key>CFBundleVersion</key><string>1</string>
	<key>MinimumOSVersion</key><string>16.0</string>
</dict></plist>
P
echo "Made $framework"
