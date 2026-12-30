// The compiler talks to macros through a library called SwiftInProcPluginServer. This one takes its place: it passes messages on
// to Swift's own, but answers itself for macros that were downloaded. Those are WebAssembly, which wasm3 reads like data, so iOS
// doesn't need them to be signed. They only get a message and give an answer: there's nothing here to reach files or the internet.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <dlfcn.h>
#include <unistd.h>
#include "wasm3.h"

#ifdef __APPLE__
#define ORIGINAL "libSwiftPluginServer.dylib"
#else
#define ORIGINAL "libSwiftPluginServer.so"
#endif
#define MAX_MACROS 64

typedef _Bool (*Handler)(const uint8_t *, long, uint8_t **, long *);

typedef struct {
    char *name, *path;
    uint8_t *bytes;                 // wasm3 keeps using the file's contents.
    IM3Environment environment;
    IM3Runtime runtime;
    IM3Function pump;
    const uint8_t *input;
    size_t input_left;
    uint8_t *output;
    size_t output_size, output_space;
    char message[400];              // What the macro said when it stopped.
} Macro;

static Macro macros[MAX_MACROS];
static int macro_count;

// MARK: What a macro may ask for

enum { OK = 0, BAD_FILE = 8, NOT_THERE = 44, NOT_POSSIBLE = 58 };

#define ARGUMENTS Macro *macro = _ctx->userdata; (void)macro; m3ApiReturnType(uint32_t)

m3ApiRawFunction(no_list_sizes) {
    ARGUMENTS m3ApiGetArgMem(uint32_t *, count) m3ApiGetArgMem(uint32_t *, size)
    m3ApiCheckMem(count, 4); m3ApiCheckMem(size, 4);
    m3ApiWriteMem32(count, 0); m3ApiWriteMem32(size, 0);
    m3ApiReturn(OK);
}
m3ApiRawFunction(no_list) { ARGUMENTS m3ApiReturn(OK); }
m3ApiRawFunction(no_file) { ARGUMENTS m3ApiReturn(BAD_FILE); }
m3ApiRawFunction(no_path) { ARGUMENTS m3ApiReturn(NOT_THERE); }
m3ApiRawFunction(no_seek) { ARGUMENTS m3ApiReturn(NOT_POSSIBLE); }

m3ApiRawFunction(file_status) {
    ARGUMENTS m3ApiGetArg(uint32_t, file) m3ApiGetArgMem(uint8_t *, status)
    if (file > 2) m3ApiReturn(BAD_FILE);
    m3ApiCheckMem(status, 24);
    memset(status, 0, 24);
    status[0] = 2;                              // Like a terminal, so nothing waits in a buffer.
    memset(status + 8, 0xff, 16);
    m3ApiReturn(OK);
}

m3ApiRawFunction(file_read) {
    ARGUMENTS m3ApiGetArg(uint32_t, file) m3ApiGetArgMem(uint32_t *, parts) m3ApiGetArg(uint32_t, count) m3ApiGetArgMem(uint32_t *, result)
    if (file != 0) m3ApiReturn(BAD_FILE);
    m3ApiCheckMem(parts, (uint64_t)count * 8); m3ApiCheckMem(result, 4);
    uint32_t total = 0;
    for (uint32_t i = 0; i < count; i++) {
        uint8_t *to = m3ApiOffsetToPtr(m3ApiReadMem32(&parts[i * 2]));
        size_t size = m3ApiReadMem32(&parts[i * 2 + 1]);
        if (size > macro->input_left) size = macro->input_left;
        m3ApiCheckMem(to, size);
        memcpy(to, macro->input, size);
        macro->input += size, macro->input_left -= size, total += size;
    }
    m3ApiWriteMem32(result, total);
    m3ApiReturn(OK);
}

