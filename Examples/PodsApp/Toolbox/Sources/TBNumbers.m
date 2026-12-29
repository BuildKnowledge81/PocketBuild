#import "TBNumbers.h"
#import "TBSecret.h"
#import <Toolbox/Toolbox-Swift.h>

@implementation TBNumbers
- (NSInteger)answer { return TOOLBOX_ANSWER + TBSecretZero; }
- (NSString *)wordFromSwift { return [[[TBWords alloc] init] hello]; }
@end
