#!/bin/bash
# Compiles and packages HelloPhone on Linux or macOS. Needs clang, swift and LLVM's own ld64.lld
# (apt install lld-18), but no Xcode or Apple SDK. The ld64.lld that comes with Swift refuses to link iPhone programs.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
linker=${LD64_LLD:-$(command -v ld64.lld-18 || command -v ld64.lld)}
clang -target arm64-apple-ios15.0 -ffreestanding -Os -Wall -Wno-unused-parameter -c HelloPhone/main.c -o "$work/main.o"
# The header space leaves room for the signing tool to add its signature.
"$linker" -arch arm64 -platform_version ios 15.0 17.0 -headerpad 0x1000 -dead_strip -o "$work/HelloPhone" \
    "$work/main.o" stubs/libSystem.tbd stubs/libobjc.tbd -needed_library stubs/UIKit.tbd -needed_library stubs/Foundation.tbd
swift run --package-path ../.. pocketbuild package . "$work/HelloPhone" "${1:-HelloPhone.ipa}"
