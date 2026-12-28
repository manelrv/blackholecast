#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Error domain of the errors `+perform:error:` returns for a caught NSException.
FOUNDATION_EXPORT NSErrorDomain const BHCExceptionErrorDomain;

/// AVAudioEngine reports some failures by raising an NSException, which Swift
/// cannot catch (it aborts the app). Every AVAudioEngine call that can raise
/// runs through here.
@interface BHCExceptionCatcher : NSObject

/// Runs `block`. When it raises an NSException, returns NO and sets `error`
/// (domain `BHCExceptionErrorDomain`, localized description "name: reason",
/// `userInfo` also holds the exception's `name` and
/// `reason`). Swift sees it as `try BHCExceptionCatcher.perform { ... }`.
+ (BOOL)perform:(NS_NOESCAPE void (^)(void))block error:(NSError *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END
