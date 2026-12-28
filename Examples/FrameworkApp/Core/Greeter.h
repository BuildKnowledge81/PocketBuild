#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface Greeter : NSObject
- (NSString *)greet:(NSString *)name;
/// The answer from the Swift half of this framework.
- (NSInteger)answer;
@end
NS_ASSUME_NONNULL_END
