#!/bin/bash
# Builds the engine for this Linux computer, so tests can use it. It still makes iPhone programs.
# Needs: apt install clang-18 lld-18 llvm-18-dev libclang-18-dev liblld-18-dev
set -euo pipefail
output=$(realpath -m "${1:?Usage: build-local.sh <output.so>}")
cd "$(dirname "$0")"
llvm=/usr/lib/llvm-18
clang++-18 -std=c++17 -fno-rtti -O1 -fPIC -shared -I$llvm/include Engine.cpp LocalSwift.cpp -o "$output" -L$llvm/lib -fuse-ld=lld \
    -Wl,--start-group $llvm/lib/libclang{Frontend,CodeGen,Driver,Parse,Sema,Serialization,Analysis,Edit,AST,ASTMatchers,Lex,Basic,Support,APINotes}.a \
    $llvm/lib/liblld{MachO,Common}.a -Wl,--end-group -lLLVM-18
