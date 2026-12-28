#!/bin/bash
# Builds the Swift compiler so that it runs on an iPhone. Needs a Mac with Xcode, cmake, ninja and ccache.
# Uses the recipe from https://github.com/emexlab/LLVM-On-iOS (MIT license).
#
# This takes many hours. It stops after LIMIT minutes with exit code 75, and running it again continues,
# because ccache remembers every C++ file that was already compiled.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=${WORK:-$here/.work}
version=swift-6.4.0-RELEASE
recipe=5c2e215abf1f82fd3cfabba89d45b72e0b6bd8b9
mkdir -p "$work" && cd "$work"

if [ ! -d recipe/.git ]; then
    git clone -q https://github.com/emexlab/LLVM-On-iOS recipe
    git -C recipe checkout -q $recipe
fi
cd recipe

fetch() { [ -d "$1/.git" ] || git -c advice.detachedHead=false clone -q --depth 1 --branch $version "$2" "$1"; }
fetch swift https://github.com/swiftlang/swift.git
python3 - > repos.txt <<'P'
import json
config = json.load(open("swift/utils/update_checkout/update-checkout-config.json"))
names = config["branch-schemes"]["release/6.4.0"]["repos"]
for name in ("llvm-project cmark swift-syntax swift-experimental-string-processing swift-driver llbuild "
             "swift-argument-parser swift-tools-support-core swift-collections swift-testing yams").split():
    if name in names:
        print(name, config["https-clone-pattern"] % config["repos"][name]["remote"]["id"])
P
while read -r name url; do
    # Some projects keep their own version numbers, so fall back to the matching release branch.
    fetch "$name" "$url" 2>/dev/null || {
        branch=$(python3 -c "import json,sys; print(json.load(open('swift/utils/update_checkout/update-checkout-config.json'))['branch-schemes']['release/6.4.0']['repos'][sys.argv[1]])" "$name")
        git -c advice.detachedHead=false clone -q --depth 1 --branch "$branch" "$url" "$name"
    }
    echo "have $name $(git -C "$name" rev-parse --short HEAD)"
done < repos.txt

# From the recipe's Makefile: Swift's copy of LLD refuses iPhone programs, though it can make them.
perl -i -0pe 's|(// Swift LLVM fork downstream change start\n)(.*?)(// Swift LLVM fork downstream change end\n)|$1/* disabled\n$2*/\n$3|s' \
    llvm-project/lld/MachO/InputFiles.cpp

if ! grep -q cmake-c-launcher Scripts/swift-ios-toolchain-presets.ini; then
    printf '\ncmake-c-launcher=%s\ncmake-cxx-launcher=%s\n' "$(command -v ccache)" "$(command -v ccache)" >> Scripts/swift-ios-toolchain-presets.ini
fi

# Runs a command, stopping it and everything it started after LIMIT minutes.
python3 - "${LIMIT:-100000}" make LLVM.xcframework SWIFT_BRANCH=$version <<'P'
import os, signal, subprocess, sys
process = subprocess.Popen(sys.argv[2:], start_new_session=True, stdin=subprocess.DEVNULL)
try:
    sys.exit(process.wait(timeout=float(sys.argv[1]) * 60))
except subprocess.TimeoutExpired:
    print("Out of time. Run again to continue.", flush=True)
    os.killpg(process.pid, signal.SIGTERM)
    try:
        process.wait(timeout=60)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
    sys.exit(75)
P
