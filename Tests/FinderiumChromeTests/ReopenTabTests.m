#import "FinderiumTweak.h"
#import "FinderiumDiskImages.h"

@interface FIReopenBrowserWindow : NSWindow
@end
@implementation FIReopenBrowserWindow
@end
@interface FIReopenBrowserWindowController : NSWindowController
@property NSURL *folderURL;
@end
@implementation FIReopenBrowserWindowController
- (NSURL *)restorableStateRepresentedURL { return self.folderURL; }
@end
static void Check(BOOL value, NSString *message) {
    if (!value) @throw [NSException exceptionWithName:@"ReopenTest" reason:message userInfo:nil];
}
static NSWindow *Window(NSURL *url) {
    NSWindow *window=[[FIReopenBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,1000,600)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    window.tabbingMode=NSWindowTabbingModePreferred;
    window.tabbingIdentifier=@"Finderium.ReopenTest";
    window.representedURL=url;
    return window;
}
static void Flag(NSString *key, BOOL enabled) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,enabled?kCFBooleanTrue:kCFBooleanFalse,
        (__bridge CFStringRef)FIFinderiumPreferencesSuite);
    CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
}
static void TestSingleWindow(void) {
    Flag(@"serviceEnabled",YES); Flag(@"tabsEnabled",YES); Flag(@"singleWindowEnabled",NO);
    FISetDiskImageClassifierForTesting(^BOOL(NSURL *url) { return [url.path hasPrefix:@"/Volumes/Test Disk"]; });
    NSWindow *host=Window([NSURL fileURLWithPath:@"/tmp"]);
    NSWindow *old=Window([NSURL fileURLWithPath:@"/Applications"]);
    NSWindow *disk=Window([NSURL fileURLWithPath:@"/tmp"]);
    NSWindow *folder=Window([NSURL fileURLWithPath:@"/Users"]);
    host.tabbingMode=old.tabbingMode=folder.tabbingMode=NSWindowTabbingModeDisallowed;
    @try {
        [old orderFront:nil]; FIHandleWindowPresentation(old);
        [host makeKeyAndOrderFront:nil]; FIHandleWindowPresentation(host);
        Flag(@"singleWindowEnabled",YES);
        FIHandleWindowPresentation(old);
        Check(![host.tabGroup.windows containsObject:old],@"Enabling single window regrouped an existing window");
        disk.opaque=YES;disk.backgroundColor=NSColor.whiteColor;
        // Finder can publish the destination only after early chrome attachment.
        FIAttachTabStrip(disk);
        Check(FIWindowTabStrip(disk)!=nil,@"Late-destination fixture did not receive early chrome");
        disk.representedURL=[NSURL fileURLWithPath:@"/Volumes/Test Disk"];
        Flag(@"clearGlassEnabled",YES);
        NSRect imageFrame=disk.frame;
        NSView *imageContent=disk.contentView;
        for (NSNumber *enabled in @[@YES,@NO]) {
            Flag(@"singleWindowEnabled",enabled.boolValue);
            [disk orderFront:nil]; FIHandleWindowPresentation(disk); FIAttachTabStrip(disk);
            Check(![host.tabGroup.windows containsObject:disk],@"Disk image was grouped with a regular browser");
            Check(disk.tabbingMode==NSWindowTabbingModeDisallowed,@"Disk image allowed native automatic tabbing");
            Check(!FIWindowTabStrip(disk) && disk.toolbar==nil && disk.contentView==imageContent,
                @"Finderium modified native installer chrome/content");
            Check(NSEqualRects(disk.frame,imageFrame),@"Disk image was stretched when changing single-window preference");
            Check(disk.isOpaque && [disk.backgroundColor isEqual:NSColor.whiteColor],@"Image inherited Finderium transparency");
        }
        Flag(@"singleWindowEnabled",YES);
        [folder orderFront:nil]; FIHandleWindowPresentation(folder);
        Check([host.tabGroup.windows containsObject:folder] && host.tabGroup.selectedWindow==folder,@"External folder was not selected in the existing window");
        Flag(@"singleWindowEnabled",NO);
        NSWindow *separate=Window([NSURL fileURLWithPath:@"/Library"]);
        separate.tabbingMode=NSWindowTabbingModeDisallowed;
        [separate orderFront:nil]; FIHandleWindowPresentation(separate);
        Check(![host.tabGroup.windows containsObject:separate],@"Disabled preference still grouped a folder");
        [separate close];
        NSLog(@"PASS: single-window folders, separate untouched disk images with either preference, existing windows and disabled preference");
    } @finally {
        Flag(@"singleWindowEnabled",NO); Flag(@"clearGlassEnabled",NO); FISetDiskImageClassifierForTesting(nil);
        for (NSWindow *window in @[folder,disk,old,host]) [window close];
    }
}

