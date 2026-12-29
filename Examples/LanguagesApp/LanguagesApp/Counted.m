#import "Bridge.h"

#if __has_feature(objc_arc)
#error This file counts references itself, as apps did before 2011
#endif

static NSInteger living = 0;

@implementation Counted

- (instancetype)init {
    self = [super init];
    if (self) living++;
    return self;
}

- (void)dealloc {
    living--;
    [super dealloc];
}

+ (NSInteger)livingObjects { return living; }

+ (BOOL)weakReferencesWork {
    Counted *object = [[Counted alloc] init];
    __weak Counted *reference = object;
    BOOL before;
    // Reading a weak reference keeps the object until the pool ends.
    @autoreleasepool { before = reference != nil && living == 1; }
    [object release];
    return before && reference == nil && living == 0;
}

@end