m3ApiRawFunction(file_write) {
    ARGUMENTS m3ApiGetArg(uint32_t, file) m3ApiGetArgMem(uint32_t *, parts) m3ApiGetArg(uint32_t, count) m3ApiGetArgMem(uint32_t *, result)
    if (file != 1 && file != 2) m3ApiReturn(BAD_FILE);
    m3ApiCheckMem(parts, (uint64_t)count * 8); m3ApiCheckMem(result, 4);
    uint32_t total = 0;
    for (uint32_t i = 0; i < count; i++) {
        const uint8_t *from = m3ApiOffsetToPtr(m3ApiReadMem32(&parts[i * 2]));
        size_t size = m3ApiReadMem32(&parts[i * 2 + 1]);
        m3ApiCheckMem(from, size);
        if (file == 2) {
            size_t used = strlen(macro->message), room = sizeof macro->message - 1 - used, part = size < room ? size : room;
            memcpy(macro->message + used, from, part);
            macro->message[used + part] = 0;
        } else {
            if (macro->output_size + size > macro->output_space) {
                size_t space = (macro->output_size + size) * 2;
                uint8_t *bigger = realloc(macro->output, space);
                if (!bigger) m3ApiTrap("out of memory");
                macro->output = bigger, macro->output_space = space;
            }
            memcpy(macro->output + macro->output_size, from, size);
            macro->output_size += size;
        }
        total += size;
    }
    m3ApiWriteMem32(result, total);
    m3ApiReturn(OK);
}

// Always the same numbers, so that building twice gives the same app.
m3ApiRawFunction(random_numbers) {
    ARGUMENTS m3ApiGetArgMem(uint8_t *, to) m3ApiGetArg(uint32_t, size)
    m3ApiCheckMem(to, size);
    uint64_t x = 0x9E3779B97F4A7C15;
    for (uint32_t i = 0; i < size; i++) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; to[i] = (uint8_t)x; }
    m3ApiReturn(OK);
}
m3ApiRawFunction(clock_time) {
    ARGUMENTS m3ApiGetArg(uint32_t, clock) m3ApiGetArg(uint64_t, precision) m3ApiGetArgMem(uint64_t *, time)
    (void)clock; (void)precision;
    m3ApiCheckMem(time, 8);
    m3ApiWriteMem64(time, 0);
    m3ApiReturn(OK);
}
m3ApiRawFunction(stop) { m3ApiTrap(m3Err_trapExit); }

static const struct { const char *name, *types; M3RawCall call; } functions[] = {
    {"args_get", "i(ii)", no_list}, {"args_sizes_get", "i(ii)", no_list_sizes},
    {"environ_get", "i(ii)", no_list}, {"environ_sizes_get", "i(ii)", no_list_sizes},
    {"fd_close", "i(i)", no_file}, {"fd_fdstat_get", "i(ii)", file_status}, {"fd_prestat_get", "i(ii)", no_file},
    {"fd_prestat_dir_name", "i(iii)", no_file}, {"fd_read", "i(iiii)", file_read}, {"fd_seek", "i(iIii)", no_seek},
    {"fd_write", "i(iiii)", file_write}, {"path_open", "i(iiiiiIIii)", no_path}, {"proc_exit", "v(i)", stop},
    {"random_get", "i(ii)", random_numbers}, {"clock_time_get", "i(iIi)", clock_time},
    {"fd_fdstat_set_flags", "i(ii)", no_file}, {"fd_filestat_get", "i(ii)", no_file}, {"fd_filestat_set_size", "i(iI)", no_file},
    {"fd_pread", "i(iiiIi)", no_file}, {"fd_pwrite", "i(iiiIi)", no_file}, {"fd_readdir", "i(iiiIi)", no_file}, {"fd_sync", "i(i)", no_file}, {"fd_tell", "i(ii)", no_file},
    {"path_filestat_get", "i(iiiii)", no_path}, {"path_create_directory", "i(iii)", no_path}, {"path_unlink_file", "i(iii)", no_path},
    {"path_remove_directory", "i(iii)", no_path}, {"path_readlink", "i(iiiiii)", no_path}, {"path_rename", "i(iiiiii)", no_path}, {"path_symlink", "i(iiiii)", no_path},
    {"sched_yield", "i()", no_list},
};

// MARK: Running one

static void unload(Macro *macro) {
    if (macro->runtime) m3_FreeRuntime(macro->runtime);
    if (macro->environment) m3_FreeEnvironment(macro->environment);
    free(macro->bytes);
    macro->runtime = NULL, macro->environment = NULL, macro->bytes = NULL, macro->pump = NULL;
}

