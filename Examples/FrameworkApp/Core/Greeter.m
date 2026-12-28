#import <Core/Core.h>
#import <Core/Core-Swift.h>

@implementation Greeter
- (NSString *)greet:(NSString *)name { return [NSString stringWithFormat:@"Hi, %@", name]; }
- (NSInteger)answer { return [Calculator answer]; }
@end
