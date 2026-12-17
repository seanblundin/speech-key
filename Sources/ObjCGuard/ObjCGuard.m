#import "ObjCGuard.h"

BOOL SKCatching(NS_NOESCAPE void (^work)(void), NSError **error) {
    @try {
        work();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSString *said = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason ?: @"no reason given"];
            *error = [NSError errorWithDomain:@"SpeechKey.ObjCException" code:1 userInfo:@{NSLocalizedDescriptionKey: said}];
        }
        return NO;
    }
}