/// Returns what went wrong, or NULL.
static const char *load(Macro *macro) {
    if (macro->pump) return NULL;
    macro->message[0] = 0;
    FILE *file = fopen(macro->path, "rb");
    if (!file) return "its file is missing";
    fseek(file, 0, SEEK_END);
    long size = ftell(file);
    fseek(file, 0, SEEK_SET);
    macro->bytes = size > 0 && size < 1 << 28 ? malloc(size) : NULL;
    size_t got = macro->bytes ? fread(macro->bytes, 1, size, file) : 0;
    fclose(file);
    if (!got || got != (size_t)size) return "its file can't be read";

    IM3Module module = NULL;
    IM3Function start = NULL;
    macro->environment = m3_NewEnvironment();
    macro->runtime = macro->environment ? m3_NewRuntime(macro->environment, 4 << 20, macro) : NULL;
    if (!macro->runtime) return "out of memory";
    M3Result problem = m3_ParseModule(macro->environment, &module, macro->bytes, (uint32_t)size);
    if (problem) return problem;
    problem = m3_LoadModule(macro->runtime, module);
    if (problem) { m3_FreeModule(module); return problem; }
    for (size_t i = 0; i < sizeof functions / sizeof *functions; i++) {
        problem = m3_LinkRawFunctionEx(module, "wasi_snapshot_preview1", functions[i].name, functions[i].types, functions[i].call, macro);
        if (problem && problem != m3Err_functionLookupFailed) return problem;
    }
    if ((problem = m3_FindFunction(&start, macro->runtime, "_start"))) return problem;
    // This gets the macro ready, and it may then end the way a program does.
    if ((problem = m3_CallV(start)) && problem != m3Err_trapExit) return problem;
    return m3_FindFunction(&macro->pump, macro->runtime, "swift_wasm_macro_v1_pump");
}

static _Bool give(const char *text, long size, uint8_t **output, long *output_size, _Bool failed) {
    uint8_t *copy = malloc(size > 0 ? size : 1);
    if (!copy) abort();
    memcpy(copy, text, size);
    *output = copy, *output_size = size;
    return failed;
}

/// The text after a key. Quotes inside of texts have a backslash, so this can't find one of those by mistake.
static char *text_after(const char *key, const uint8_t *input, long size) {
    long length = (long)strlen(key);
    for (long i = 0; i + length < size; i++) {
        if (input[i] != '"' || memcmp(input + i, key, length) != 0) continue;
        char *text = malloc(size - i - length + 1);
        long count = 0;
        if (!text) abort();
        for (i += length; i < size && input[i] != '"'; i++) {
            if (input[i] == '\\' && i + 1 < size) i++;      // Only slashes and spaces are in paths, and "\/" is a slash.
            text[count++] = (char)input[i];
        }
        text[count] = 0;
        return text;
    }
    return NULL;
}

/// The file with the code that a request is about, and where in it that is. The code around it has empty names.
static char *place_of(const uint8_t *input, long size, long *offset) {
    static const char key[] = "\"fileName\":\"", number[] = "\"offset\":";
    for (long i = 0; i + (long)sizeof key < size; i++) {
        if (input[i] != '"' || memcmp(input + i, key, sizeof key - 1) != 0 || input[i + sizeof key - 1] == '"') continue;
        char *file = text_after(key, input + i, size - i);
        for (; i + (long)sizeof number < size && input[i] != '}'; i++) {
            if (input[i] != '"' || memcmp(input + i, number, sizeof number - 1) != 0) continue;
            for (i += sizeof number - 1; i < size && input[i] >= '0' && input[i] <= '9' && *offset < 1L << 40; i++) *offset = *offset * 10 + (input[i] - '0');
            break;
        }
        return file;
    }
    return NULL;
}

