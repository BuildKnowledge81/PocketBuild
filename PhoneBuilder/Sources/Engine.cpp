#include "Engine.h"

#include "clang/Basic/DiagnosticOptions.h"
#include "clang/CodeGen/CodeGenAction.h"
#include "clang/Frontend/CompilerInstance.h"
#include "clang/Frontend/CompilerInvocation.h"
#include "clang/Frontend/TextDiagnosticPrinter.h"
#include "lld/Common/Driver.h"
#include "llvm/Support/CRC.h"
#include "llvm/Support/CrashRecoveryContext.h"
#include "llvm/Support/FileSystem.h"
#include "llvm/Support/MemoryBuffer.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/raw_ostream.h"

#include <chrono>
#include <mutex>

LLD_HAS_DRIVER(macho)

using Log = std::function<void(const std::string &)>;

static bool writeFile(const std::string &path, llvm::StringRef contents) {
    std::error_code error;
    llvm::raw_fd_ostream file(path, error);
    if (error) return false;
    file << contents;
    file.close();
    bool failed = file.has_error();
    file.clear_error();
    return !failed;
}

static bool compile(const std::string &source, const std::string &object, std::string &messages) {
    static std::once_flag once;
    std::call_once(once, [] {
        LLVMInitializeAArch64TargetInfo();
        LLVMInitializeAArch64Target();
        LLVMInitializeAArch64TargetMC();
        LLVMInitializeAArch64AsmPrinter();
        LLVMInitializeAArch64AsmParser();
    });
    // What the `clang` command passes to its compiler for a small iPhone C file.
    const char *arguments[] = {
        "-triple", "arm64-apple-ios15.0.0", "-emit-obj", "-mrelocation-model", "pic", "-pic-level", "2",
        "-mframe-pointer=non-leaf", "-ffreestanding", "-target-cpu", "apple-a7", "-target-abi", "darwinpcs",
        "-Os", "-Wall", "-Werror=implicit-function-declaration", "-ferror-limit", "10", "-fblocks",
        "-stack-protector", "1", "-fmax-type-align=16", "-main-file-name", "main.c",
        "-o", object.c_str(), "-x", "c", source.c_str(),
    };
    llvm::raw_string_ostream stream(messages);
    auto options = llvm::makeIntrusiveRefCnt<clang::DiagnosticOptions>();
    options->ShowColors = false;
    clang::CompilerInstance compiler;
    compiler.createDiagnostics(new clang::TextDiagnosticPrinter(stream, options.get()));
    if (!clang::CompilerInvocation::CreateFromArgs(compiler.getInvocation(), arguments, compiler.getDiagnostics())) return false;
    clang::EmitObjAction action;
    bool worked = false;
    llvm::CrashRecoveryContext recovery;
    bool survived = recovery.RunSafely([&] { worked = compiler.ExecuteAction(action); });
    if (!survived) stream << "The compiler crashed.\n";
    return survived && worked;
}

static bool link(const std::string &object, const std::string &stubs, const std::string &program, std::string &messages) {
    std::string system = stubs + "/libSystem.tbd", objc = stubs + "/libobjc.tbd";
    std::string uikit = stubs + "/UIKit.tbd", foundation = stubs + "/Foundation.tbd";
    const char *arguments[] = {
        "ld64.lld", "-arch", "arm64", "-platform_version", "ios", "15.0", "17.0",
        "-headerpad", "0x1000", "-dead_strip", "-o", program.c_str(), object.c_str(), system.c_str(), objc.c_str(),
        "-needed_library", uikit.c_str(), "-needed_library", foundation.c_str(),
    };
    llvm::raw_string_ostream stream(messages);
    lld::Result result = lld::lldMain(arguments, stream, stream, {{lld::Darwin, &lld::macho::link}});
    if (!result.canRunAgain) stream << "The linker crashed. Close and reopen PocketBuild before trying again.\n";
    return result.retCode == 0;
}

/// Writes an uncompressed zip, which is all an .ipa needs.
class Zip {
    std::string body, index;
    int count = 0;

