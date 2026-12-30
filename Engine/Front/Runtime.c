// Goes into the apps PocketBuild makes, if they need it. `if #available(iOS 18, *)` in Swift calls the first function.
#include <stdint.h>
#include <stddef.h>

#if __is_target_os(tvos)
#define PLATFORM 3
#else
#define PLATFORM 2
#endif

typedef struct { uint32_t platform, version; } build_version;
void *dlsym(void *, const char *);
int sysctlbyname(const char *, void *, size_t *, void *, size_t);

int32_t __isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t patch) {
    build_version wanted = {platform, (major & 0xFFFF) << 16 | (minor & 0xFF) << 8 | (patch & 0xFF)};
    _Bool (*check)(uint32_t, build_version *) = (_Bool (*)(uint32_t, build_version *))dlsym((void *)-2, "_availability_version_check");
    if (check) return check(1, &wanted);

    char text[32] = {0};
    size_t size = sizeof text - 1;
    if (sysctlbyname("kern.osproductversion", text, &size, NULL, 0) != 0) return 0;
    uint32_t parts[3] = {0};
    for (int i = 0, part = 0; text[i] && part < 3; i++) {
        if (text[i] == '.') part++;
        else if (text[i] >= '0' && text[i] <= '9') parts[part] = parts[part] * 10 + (text[i] - '0');
    }
    return ((parts[0] & 0xFFFF) << 16 | (parts[1] & 0xFF) << 8 | (parts[2] & 0xFF)) >= wanted.version;
}

/// What older compilers call. 2 means iOS, and 3 means tvOS.
int32_t __isOSVersionAtLeast(int32_t major, int32_t minor, int32_t patch) {
    return __isPlatformVersionAtLeast(PLATFORM, major, minor, patch);
}
