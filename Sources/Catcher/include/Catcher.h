// Swift can't catch the exceptions that Apple's Objective-C frameworks use for mistakes, and one that isn't caught closes the app.
#ifdef __APPLE__
#import <Foundation/Foundation.h>

/// Runs something, and returns the reason if an exception stops it.
NSString *_Nullable PBCatchException(void (NS_NOESCAPE ^_Nonnull work)(void));
#endif
