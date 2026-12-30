// The few parts of the system that wasm3 and MacroServer.c use, so they can be built for iPhone without Apple's headers.
// build.sh makes this stand in for all of the usual ones, such as <stdio.h>.
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdarg.h>
#include <limits.h>
#include <float.h>

typedef struct file FILE;
extern FILE *__stdoutp, *__stderrp;
#define stdout __stdoutp
#define stderr __stderrp
#define SEEK_SET 0
#define SEEK_END 2
FILE *fopen(const char *, const char *);
int fclose(FILE *);
size_t fread(void *, size_t, size_t, FILE *);
int fseek(FILE *, long, int);
long ftell(FILE *);
int fflush(FILE *);
int remove(const char *);
int rename(const char *, const char *);
#define errno (*__error())
int *__error(void);
#define ERANGE 34
long long strtoll(const char *, char **, int);
double strtod(const char *, char **);
static inline int isspace(int c) { return c == 32 || (c >= 9 && c <= 13); }
int printf(const char *, ...);
int fprintf(FILE *, const char *, ...);
int snprintf(char *, size_t, const char *, ...);
int vsnprintf(char *, size_t, const char *, va_list);

void *malloc(size_t);
void *calloc(size_t, size_t);
void *realloc(void *, size_t);
void free(void *);
_Noreturn void abort(void);
unsigned long strtoul(const char *, char **, int);
unsigned long long strtoull(const char *, char **, int);

void *memcpy(void *, const void *, size_t);
void *memmove(void *, const void *, size_t);
void *memset(void *, int, size_t);
int memcmp(const void *, const void *, size_t);
void *memchr(const void *, int, size_t);
size_t strlen(const char *);
int strcmp(const char *, const char *);
int strncmp(const char *, const char *, size_t);
char *strcpy(char *, const char *);
char *strncpy(char *, const char *, size_t);
char *strrchr(const char *, int);
char *strchr(const char *, int);

double fabs(double), ceil(double), floor(double), trunc(double), rint(double), sqrt(double), copysign(double, double);
float fabsf(float), ceilf(float), floorf(float), truncf(float), rintf(float), sqrtf(float), copysignf(float, float);
#define isnan(x) __builtin_isnan(x)
#define signbit(x) __builtin_signbit(x)
#define INFINITY __builtin_inff()
#define NAN __builtin_nanf("")

#define RTLD_NOW 2
#define RTLD_LOCAL 4
typedef struct { const char *dli_fname; void *dli_fbase; const char *dli_sname; void *dli_saddr; } Dl_info;
void *dlopen(const char *, int);
void *dlsym(void *, const char *);
int dladdr(const void *, Dl_info *);

#define assert(x) ((void)0)
#define PRIi32 "i"
#define PRIu32 "u"
#define PRIx32 "x"
#define PRIi64 "lli"
#define PRIu64 "llu"
#define PRIx64 "llx"
