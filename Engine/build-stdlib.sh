#!/bin/bash
# Builds what the compiler needs to know about Swift's standard library on an iPhone, from Swift's public source code.
# iPhones already have the library itself. Needs the Swift toolchain with the same version as the engine's compiler.
#
# Usage: build-stdlib.sh <output folder>. It makes:
#   lib/        goes in the SDK as usr/lib/swift
#   resources/  the compiler's -resource-dir
set -euo pipefail
output=$(realpath -m "${1:?Usage: build-stdlib.sh <output folder>}")
here=$(cd "$(dirname "$0")" && pwd)
work=${WORK:-$here/.work}
swift=${SWIFT:-/usr}
version=swift-6.4.0-RELEASE
minimum=17.0
mkdir -p "$work" && cd "$work"

if [ ! -d swiftsrc ]; then
    git -c advice.detachedHead=false clone -q --depth 1 --filter=blob:none --sparse --branch $version https://github.com/swiftlang/swift.git swiftsrc
    git -C swiftsrc sparse-checkout set stdlib utils include/swift/Runtime
fi
rm -rf "$output" std && mkdir -p "$output/lib/Swift.swiftmodule" "$output/resources/clang" std
cp -r swiftsrc/stdlib/public/SwiftShims/swift/shims "$output/resources/shims"
# With an SDK that says its version, the compiler doesn't look for these in subfolders by itself.
grep -oE '^module \w+' "$output/resources/shims/module.modulemap" | while read -r _ name; do
    echo "extern module $name \"shims/module.modulemap\""
done > "$output/resources/module.modulemap"
cp -r "$swift"/lib/clang/*/include "$output/resources/clang/include"

python3 "$here/stdlib.py" arguments swiftsrc std $minimum
core=swiftsrc/stdlib/public/core
module="$output/lib/Swift.swiftmodule/arm64-apple-ios"
"$swift/bin/swift-frontend" -emit-module -target arm64-apple-ios$minimum -resource-dir "$output/resources" -module-name Swift \
    -parse-stdlib -nostdimport -O -enable-library-evolution -module-link-name swiftCore -swift-version 5 -library-level api \
    -enable-objc-interop -disable-objc-attr-requires-foundation-module -strict-memory-safety -suppress-warnings \
    -disable-implicit-concurrency-module-import -disable-implicit-string-processing-module-import \
    -enable-experimental-concise-pound-file -target-min-inlining-version min -experimental-skip-non-inlinable-function-bodies \
    -group-info-path $core/GroupInfo.json -previous-module-installname-map-file $core/PreviousModuleInstallName.json \
    -plugin-path "$swift/lib/swift/host/plugins" -Xcc -DswiftCore_EXPORTS -DSWIFT_ENABLE_REFLECTION -DSWIFT_RUNTIME_OS_VERSIONING @std/flags.rsp @std/files.rsp \
    -module-cache-path std/cache -tbd-install_name /usr/lib/swift/libswiftCore.dylib -emit-tbd-path std/libswiftCore.tbd \
    -emit-module-interface-path "$module.swiftinterface" -o "$module.swiftmodule"
python3 "$here/stdlib.py" stub swiftsrc std/libswiftCore.tbd "$output/lib/libswiftCore.tbd"
echo "Made $output"
