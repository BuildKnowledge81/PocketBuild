// For tests on Linux only: stands in for the engine's Swift compiler by starting the real one as a program.
// SWIFT_FRONTEND must be the path of a swift-frontend.
#include "Engine.h"
#include <cstdio>
#include <cstdlib>
#include <string>

extern "C" int pb_swift(const char *const *arguments, int count, pb_log log, void *context) {
    const char *tool = getenv("SWIFT_FRONTEND");
    if (!tool) return 0;
    // The program needs -frontend first, but the function in the real engine refuses it.
    if (count > 0 && std::string(arguments[0]) == "-frontend") {
        log(context, "error: unknown argument: '-frontend'\n");
        return 0;
    }
    std::string command = "'" + std::string(tool) + "' -frontend";
    for (int i = 0; i < count; i++) command += " '" + std::string(arguments[i]) + "'";
    FILE *pipe = popen((command + " 2>&1").c_str(), "r");
    if (!pipe) return 0;
    std::string text;
    char buffer[4096];
    while (size_t n = fread(buffer, 1, sizeof buffer, pipe)) text.append(buffer, n);
    if (!text.empty()) log(context, text.c_str());
    return pclose(pipe) == 0;
}
