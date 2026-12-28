#pragma once
#include <functional>
#include <string>

struct BuildRequest {
    std::string source;     // The C code to compile.
    std::string stubs;      // Folder of .tbd files describing the system libraries.
    std::string workFolder; // For temporary files. Must exist.
    std::string output;     // Where to put the .ipa.
};

/// Compiles, links and packages an app inside this process, using no other programs and no network.
/// `log` receives progress and any compiler errors.
bool buildApp(const BuildRequest &request, const std::function<void(const std::string &)> &log);
