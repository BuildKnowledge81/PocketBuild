#import <Foundation/Foundation.h>

@interface TBOldList : NSObject
@property (nonatomic, retain, nonnull) NSMutableArray<NSString *> *items;
- (NSUInteger)addTwice:(nonnull NSString *)text;
@end
