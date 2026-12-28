#include "Engine.h"

#include "clang/Basic/DiagnosticOptions.h"
#include "clang/CodeGen/CodeGenAction.h"
#include "clang/Frontend/CompilerInstance.h"
#include "clang/Frontend/CompilerInvocation.h"
#include "clang/Frontend/TextDiagnosticPrinter.h"
#include "lld/Common/Driver.h"
#include "llvm/Support/CrashRecoveryContext.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/raw_ostream.h"
#if LLVM_VERSION_MAJOR >= 21
#include "llvm/Support/VirtualFileSystem.h"
#endif
#ifdef WITH_SWIFT
#include "swift/Basic/InitializeSwiftModules.h"
#include "swift/FrontendTool/FrontendTool.h"
#include <cstdio>
#include <unistd.h>
#endif

#include <mutex>
#include <string>
#include <vector>

LLD_HAS_DRIVER(macho)

#define EXPORT extern "C" __attribute__((visibility("default")))

#ifdef __APPLE__
// LLVM refers to this variable, which iPhones may not provide to libraries.
extern "C" char ***_NSGetEnviron(void);
extern "C" { __attribute__((visibility("hidden"))) char **environ; }
#endif

static void prepare() {
    static std::once_flag once;
    std::call_once(once, [] {
#ifdef __APPLE__
        environ = *_NSGetEnviron();
#endif
        llvm::CrashRecoveryContext::Enable();
        LLVMInitializeAArch64TargetInfo();
        LLVMInitializeAArch64Target();
        LLVMInitializeAArch64TargetMC();
        LLVMInitializeAArch64AsmPrinter();
        LLVMInitializeAArch64AsmParser();
    });
}

EXPORT int pb_clang(const char *const *arguments, int count, pb_log log, void *context) {
    prepare();
    std::string messages;
    bool worked = false;
    {
        llvm::raw_string_ostream stream(messages);
#if LLVM_VERSION_MAJOR >= 21
        clang::DiagnosticOptions options;
        clang::CompilerInstance compiler;
        compiler.createVirtualFileSystem();
        compiler.createDiagnostics(new clang::TextDiagnosticPrinter(stream, options));
#else
        auto options = llvm::makeIntrusiveRefCnt<clang::DiagnosticOptions>();
        clang::CompilerInstance compiler;
        compiler.createDiagnostics(new clang::TextDiagnosticPrinter(stream, options.get()));
#endif
        if (clang::CompilerInvocation::CreateFromArgs(compiler.getInvocation(), llvm::ArrayRef(arguments, count), compiler.getDiagnostics())) {
            clang::EmitObjAction action;
            llvm::CrashRecoveryContext recovery;
            if (!recovery.RunSafely([&] { worked = compiler.ExecuteAction(action); })) {
                worked = false;
                stream << "The compiler crashed.\n";
            }
        }
    }
    if (!messages.empty()) log(context, messages.c_str());
    return worked;
}

EXPORT int pb_link(const char *const *arguments, int count, pb_log log, void *context) {
    prepare();
    std::vector<const char *> all = {"ld64.lld"};
    all.insert(all.end(), arguments, arguments + count);
    std::string messages;
    lld::Result result;
    {
        llvm::raw_string_ostream stream(messages);
        result = lld::lldMain(all, stream, stream, {{lld::Darwin, &lld::macho::link}});
        if (!result.canRunAgain) stream << "The linker crashed. Close and reopen PocketBuild before trying again.\n";
    }
    if (!messages.empty()) log(context, messages.c_str());
    return result.retCode == 0;
}

#ifdef WITH_SWIFT
/// Collects everything written to standard error, which is where the Swift compiler sends its messages.
class ErrorCapture {
    FILE *file = tmpfile();
    int original = -1;

public:
    ErrorCapture() {
        if (!file) return;
        fflush(stderr);
        original = dup(STDERR_FILENO);
        dup2(fileno(file), STDERR_FILENO);
    }
    std::string finish() {
        std::string text;
        if (!file) return text;
        llvm::errs().flush();
        fflush(stderr);
        if (original >= 0) {
            dup2(original, STDERR_FILENO);
            close(original);
        }
        rewind(file);
        char buffer[4096];
        while (size_t count = fread(buffer, 1, sizeof buffer, file)) text.append(buffer, count);
        fclose(file);
        file = nullptr;
        return text;
    }
};

EXPORT int pb_swift(const char *const *arguments, int count, pb_log log, void *context) {
    prepare();
    static std::once_flag once;
    std::call_once(once, [] { initializeSwiftModules(); });
    int code = 1;
    ErrorCapture capture;
    llvm::CrashRecoveryContext recovery;
    bool finished = recovery.RunSafely([&] {
        code = swift::performFrontend(llvm::ArrayRef(arguments, count), "swift-frontend", (void *)&pb_swift);
    });
    std::string messages = capture.finish();
    if (!finished) messages += "The Swift compiler crashed. Close and reopen PocketBuild before trying again.\n";
    if (!messages.empty()) log(context, messages.c_str());
    return finished && code == 0;
}
#endif
