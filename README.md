# Tools for macros

PocketBuild downloads this file once, when a project has a package with its own macro. It's on a separate branch so that updating PocketBuild stays quick.

It has Swift 6.4's standard library, Foundation and C library for WebAssembly from the official Swift SDK, and swift-syntax 604.0.0. The table with languages in ICU is made smaller. Nothing in it is from Xcode or Apple's SDKs. `Engine/MacroKit/build.sh` on the main branches makes it.

The licenses are next to it: Swift, Foundation and swift-syntax (Apache 2.0 with an exception), LLVM's C++ library and compiler-rt, wasi-libc, and ICU.
