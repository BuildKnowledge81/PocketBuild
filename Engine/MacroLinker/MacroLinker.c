// The linker for downloaded packages' macros, which PocketBuild makes as WebAssembly. LLD can do that, but the part for it was left
// out of the compiler library. build.sh takes it from the compiler's unlinked parts. There are no C++ headers here, so it can be
// built on Linux: this calls the C++ functions by their full names.
#include <stdbool.h>
#include <stddef.h>

typedef bool (*link_function)(const char *const *, size_t, void *, void *, bool, bool);
typedef struct { int kind; link_function run; } driver;         // lld::DriverDef
typedef struct { int code; bool can_run_again; } result;        // lld::Result
enum { WebAssembly = 5 };                                       // lld::Flavor

bool wasm_link(const char *const *, size_t, void *, void *, bool, bool)
    __asm__("__ZN3lld4wasm4linkEN4llvm8ArrayRefIPKcEERNS1_11raw_ostreamES7_bb");
result lld_main(const char *const *, size_t, void *, void *, const driver *, size_t)
    __asm__("__ZN3lld7lldMainEN4llvm8ArrayRefIPKcEERNS0_11raw_ostreamES6_NS1_INS_9DriverDefEEE");
void *open_stream(void *, int, bool, bool, int) __asm__("__ZN4llvm14raw_fd_ostreamC1EibbNS_11raw_ostream11OStreamKindE");
void *close_stream(void *) __asm__("__ZN4llvm14raw_fd_ostreamD1Ev");
_Noreturn void abort(void);

/// The first argument has to be "wasm-ld". What it says goes to an open file. Returns 0 if it worked, and -1 if it crashed.
__attribute__((visibility("default"))) int pb_wasm_link(const char *const *arguments, int count, int file) {
    static const driver drivers[] = {{WebAssembly, wasm_link}};
    _Alignas(16) char stream[1024];
    open_stream(stream, file, false, true, 0);
    result r = lld_main(arguments, (size_t)count, stream, stream, drivers, 1);
    close_stream(stream);
    return r.can_run_again ? r.code : -1;
}

// These are only for files that need optimizing while linking, which PocketBuild doesn't make. They'd bring in most of the compiler.
#define HIDDEN __attribute__((visibility("hidden")))
#define UNUSED(number, name) HIDDEN void unused##number(void) __asm__(name); void unused##number(void) { abort(); }
// The linker also makes this object, asks it for its files and removes it when there's nothing to optimize. So these have to work:
// it's an empty object that has no files. On Apple's systems, constructors and destructors return the object.
#define EMPTY(number, name) HIDDEN void *empty##number(void *) __asm__(name); void *empty##number(void *object) { return object; }
EMPTY(1, "__ZN3lld4wasm15BitcodeCompilerC1Ev")
EMPTY(2, "__ZN3lld4wasm15BitcodeCompilerC2Ev")
EMPTY(3, "__ZN3lld4wasm15BitcodeCompilerD1Ev")
EMPTY(4, "__ZN3lld4wasm15BitcodeCompilerD2Ev")
// The list is an llvm::SmallVector<InputFile *, 0>: a pointer and two 32-bit numbers. C++ wants it written to where x8 points.
HIDDEN __attribute__((naked)) void no_files(void) __asm__("__ZN3lld4wasm15BitcodeCompiler7compileEv");
void no_files(void) { __asm__("stp xzr, xzr, [x8]\n ret"); }
UNUSED(5, "__ZN3lld4wasm15BitcodeCompiler3addERNS0_11BitcodeFileE")
UNUSED(7, "__ZN4llvm3lto9InputFile6createENS_15MemoryBufferRefE")
UNUSED(8, "__ZN4llvm3lto9InputFileD1Ev")
UNUSED(9, "__ZN4llvm3lto3LTO24getRuntimeLibcallSymbolsERKNS_6TripleE")

// The linker gets every kind of chip ready, for the same purpose.
#define PART(chip, part) __attribute__((visibility("hidden"))) void LLVMInitialize##chip##part(void) {}
#define CHIP(chip) PART(chip, Target) PART(chip, TargetMC) PART(chip, TargetInfo) PART(chip, AsmPrinter) PART(chip, AsmParser) PART(chip, Disassembler)
CHIP(AArch64) CHIP(ARM) CHIP(AVR) CHIP(BPF) CHIP(Mips) CHIP(PowerPC) CHIP(RISCV) CHIP(SystemZ) CHIP(WebAssembly) CHIP(X86)