static _Bool ask(Macro *macro, const uint8_t *input, long size, uint8_t **output, long *output_size) {
    const char *problem = load(macro);
    if (!problem) {
        // Messages start with their size.
        uint8_t *message = malloc(size + 8);
        if (!message) abort();
        for (int i = 0; i < 8; i++) message[i] = (uint8_t)((uint64_t)size >> i * 8);
        memcpy(message + 8, input, size);
        macro->input = message, macro->input_left = size + 8, macro->output_size = 0, macro->message[0] = 0;
        problem = m3_CallV(macro->pump);
        free(message);
        macro->input = NULL, macro->input_left = 0;
        uint64_t answer = 0;
        for (int i = 0; i < 8 && macro->output_size >= 8; i++) answer |= (uint64_t)macro->output[i] << i * 8;
        if (!problem && (macro->output_size < 8 || answer != macro->output_size - 8)) problem = "it gave no answer";
        if (!problem) return give((char *)macro->output + 8, (long)answer, output, output_size, 0);
    }
    // The compiler shows this at the place where the macro is used.
    long offset = 0;
    char *text = malloc(8000), *file = place_of(input, size, &offset);
    if (!text) abort();
    int length = snprintf(text, 1000, "{\"expandMacroResult\":{\"diagnostics\":[{\"message\":\"The macro %s stopped: ", macro->name);
    const char *parts[] = {problem, *macro->message ? ". " : "", macro->message, "\",\"severity\":\"error\",\"position\":{\"fileName\":\"", file ? file : ""};
    for (int part = 0; part < 5; part++) {
        for (const char *c = parts[part]; *c && length < 7000; c++) {
            if (part != 3 && (*c == '"' || *c == '\\')) text[length++] = '\\';
            text[length++] = (unsigned char)*c < 32 ? ' ' : *c;
        }
    }
    length += snprintf(text + length, 900, "\",\"offset\":%ld},\"highlights\":[],\"notes\":[],\"fixIts\":[]}]}}", offset);
    free(file);
    // It may have stopped halfway through something, so the next message gets a fresh one.
    unload(macro);
    give(text, length, output, output_size, 0);
    free(text);
    return 0;
}

// MARK: Messages

static _Bool is_download(const char *path) {
    uint8_t start[4] = {0};
    FILE *file = path ? fopen(path, "rb") : NULL;
    if (!file) return 0;
    size_t count = fread(start, 1, 4, file);
    fclose(file);
    return count == 4 && memcmp(start, "\0asm", 4) == 0;
}

static Handler original(void) {
    static Handler handler;
    if (handler) return handler;
    Dl_info info;
    char path[1200];
    if (!dladdr((void *)original, &info) || strlen(info.dli_fname) > 1000) return NULL;
    strcpy(path, info.dli_fname);
    char *name = strrchr(path, '/');
    strcpy(name ? name + 1 : path, ORIGINAL);
    void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (library) handler = (Handler)dlsym(library, "swift_inproc_plugins_handle_message");
    return handler;
}

__attribute__((visibility("default")))
_Bool swift_inproc_plugins_handle_message(const uint8_t *input, long size, uint8_t **output, long *output_size) {
    static const char loads[] = "{\"loadPluginLibrary\":", expands[] = "{\"expand";
    if (size > (long)sizeof loads && memcmp(input, loads, sizeof loads - 1) == 0) {
        char *path = text_after("\"libraryPath\":\"", input, size), *name = text_after("\"moduleName\":\"", input, size);
        Macro *macro = NULL;
        for (int i = 0; name && i < macro_count; i++) if (strcmp(macros[i].name, name) == 0) macro = &macros[i];
        if (is_download(path) && name && (macro || macro_count < MAX_MACROS)) {
            if (!macro) { macro = &macros[macro_count++]; macro->name = name; name = NULL; }
            if (!macro->path || strcmp(macro->path, path) != 0) { unload(macro); free(macro->path); macro->path = path; path = NULL; }
            free(path); free(name);
            const char *problem = load(macro);
            if (problem) {
                char text[600];
                int length = snprintf(text, sizeof text, "The macro %s can't be used: %s", macro->name, problem);
                unload(macro);
                return give(text, length, output, output_size, 1);
            }
            static const char done[] = "{\"loadPluginLibraryResult\":{\"loaded\":true,\"diagnostics\":[]}}";
            return give(done, sizeof done - 1, output, output_size, 0);
        }
        // Another project may have the same macro built in.
        if (macro) { unload(macro); free(macro->path); macro->path = NULL; }
        free(path); free(name);
    } else if (size > (long)sizeof expands && memcmp(input, expands, sizeof expands - 1) == 0) {
        char *name = text_after("\"moduleName\":\"", input, size);
        Macro *macro = NULL;
        for (int i = 0; name && i < macro_count; i++) if (macros[i].path && strcmp(macros[i].name, name) == 0) macro = &macros[i];
        free(name);
        if (macro) return ask(macro, input, size, output, output_size);
    }
    Handler handler = original();
    if (!handler) { static const char none[] = "Swift's own macro server is missing"; return give(none, sizeof none - 1, output, output_size, 1); }
    return handler(input, size, output, output_size);
}
