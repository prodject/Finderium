#import <Cocoa/Cocoa.h>
#import <dlfcn.h>

/// Scripting addition. Finder loads it, then the tweak bundle loads into the
/// Finder process. The system copy lives in /Library/Application Support/Finderium.

static NSString *const FITweakBundle = @"/Library/Application Support/Finderium/Finderium.bundle";

static void FILoadTweak(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"Finder"]) return;
        NSString *executable = [FITweakBundle stringByAppendingPathComponent:@"Contents/MacOS/Finderium"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:executable]) {
            NSLog(@"[Finderium] tweak not found at %@", executable);
            return;
        }
        void *handle = dlopen(executable.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (handle) {
            NSLog(@"[Finderium] tweak loaded");
        } else {
            const char *error = dlerror();
            NSLog(@"[Finderium] tweak load failed: %s", error ? error : "unknown error");
        }
    });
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
