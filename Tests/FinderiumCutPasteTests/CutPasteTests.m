#import "FinderiumTweak.h"

@interface FITestBrowserWindow : NSWindow
@end
@implementation FITestBrowserWindow
@end
@interface FIFileList : NSView
@end
@implementation FIFileList
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface FIFileNameField : NSTextField
@property NSURL *fileURL;
@end
@implementation FIFileNameField
- (NSURL *)accessibilityURL { return self.fileURL; }
@end
@interface FITestSidebar : NSView
@end
@implementation FITestSidebar
@end

// A model of Finder's native Copy/Move commands. Production code only dispatches
// these menu actions; the test model owns all temporary-file operations.
@interface FINativeFileCommands : NSObject
@property NSArray<NSURL *> *selection;
@property NSURL *destination;
@property BOOL copyNoOp;
@property BOOL copyText;
@property BOOL cancelMove;
@property NSUInteger copyCalls;
@property NSUInteger moveCalls;
@property NSUndoManager *undo;
@end
@implementation FINativeFileCommands
- (void)copyFiles:(id)sender {
    NSAssert([sender isKindOfClass:NSMenuItem.class], @"Copy must use native menu sender");
    self.copyCalls++;
    if (self.copyNoOp) return;
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.cut"];
    [board clearContents];
    if (self.copyText) [board setString:@"Some text" forType:NSPasteboardTypeString];
    else [board writeObjects:self.selection];
}
- (void)moveFiles:(id)sender {
    NSAssert([sender isKindOfClass:NSMenuItem.class], @"Move must use native menu sender");
    self.moveCalls++;
    if (self.cancelMove) return;
    NSArray<NSURL *> *files = [[NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.cut"]
        readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    for (NSURL *source in files) {
        NSURL *target = [self.destination URLByAppendingPathComponent:source.lastPathComponent];
        NSError *error;
        NSAssert([[NSFileManager defaultManager] moveItemAtURL:source toURL:target error:&error], @"Model move failed: %@",error);
        [self.undo registerUndoWithTarget:self handler:^(FINativeFileCommands *commands) {
            [[NSFileManager defaultManager] moveItemAtURL:target toURL:source error:NULL];
        }];
    }
}
- (void)wrongCommand:(id)sender { @throw [NSException exceptionWithName:@"WrongCommand" reason:@"Wrong modifier command dispatched" userInfo:nil]; }
@end

static void Check(BOOL value, NSString *message) {
    if (!value) @throw [NSException exceptionWithName:@"CutPasteTest" reason:message userInfo:nil];
}
static void SetFlag(NSString *key, BOOL value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, value ? kCFBooleanTrue : kCFBooleanFalse, (__bridge CFStringRef)FIFinderiumPreferencesSuite);
    CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
}
static NSEvent *Key(NSWindow *window, NSString *key, unsigned short code) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
        timestamp:0 windowNumber:window.windowNumber context:nil characters:key charactersIgnoringModifiers:key isARepeat:NO keyCode:code];
}
static BOOL Press(NSWindow *window, NSString *key, unsigned short code) {
    return FIHandleKeyEvent(Key(window,key,code),window) == nil;
}
static NSMenuItem *Command(NSMenu *menu, NSString *title, NSString *key, NSEventModifierFlags mask, id target, SEL action) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.keyEquivalentModifierMask = mask;
    item.target = target;
    [menu addItem:item];
    return item;
}
int main(void) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];
        NSURL *root = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
        NSURL *source = [root URLByAppendingPathComponent:@"source" isDirectory:YES];
        NSURL *target = [root URLByAppendingPathComponent:@"target" isDirectory:YES];
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtURL:source withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtURL:target withIntermediateDirectories:YES attributes:nil error:NULL];
        NSMutableArray<NSURL *> *files = [NSMutableArray array];
        for (NSString *name in @[@"Первый файл.txt", @"dollar $ and 'quote'.txt"]) {
            NSURL *url = [source URLByAppendingPathComponent:name];
            [@"test content" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            [files addObject:url];
        }
        NSWindow *window = [[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(0,0,700,400)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        FIFileList *list = [[FIFileList alloc] initWithFrame:window.contentView.bounds];
        window.contentView = list;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:list];
        NSMutableArray<NSTableCellView *> *cells = [NSMutableArray array];
        NSMutableArray<FIFileNameField *> *fields = [NSMutableArray array];
        for (NSUInteger i = 0; i < files.count; i++) {
            NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0,40*i,300,30)];
            FIFileNameField *field = [[FIFileNameField alloc] initWithFrame:NSMakeRect(30,0,260,30)];
            field.fileURL = files[i];
            field.stringValue = files[i].lastPathComponent;
            [cell addSubview:field];
            [list addSubview:cell];
            [cells addObject:cell];
            [fields addObject:field];
        }
        cells[1].alphaValue = 0.7;
        FIFileNameField *sameName = [[FIFileNameField alloc] initWithFrame:NSMakeRect(0,100,300,30)];
        sameName.fileURL = [target URLByAppendingPathComponent:files[0].lastPathComponent];
        [list addSubview:sameName];
        FITestSidebar *sidebar = [[FITestSidebar alloc] initWithFrame:NSMakeRect(400,0,200,100)];
        FIFileNameField *favorite = [[FIFileNameField alloc] initWithFrame:sidebar.bounds];
        favorite.fileURL = files[0];
        [sidebar addSubview:favorite];
        [list addSubview:sidebar];
        FINativeFileCommands *native = [FINativeFileCommands new];
        native.selection = files;
        native.destination = target;
        native.undo = [NSUndoManager new];
        NSMenu *main = [NSMenu new];
        NSMenuItem *editItem = [NSMenuItem new];
        NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
        edit.autoenablesItems = NO;
        editItem.submenu = edit;
        [main addItem:editItem];
        NSMenuItem *copy = Command(edit,@"Copy",@"c",NSEventModifierFlagCommand,native,@selector(copyFiles:));
        Command(edit,@"Wrong move",@"v",NSEventModifierFlagCommand|NSEventModifierFlagOption|NSEventModifierFlagShift,native,@selector(wrongCommand:));
        NSMenuItem *move = Command(edit,@"Move Here",@"v",NSEventModifierFlagCommand|NSEventModifierFlagOption,native,@selector(moveFiles:));
        move.alternate = YES;
        NSApp.mainMenu = main;
        @try {
            SetFlag(@"serviceEnabled",YES);
            SetFlag(@"cutPasteEnabled",YES);
            NSPasteboard *board = [NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.cut"];
            [board clearContents];
            [board setString:@"unrelated old clipboard" forType:NSPasteboardTypeString];
            Check(Press(window,@"ч",7),@"Russian Cmd X was not consumed");
            Check(native.copyCalls == 1 && FICutItemCount() == 2,@"Cut did not copy the current native selection");
            Check([fm fileExistsAtPath:files[0].path],@"Cmd X moved a file before paste");
            Check(fabs(cells[0].alphaValue - 0.45) < 0.001 && fabs(cells[1].alphaValue - 0.315) < 0.001, @"Cut did not fade native file cells");
            Check(fields[0].alphaValue == 1 && sameName.alphaValue == 1 && favorite.alphaValue == 1, @"Cut faded a duplicate child, unrelated same-name file, or sidebar favorite");
            fields[0].fileURL = sameName.fileURL;
            FIRefreshCutAppearance();
            Check(cells[0].alphaValue == 1 && fabs(cells[1].alphaValue - 0.315) < 0.001, @"Reused row retained another file's cut appearance");
            fields[0].fileURL = files[0];
            FIRefreshCutAppearance();
            Check(fabs(cells[0].alphaValue - 0.45) < 0.001, @"Returning to the source file did not restore cut appearance");
            Check(Press(window,@"м",9),@"Russian Cmd V did not dispatch Move Here");
            Check(native.moveCalls == 1 && FICutItemCount() == 0,@"Move intent was not consumed once");
            Check(cells[0].alphaValue == 1 && cells[1].alphaValue == 0.7, @"Paste did not restore original file opacity");
            Check(![fm fileExistsAtPath:files[0].path] && [fm fileExistsAtPath:[target URLByAppendingPathComponent:files[0].lastPathComponent].path],@"Wrong files were moved");
            Check(!Press(window,@"v",9) && native.moveCalls == 1,@"Second paste repeated the pending move");
            if (native.undo.groupingLevel > 0) [native.undo endUndoGrouping];
            [native.undo undo];
            Check([fm fileExistsAtPath:files[0].path],@"Native model undo did not remain available");

            Check(Press(window,@"x",7),@"Cut failed");
            [board clearContents]; [board setString:@"replacement" forType:NSPasteboardTypeString];
            Check(!Press(window,@"v",9) && FICutItemCount() == 0,@"Clipboard replacement retained cut intent");
            Check(cells[0].alphaValue == 1 && cells[1].alphaValue == 0.7, @"Clipboard replacement left cut cells faded");
            Press(window,@"x",7);
            [board clearContents]; [board writeObjects:files];
            Check(!Press(window,@"v",9),@"A new clipboard entry containing the same URLs retained cut intent");
            Press(window,@"x",7);
            Check(!Press(window,@"c",8) && FICutItemCount() == 0,@"Cmd C did not cancel cut");
            Check(cells[0].alphaValue == 1 && cells[1].alphaValue == 0.7, @"Copy did not cancel visual cut state");
            Press(window,@"x",7);
            cells[0].alphaValue = 0.8; // Another renderer changes opacity while cut.
            FIClearCutIntent();
            Check(cells[0].alphaValue == 0.8, @"Clear overwrote an external opacity change");
            cells[0].alphaValue = 1;

            Press(window,@"x",7);
            NSEvent *nativeMoveKey = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                modifierFlags:NSEventModifierFlagCommand | NSEventModifierFlagOption timestamp:0 windowNumber:window.windowNumber
                context:nil characters:@"v" charactersIgnoringModifiers:@"v" isARepeat:NO keyCode:9];
            Check(FIHandleKeyEvent(nativeMoveKey,window) == nativeMoveKey && FICutItemCount() == 0, @"Native Cmd Option V left stale cut intent");
            native.copyNoOp = YES;
            [board clearContents]; [board writeObjects:files];
            Press(window,@"x",7);
            Check(FICutItemCount() == 0 && !Press(window,@"v",9),@"No-op Copy marked old clipboard files for move");
            native.copyNoOp = NO;
            native.copyText = YES;
            Press(window,@"x",7);
            Check(FICutItemCount() == 0,@"Text clipboard was marked as files");
            native.copyText = NO;
            copy.enabled = NO;
            Check(!Press(window,@"x",7),@"Disabled Copy was dispatched");
            copy.enabled = YES;

            Press(window,@"x",7);
            move.enabled = NO;
            Check(Press(window,@"v",9) && FICutItemCount() == 2,@"Unavailable Move silently became Copy or lost retry intent");
            move.enabled = YES;
            native.cancelMove = YES;
            Check(Press(window,@"v",9) && FICutItemCount() == 0,@"Native cancellation left reusable move intent");
            Check([fm fileExistsAtPath:files[0].path],@"Cancelling native move removed a source file");
            native.cancelMove = NO;

            NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0,0,100,30)];
            [list addSubview:text];
            [window makeFirstResponder:text];
            Check(!Press(window,@"x",7) && !Press(window,@"v",9),@"Text editing was intercepted");
            [window makeFirstResponder:list];
            Press(window,@"x",7);
            SetFlag(@"cutPasteEnabled",NO);
            Check(FICutItemCount() == 0 && !Press(window,@"x",7),@"Disabled cut feature still works");
            Check(cells[0].alphaValue == 1 && cells[1].alphaValue == 0.7, @"Disabled cut feature left gray cells");
            SetFlag(@"cutPasteEnabled",YES);
            Press(window,@"x",7);
            SetFlag(@"serviceEnabled",NO);
            Check(!Press(window,@"x",7) && !Press(window,@"v",9) && FICutItemCount() == 0,@"Stopped service still intercepts file shortcuts");
            NSLog(@"PASS: native file clipboard, two files, Russian shortcuts, one-shot move, model undo/cancel, file fading/reuse/restore, clipboard replacement, retry, text focus and feature/service disable");
        } @catch (NSException *exception) {
            NSLog(@"FAIL: %@",exception.reason);
            return 1;
        } @finally {
            FIClearCutIntent();
            NSApp.mainMenu = nil;
            [window orderOut:nil];
            [[NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.cut"] releaseGlobally];
            [NSUserDefaults.standardUserDefaults removePersistentDomainForName:FIFinderiumPreferencesSuite];
            [fm removeItemAtURL:root error:NULL];
        }
    }
    return 0;
}
