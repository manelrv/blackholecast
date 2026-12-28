#import "BlackholeCastObjC.h"

NSErrorDomain const BHCExceptionErrorDomain = @"com.blackholecast.audio-engine.exception";

@implementation BHCExceptionCatcher

+ (BOOL)perform:(NS_NOESCAPE void (^)(void))block error:(NSError *_Nullable *_Nullable)error {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error != NULL) {
            NSString *name = exception.name ?: @"NSException";
            NSString *reason = exception.reason ?: @"";
            *error = [NSError errorWithDomain:BHCExceptionErrorDomain
                                         code:1
                                     userInfo:@{
                                         NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@: %@", name, reason],
                                         @"name": name,
                                         @"reason": reason,
                                     }];
        }
        return NO;
    }
}

@end