int main(void) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        TestSingleWindow();
        NSWindow *host=Window(nil);
        NSMutableArray *created=[NSMutableArray array];
        __block NSURL *requested=nil;
        __block BOOL succeed=NO;
        __block void (^pending)(BOOL)=nil;
        FISetReopenHandlerForTesting(^(NSURL *url, void (^done)(BOOL)) {
            requested=url;
            if (succeed) { NSWindow *tab=Window(url); [created addObject:tab]; [tab orderFront:nil]; }
            pending=[done copy];
        });
        NSEvent *event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:NSEventModifierFlagCommand|NSEventModifierFlagShift timestamp:0
            windowNumber:host.windowNumber context:nil characters:@"T" charactersIgnoringModifiers:@"T"
            isARepeat:NO keyCode:17];
        @try {
            Check(FIHandleKeyEvent(event,host)==nil && !requested,@"Empty reopen leaked to Finder's menu");
            NSURL *a=[NSURL fileURLWithPath:@"/tmp/Folder A's $data"];
            NSURL *b=[NSURL fileURLWithPath:@"/tmp/Folder B"];
            NSWindow *first=Window(a), *second=Window(b);
            FIReopenBrowserWindowController *native=[FIReopenBrowserWindowController new];
            native.folderURL=b; native.window=second;
            second.windowController=native;
            second.representedURL=[NSURL URLWithString:@"FilesystemPlaceholder"];
            [host makeKeyAndOrderFront:nil];
            FIRememberClosedTab(first); FIRememberClosedTab(first); FIRememberClosedTab(second);
            [first close]; [second close];
            Check(FIHandleKeyEvent(event,host)==nil && [requested isEqual:b],@"Background tab URL or history order is wrong");
            requested=nil;
            FIHandleKeyEvent(event,host);
            Check(!requested,@"Repeated shortcut started overlapping restores");
            pending(NO); pending=nil;
            succeed=YES;
            FIHandleKeyEvent(event,host);
            Check([requested isEqual:b],@"Failed reopen discarded history");
            pending(YES); pending=nil;
            Check([host.tabGroup.windows containsObject:created.lastObject],@"Restored folder was not joined to the original group");
            Check(host.tabGroup.selectedWindow==created.lastObject,@"Restored tab was not selected");
            FIHandleKeyEvent(event,host);
            Check([requested isEqual:a],@"Older closed tab was not retained");
            pending(YES); pending=nil;
            requested=nil; FIHandleKeyEvent(event,host);
            Check(!requested,@"One closed tab was recorded more than once");
            NSLog(@"PASS: background-tab capture, LIFO restore, failure retry, duplicate suppression, async guard and original tab group");
        } @catch (NSException *exception) {
            NSLog(@"FAIL: %@",exception.reason); return 1;
        } @finally {
            FISetReopenHandlerForTesting(nil);
            [host orderOut:nil]; for (NSWindow *window in created) [window orderOut:nil];
        }
    }
    return 0;
}
