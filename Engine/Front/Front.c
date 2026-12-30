// Stands in front of the compiler library and adjusts the arguments before passing them on.
// It's plain C with no system headers, so fixes here can be built on Linux, without a Mac. See build.sh.
#include <stdarg.h>
#include <stddef.h>
#include "../Engine.h"

#define EXPORT __attribute__((visibility("default")))

typedef int (*tool)(const char *const *, int, pb_log, void *);
typedef struct { const char *file; void *base; const char *symbol; void *address; } image_info;
void *dlopen(const char *, int);
void *dlsym(void *, const char *);
void *malloc(size_t);
void free(void *);
char *strrchr(const char *, int);
int strcmp(const char *, const char *);
int access(const char *, int);
int mkdir(const char *, int);
int unlink(const char *);
int strncmp(const char *, const char *, size_t);
int snprintf(char *, size_t, const char *, ...);

#ifdef __APPLE__
#define ANYWHERE ((void *)-2)
#define LIBRARY ".dylib"
#else
#define ANYWHERE ((void *)0)
#define LIBRARY ".so"
#endif

static tool find(const char *name) {
    static void *library;
    if (!library) library = dlopen(COMPILER, 2);
    return library ? (tool)dlsym(library, name) : NULL;
}

static int run(const char *name, const char *const *arguments, int count, pb_log log, void *context) {
    tool found = find(name);
    if (found) return found(arguments, count, log, context);
    log(context, "Part of the compiler couldn't be loaded\n");
    return 0;
}

/// The app's folder, found from where this library is: <app>/Frameworks/BuildEngine.framework/BuildEngine.
static int app_folder(char *path, size_t size) {
    int (*locate)(const void *, image_info *) = (int (*)(const void *, image_info *))dlsym(ANYWHERE, "dladdr");
    image_info info;
    if (!locate || !locate((const void *)app_folder, &info) || !info.file) return 0;
    if (snprintf(path, size, "%s", info.file) >= (int)size) return 0;
    for (int i = 0; i < 3; i++) {
        char *slash = strrchr(path, '/');
        if (!slash) return 0;
        *slash = 0;
    }
    return 1;
}

/// Macs don't care about capitals in file names, but iPhones do. So a library that's in "Libavcodec.framework" and asks for
/// <libavcodec/version.h> only works on a Mac. This makes a folder where each .xcframework also has a lowercase name.
static int lowercase_names(const char *const *arguments, int count, const char *cache, char *folder, size_t size) {
    int made = 0;
    int (*symlink)(const char *, const char *) = (int (*)(const char *, const char *))dlsym(ANYWHERE, "symlink");
    if (!symlink || snprintf(folder, size, "%s/Lowercase", cache) >= (int)size) return 0;
    for (int i = 0; i < count; i++) {
        // -F<path>/<Name>.xcframework/<kind>, in one part or two.
        const char *path = arguments[i];
        if (strncmp(path, "-F", 2) == 0) path += 2;
        char name[256], target[1100], link[1400];
        if (path[0] != '/' || snprintf(target, sizeof target, "%s", path) >= (int)sizeof target) continue;
        char *kind = strrchr(target, '/');
        if (!kind || kind == target) continue;
        *kind = 0;
        char *start = strrchr(target, '/'), *dot = strrchr(target, '.');
        if (!start || !dot || dot < start || strcmp(dot, ".xcframework") != 0) continue;
        *dot = 0;
        if (snprintf(name, sizeof name, "%s", start + 1) >= (int)sizeof name) continue;
        if (snprintf(target, sizeof target, "%s/%s.framework", path, name) >= (int)sizeof target || access(target, 4) != 0) continue;
        int changed = 0;
        for (char *c = name; *c; c++) if (*c >= 'A' && *c <= 'Z') { *c += 'a' - 'A'; changed = 1; }
        if (!changed) continue;
        if (!made) { mkdir(cache, 0755); mkdir(folder, 0755); }
        if (snprintf(link, sizeof link, "%s/%s.framework", folder, name) >= (int)sizeof link) continue;
        unlink(link);
        if (symlink(target, link) == 0) made = 1;
    }
    return made;
}