    static void number(std::string &out, uint32_t value, int bytes) {
        for (int i = 0; i < bytes; i++) out += char(value >> (8 * i) & 0xFF);
    }

public:
    void add(const std::string &name, llvm::StringRef contents, bool executable = false) {
        std::string common;
        number(common, 0, 4);    // Flags and method: stored.
        number(common, 0, 2);
        number(common, 0x21, 2); // 1 January 1980.
        number(common, llvm::crc32(llvm::arrayRefFromStringRef(contents)), 4);
        number(common, contents.size(), 4);
        number(common, contents.size(), 4);
        number(common, name.size(), 2);
        number(common, 0, 2);
        number(index, 0x02014b50, 4);
        number(index, 3 << 8 | 20, 2);
        number(index, 20, 2);
        index += common;
        number(index, 0, 4);
        number(index, 0, 2);
        number(index, (executable ? 0100755u : 0100644u) << 16, 4);
        number(index, body.size(), 4);
        index += name;
        number(body, 0x04034b50, 4);
        number(body, 20, 2);
        body += common + name;
        body += contents;
        count++;
    }

    std::string finish() const {
        std::string out = body + index;
        number(out, 0x06054b50, 4);
        number(out, 0, 4);
        number(out, count, 2);
        number(out, count, 2);
        number(out, index.size(), 4);
        number(out, body.size(), 4);
        number(out, 0, 2);
        return out;
    }
};

static const char infoPlist[] = R"(<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleDisplayName</key><string>Made on iPhone</string>
	<key>CFBundleExecutable</key><string>MadeOnPhone</string>
	<key>CFBundleIdentifier</key><string>com.pocketbuild.madeonphone</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>MadeOnPhone</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
	<key>CFBundleVersion</key><string>1</string>
	<key>DTPlatformName</key><string>iphoneos</string>
	<key>LSRequiresIPhoneOS</key><true/>
	<key>MinimumOSVersion</key><string>15.0</string>
	<key>UIDeviceFamily</key><array><integer>1</integer></array>
	<key>UILaunchScreen</key><dict/>
	<key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
	<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string></array>
</dict>
</plist>
)";

/// Compiler messages include long temporary paths, which only get in the way.
static std::string tidy(std::string text, const std::string &folder) {
    for (size_t at; (at = text.find(folder + "/")) != std::string::npos;) text.erase(at, folder.size() + 1);
    return text;
}

bool buildApp(const BuildRequest &request, const Log &log) {
    llvm::CrashRecoveryContext::Enable();
    std::string source = request.workFolder + "/main.c", object = request.workFolder + "/main.o";
    std::string program = request.workFolder + "/MadeOnPhone";
    for (auto &old : {object, program, request.output}) llvm::sys::fs::remove(old);

    using Clock = std::chrono::steady_clock;
    auto step = [&](const char *name, const std::function<bool(std::string &)> &work) {
        log(std::string(name) + "...\n");
        std::string messages;
        auto start = Clock::now();
        bool worked = work(messages);
        auto time = std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - start).count();
        log(tidy(messages, request.workFolder));
        log(worked ? "  done in " + std::to_string(time) + " ms\n" : std::string(name) + " failed.\n");
        return worked;
    };
    return step("Compiling", [&](std::string &messages) {
        if (!writeFile(source, request.source)) { messages = "Couldn't save the source code.\n"; return false; }
        return compile(source, object, messages);
    }) && step("Linking", [&](std::string &messages) {
        return link(object, request.stubs, program, messages);
    }) && step("Packaging", [&](std::string &messages) {
        auto binary = llvm::MemoryBuffer::getFile(program, false, false);
        if (!binary) { messages = "Couldn't read the finished program.\n"; return false; }
        Zip zip;
        zip.add("Payload/MadeOnPhone.app/MadeOnPhone", (*binary)->getBuffer(), true);
        zip.add("Payload/MadeOnPhone.app/Info.plist", infoPlist);
        zip.add("Payload/MadeOnPhone.app/PkgInfo", "APPL????");
        if (!writeFile(request.output, zip.finish())) { messages = "Couldn't save the IPA.\n"; return false; }
        return true;
    });
}
