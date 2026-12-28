#pragma once
// Clang, LLD and the Swift compiler as a library, because an iPhone app can't start other programs.
// Every function takes the arguments its command-line tool would, runs in this process, and returns 1 if it worked.
// Call them one at a time, from a thread with a large stack (16 MB is enough).
#ifdef __cplusplus
extern "C" {
#endif

typedef void (*pb_log)(void *context, const char *text);

/// Arguments as for `clang -cc1`.
int pb_clang(const char *const *arguments, int count, pb_log log, void *context);
/// Arguments as for `swift-frontend`, but without the `-frontend` that comes first there. Only in engines built with Swift.
int pb_swift(const char *const *arguments, int count, pb_log log, void *context);
/// Arguments as for `ld64.lld`, without the program name.
int pb_link(const char *const *arguments, int count, pb_log log, void *context);

#ifdef __cplusplus
}
#endif