EXPORT int pb_clang(const char *const *arguments, int count, pb_log log, void *context) {
    char frameworks[1100], more[1100], names[1100];
    const char **all = malloc((count + 48) * sizeof *all);
    if (!all) return 0;
    int total = 0;
    for (; total < count; total++) all[total] = arguments[total];
    // Since Clang 21 the compiler has to be told where Apple's frameworks are.
    for (int i = 0; i + 1 < count; i++) {
        if (strcmp(arguments[i], "-isysroot") != 0) continue;
        snprintf(frameworks, sizeof frameworks, "%s/System/Library/Frameworks", arguments[i + 1]);
        snprintf(more, sizeof more, "%s/System/Library/SubFrameworks", arguments[i + 1]);
        all[total++] = "-iframework";
        all[total++] = frameworks;
        all[total++] = "-iframework";
        all[total++] = more;
        // Xcode's compiler accepts a bit more Objective-C this way.
        all[total++] = "-fcompatibility-qualified-id-block-type-checking";
        break;
    }
    // What the chip can do has to be listed too, or the fast maths in Apple's Accelerate headers doesn't exist.
    static const char *const features[] = {"+v8.3a", "+aes", "+complxnum", "+crc", "+fp-armv8", "+fullfp16", "+jsconv", "+lse",
                                           "+neon", "+pauth", "+perfmon", "+ras", "+rcpc", "+rdm", "+sha2"};
    for (int i = 0; i + 1 < count; i++) {
        if (strcmp(arguments[i], "-target-cpu") != 0 || strcmp(arguments[i + 1], "apple-a12") != 0) continue;
        for (size_t j = 0; j < sizeof features / sizeof *features; j++) { all[total++] = "-target-feature"; all[total++] = features[j]; }
        break;
    }
    for (int i = 0; i < count; i++) {
        if (strncmp(arguments[i], "-fmodules-cache-path=", 21) != 0) continue;
        if (lowercase_names(arguments, count, arguments[i] + 21, names, sizeof names)) {
            all[total++] = "-F";
            all[total++] = names;
        }
        break;
    }
    int result = run("pb_clang", all, total, log, context);
    free(all);
    return result;
}

EXPORT int pb_swift(const char *const *arguments, int count, pb_log log, void *context) {
    size_t (*available)(void) = (size_t (*)(void))dlsym(ANYWHERE, "os_proc_available_memory");
    if (available) {
        char text[80];
        snprintf(text, sizeof text, "  Memory left before starting: %d MB\n", (int)(available() >> 20));
        log(context, text);
    }
    const char **all = malloc((count + 8) * sizeof *all);
    if (!all) return 0;
    char folder[1024], names[1100], images[1100], macros[1100], loader[1100];
    int total = 0, has_assets = 0;
    for (; total < count; total++) {
        all[total] = arguments[total];
        const char *name = strrchr(arguments[total], '/');
        if (name && strcmp(name, "/PocketBuildAssets.swift") == 0) has_assets = 1;
    }
    int has_folder = app_folder(folder, sizeof folder);
    if (has_assets && has_folder) {
        snprintf(images, sizeof images, "%s/SwiftResources/PocketBuildImages.swift", folder);
        if (access(images, 4) == 0) all[total++] = images;
    }
    // Macros such as @Observable are small libraries that the compiler loads through this one.
    if (has_folder) {
        snprintf(macros, sizeof macros, "%s/Frameworks", folder);
        snprintf(loader, sizeof loader, "%s/libSwiftInProcPluginServer" LIBRARY, macros);
        if (access(loader, 4) == 0) {
            all[total++] = "-in-process-plugin-server-path";
            all[total++] = loader;
            all[total++] = "-plugin-path";
            all[total++] = macros;
        }
    }
    for (int i = 0; i + 1 < count; i++) {
        if (strcmp(arguments[i], "-module-cache-path") != 0) continue;
        if (lowercase_names(arguments, count, arguments[i + 1], names, sizeof names)) {
            all[total++] = "-F";
            all[total++] = names;
        }
        break;
    }
    // Some things only exist when two modules are used together, such as PhotosPicker with PhotosUI and SwiftUI.
    all[total++] = "-enable-cross-import-overlays";
    int result = run("pb_swift", all, total, log, context);
    free(all);
    return result;
}

EXPORT int pb_link(const char *const *arguments, int count, pb_log log, void *context) {
    char folder[1024], runtime[1100], frameworks[1100];
    const char **all = malloc((count + 2) * sizeof *all);
    if (!all) return 0;
    int total = 0;
    for (; total < count; total++) all[total] = arguments[total];
    // Xcode adds a library like this to every app.
    if (app_folder(folder, sizeof folder)) {
        const char *system = "";
        for (int i = 0; i + 1 < count; i++) if (strcmp(arguments[i], "-platform_version") == 0 && strcmp(arguments[i + 1], "tvos") == 0) system = "TV";
        snprintf(runtime, sizeof runtime, "%s/SwiftResources/libPocketRuntime%s.a", folder, system);
        if (access(runtime, 4) == 0) all[total++] = runtime;
    }
    // Some parts of UIKit are in a second folder of frameworks.
    for (int i = 0; i + 1 < count; i++) {
        if (strcmp(arguments[i], "-syslibroot") != 0) continue;
        snprintf(frameworks, sizeof frameworks, "-F%s/System/Library/SubFrameworks", arguments[i + 1]);
        if (access(frameworks + 2, 4) == 0) all[total++] = frameworks;
        break;
    }
    int result = run("pb_link", all, total, log, context);
    free(all);
    return result;
}
