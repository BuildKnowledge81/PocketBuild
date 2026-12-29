#import <Foundation/Foundation.h>
#include <stdint.h>

// Fast.S
uint64_t fast_sum(const uint32_t *numbers, uint64_t count);

// Modern.cpp
#ifdef __cplusplus
extern "C"
#endif
int modern_evens(int limit);

// Old.c
int old_standard(void);
const char *old_text(void);

// Counted.m
@interface Counted : NSObject
/// Whether a weak reference turns into nil once its object is gone.
+ (BOOL)weakReferencesWork;
+ (NSInteger)livingObjects;
@end
