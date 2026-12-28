// Runs the engine on this computer: good code, broken code, then good code again, as someone using the app might.
#include "Engine.h"
#include <cstdio>
#include <fstream>
#include <sstream>

int main(int, char **argv) {
    std::stringstream code;
    code << std::ifstream(argv[1]).rdbuf();
    auto log = [](const std::string &text) { fputs(text.c_str(), stdout); };
    auto build = [&](const std::string &source) { return buildApp({source, argv[2], argv[3], argv[4]}, log); };
    if (!build(code.str())) return 1;
    if (build("int main(void) { return missing; }")) return 2;          // Compile error.
    if (build("void nowhere(void); int main(void) { nowhere(); }")) return 3; // Link error.
    if (!build(code.str())) return 4;
    puts("ENGINE OK");
}
