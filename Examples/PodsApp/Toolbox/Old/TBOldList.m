#import "TBOldList.h"

@implementation TBOldList
- (instancetype)init {
    if ((self = [super init])) { _items = [[NSMutableArray alloc] init]; }
    return self;
}
- (NSUInteger)addTwice:(NSString *)text {
    NSString *copy = [[text copy] autorelease];
    [_items addObject:copy];
    [_items addObject:copy];
    return _items.count;
}
- (void)dealloc {
    [_items release];
    [super dealloc];
}
@end
