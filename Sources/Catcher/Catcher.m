#include "Catcher.h"
#ifdef __APPLE__
NSString *PBCatchException(void (NS_NOESCAPE ^work)(void)) {
    @try { work(); } @catch (NSException *exception) { return exception.reason ?: exception.name; }
    return nil;
}
#endif
