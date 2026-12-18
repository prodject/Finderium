#import <Cocoa/Cocoa.h>
#import <CoreServices/CoreServices.h>
#import <dlfcn.h>

/// Scripting addition. Finder loads it, then the tweak bundle loads into the
/// Finder process. The system copy lives in /Library/Application Support/Finderium.

static NSString *const FITweakBundle = @"/Library/Application Support/Finderium/Finderium.bundle";

static OSErr FILoadTweak(void) {
    if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"Finder"]) return errAEEventNotHandled;
    static dispatch_once_t once;
    static OSErr result = errAEEventNotHandled;
    dispatch_once(&once, ^{
        NSString *executable = [FITweakBundle stringByAppendingPathComponent:@"Contents/MacOS/Finderium"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:executable]) {
            NSLog(@"[Finderium] tweak not found at %@", executable);
            result = fnfErr;
            return;
        }
        void *handle = dlopen(executable.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (handle) {
            result = noErr;
            NSLog(@"[Finderium] tweak loaded");
        } else {
            result = errAEEventFailed;
            const char *error = dlerror();
            NSLog(@"[Finderium] tweak load failed: %s", error ? error : "unknown error");
        }
    });
    return result;
}

/// OSAXHandlers.Events.FINIinit.Handler resolves this exported C symbol.
/// An Objective-C method on NSPrincipalClass does not satisfy that ABI.
__attribute__((visibility("default")))
OSErr HandleInitEvent(const AppleEvent *event, AppleEvent *reply, SRefCon refcon) {
    return FILoadTweak();
}

__attribute__((constructor)) static void FIInjectorEntry(void) {
    FILoadTweak();
}

/// Handler declared in Info.plist. Finder sends this event when our app asks.
@interface FinderiumInjector : NSObject
@end

@implementation FinderiumInjector

- (void)handleInitEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply {
    FILoadTweak();
}

@end
