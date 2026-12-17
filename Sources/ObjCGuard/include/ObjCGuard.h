#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `work` and turns an Objective-C exception raised inside it into an error.
///
/// Swift cannot catch Objective-C exceptions; one that escapes ends the app. Apple's audio code
/// raises them for things that are not bugs of ours, such as putting a tap on a microphone that
/// has just gone away. Returns NO and fills `error` (the exception's name and reason) when
/// something was raised.
BOOL SKCatching(NS_NOESCAPE void (^work)(void), NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END
