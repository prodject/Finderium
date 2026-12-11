#import "FinderiumTweak.h"
#import <ApplicationServices/ApplicationServices.h>
#import <objc/runtime.h>

NSString *const FIFinderiumPreferencesSuite = @"com.finderium.shared";
NSString *const FIStatusPath = @"/tmp/finderium.status";

#pragma mark - Preferences

BOOL FIFlag(NSString *key, BOOL fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)FIFinderiumPreferencesSuite);
    if (!value) return fallback;
    BOOL result = fallback;
    if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)value);
    } else if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        result = [(__bridge NSNumber *)value boolValue];
    }
    CFRelease(value);
    return result;
}

#pragma mark - Window detection

BOOL FIIsFolderWindow(NSWindow *window) {
    if (!window) return NO;
    if (![window isKindOfClass:[NSWindow class]]) return NO;
    if ([window isKindOfClass:[NSPanel class]]) return NO;
    if (!(window.styleMask & NSWindowStyleMaskTitled)) return NO;
    if (window.level != NSNormalWindowLevel) return NO;
    if (window.sheetParent) return NO;
    NSString *windowClass = NSStringFromClass(window.class);
    NSString *controllerClass = window.windowController
        ? NSStringFromClass(window.windowController.class) : @"";
    BOOL browser = [windowClass containsString:@"BrowserWindow"] ||
                   [controllerClass containsString:@"BrowserWindowController"];
    if (!browser) return NO;
    if ([windowClass containsString:@"PhotoPicker"]) return NO;
    return YES;
}

NSWindow *FIActiveFolderWindow(void) {
    NSWindow *window = NSApp.keyWindow ?: NSApp.mainWindow;
    return FIIsFolderWindow(window) ? window : nil;
}

#pragma mark - Elements

static id FIAttribute(AXUIElementRef element, CFStringRef key) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, key, &value) != kAXErrorSuccess) return nil;
    return (__bridge_transfer id)value;
}

static NSArray<NSURL *> *FIURLsFromRows(id rows) {
    if (![rows isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (id row in (NSArray *)rows) {
        if (CFGetTypeID((__bridge CFTypeRef)row) != AXUIElementGetTypeID()) continue;
        id url = FIAttribute((__bridge AXUIElementRef)row, kAXURLAttribute);
        if ([url isKindOfClass:[NSURL class]]) [urls addObject:url];
    }
    return urls;
}

static NSArray<NSURL *> *FISelectedURLs(NSWindow *window) {
    AXUIElementRef app = AXUIElementCreateApplication(getpid());
    if (!app) return @[];
    id focused = FIAttribute(app, kAXFocusedUIElementAttribute);
    CFRelease(app);
    if (!focused || CFGetTypeID((__bridge CFTypeRef)focused) != AXUIElementGetTypeID()) return @[];
    AXUIElementRef element = (__bridge AXUIElementRef)focused;
    for (NSString *key in @[(__bridge NSString *)kAXSelectedRowsAttribute,
                            (__bridge NSString *)kAXSelectedChildrenAttribute,
                            (__bridge NSString *)kAXSelectedCellsAttribute]) {
        NSArray<NSURL *> *urls = FIURLsFromRows(FIAttribute(element, (__bridge CFStringRef)key));
        if (urls.count > 0) return urls;
    }
    return @[];
}

static NSURL *FIFolderURL(NSWindow *window) {
    AXUIElementRef app = AXUIElementCreateApplication(getpid());
    if (!app) return nil;
    id focusedWindow = FIAttribute(app, kAXFocusedWindowAttribute);
    CFRelease(app);
    if (!focusedWindow || CFGetTypeID((__bridge CFTypeRef)focusedWindow) != AXUIElementGetTypeID()) return nil;
    id document = FIAttribute((__bridge AXUIElementRef)focusedWindow, kAXDocumentAttribute);
    if ([document isKindOfClass:[NSURL class]]) return document;
    if ([document isKindOfClass:[NSString class]]) {
        NSURL *url = [NSURL URLWithString:document];
        if (url) return url;
    }
    return nil;
}

#pragma mark - Move intent

static NSArray<NSURL *> *FIIntentURLs = nil;
static NSInteger FIIntentChangeCount = -1;

static void FIClearIntent(void) {
    FIIntentURLs = nil;
    FIIntentChangeCount = -1;
}

static NSPasteboard *FIPasteboard(void) {
    return [NSPasteboard generalPasteboard];
}

/// Marks the selection. It does not touch files or the pasteboard contents.
static BOOL FICutSelection(NSWindow *window) {
    if (!FIFlag(@"cutPasteEnabled", YES)) return NO;
    NSArray<NSURL *> *urls = FISelectedURLs(window);
    if (urls.count == 0) return NO;
    FIIntentURLs = urls;
    FIIntentChangeCount = FIPasteboard().changeCount;
    return YES;
}

static BOOL FIIntentValid(void) {
    if (FIIntentURLs.count == 0) return NO;
    return FIPasteboard().changeCount == FIIntentChangeCount;
}

static NSMenuItem *FIFindMoveMenuItem(NSMenu *menu) {
    for (NSMenuItem *item in menu.itemArray) {
        NSString *key = item.keyEquivalent.lowercaseString;
        NSEventModifierFlags mask = item.keyEquivalentModifierMask;
        if ([key isEqualToString:@"v"] &&
            (mask & NSEventModifierFlagOption) && (mask & NSEventModifierFlagCommand)) {
            return item;
        }
        if (item.submenu) {
            NSMenuItem *found = FIFindMoveMenuItem(item.submenu);
            if (found) return found;
        }
    }
    return nil;
}

/// Sends Finder's own "Move Item Here" command, so conflicts, cancel and
/// undo stay native.
static BOOL FIPerformMoveHere(void) {
    NSMenuItem *item = FIFindMoveMenuItem(NSApp.mainMenu);
    if (!item || !item.action) return NO;
    return [NSApp sendAction:item.action to:item.target from:item];
}

#pragma mark - Closed tabs

static NSMutableArray<NSURL *> *FIClosedURLs(void) {
    static NSMutableArray *urls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ urls = [NSMutableArray array]; });
    return urls;
}

static void FIRememberClosedURL(NSWindow *window) {
    NSURL *url = FIFolderURL(window);
    if (!url || !url.isFileURL) return;
    NSMutableArray<NSURL *> *stack = FIClosedURLs();
    [stack addObject:url];
    while (stack.count > 20) [stack removeObjectAtIndex:0];
}

static BOOL FIReopenClosedTab(void) {
    NSURL *url = FIClosedURLs().lastObject;
    if (!url) return NO;
    [FIClosedURLs() removeLastObject];
    return [[NSWorkspace sharedWorkspace] openURL:url];
}

#pragma mark - Tabs

static NSArray<NSWindow *> *FITabWindows(NSWindow *window) {
    NSArray<NSWindow *> *windows = window.tabGroup.windows;
    if (windows.count == 0 || ![windows containsObject:window]) return @[window];
    return windows;
}

static BOOL FISelectTab(NSWindow *window, NSInteger index) {
    NSArray<NSWindow *> *windows = FITabWindows(window);
    if (index < 0 || index >= (NSInteger)windows.count) return NO;
    window.tabGroup.selectedWindow = windows[(NSUInteger)index];
    return YES;
}

static BOOL FIStepTab(NSWindow *window, NSInteger step) {
    NSArray<NSWindow *> *windows = FITabWindows(window);
    NSInteger count = (NSInteger)windows.count;
    if (count < 2) return NO;
    NSInteger current = (NSInteger)[windows indexOfObject:window.tabGroup.selectedWindow];
    if (current == NSNotFound) current = 0;
    NSInteger next = ((current + step) % count + count) % count;
    window.tabGroup.selectedWindow = windows[(NSUInteger)next];
    return YES;
}

#pragma mark - Tab strip

static NSMapTable<NSWindow *, FinderiumTabStrip *> *FIStrips(void) {
    static NSMapTable *strips;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        strips = [NSMapTable weakToStrongObjectsMapTable];
    });
    return strips;
}

int FIHiddenTabBarCount = -1;

static BOOL FIContainsTabBar(NSView *root) {
    if (!root) return NO;
    NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count > 0) {
        NSView *view = stack.lastObject;
        [stack removeLastObject];
        if ([NSStringFromClass(view.class).lowercaseString containsString:@"tabbar"]) return YES;
        [stack addObjectsFromArray:view.subviews];
    }
    return NO;
}

/// AppKit adds its own accessory row for the tab bar as soon as a window has
/// two tabs. That row is not wanted, so it is removed when found.
void FIRemoveNativeTabRow(NSWindow *window) {
    if (!window) return;
    if (!FIFlag(@"hideNativeTabBar", YES)) return;
    NSArray<NSTitlebarAccessoryViewController *> *accessories = window.titlebarAccessoryViewControllers;
    for (NSInteger index = (NSInteger)accessories.count - 1; index >= 0; index--) {
        NSTitlebarAccessoryViewController *controller = accessories[(NSUInteger)index];
        if (!FIContainsTabBar(controller.view)) continue;
        @try {
            [window removeTitlebarAccessoryViewControllerAtIndex:(NSUInteger)index];
        } @catch (NSException *exception) {
        }
    }
}

static NSMenuItem *FIFindItemForKey(NSMenu *menu, NSString *key) {
    for (NSMenuItem *item in menu.itemArray) {
        NSString *equivalent = item.keyEquivalent.lowercaseString;
        if (equivalent.length > 0 && [equivalent isEqualToString:key.lowercaseString]) {
            NSEventModifierFlags mask = item.keyEquivalentModifierMask;
            if ((mask & NSEventModifierFlagCommand) && !(mask & NSEventModifierFlagShift)) return item;
        }
        if (item.submenu) {
            NSMenuItem *found = FIFindItemForKey(item.submenu, key);
            if (found) return found;
        }
    }
    return nil;
}

BOOL FIPerformMenuItemKey(NSString *key) {
    if (key.length == 0) return NO;
    NSMenuItem *item = FIFindItemForKey(NSApp.mainMenu, key);
    if (!item || !item.action) return NO;
    return [NSApp sendAction:item.action to:item.target from:item];
}

@implementation NSWindow (FinderiumAccessory)

- (void)fi_addTitlebarAccessoryViewController:(NSTitlebarAccessoryViewController *)controller {
    if (!FIFlag(@"hideNativeTabBar", YES)) {
        [self fi_addTitlebarAccessoryViewController:controller];
        return;
    }
    if (FIContainsTabBar(controller.view)) return;
    [self fi_addTitlebarAccessoryViewController:controller];
}

@end

static NSView *FIFindSubview(NSView *root, NSString *namePart) {
    NSString *lower = namePart.lowercaseString;
    NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count > 0) {
        NSView *view = stack.lastObject;
        [stack removeLastObject];
        if ([NSStringFromClass(view.class).lowercaseString containsString:lower]) return view;
        [stack addObjectsFromArray:view.subviews];
    }
    return nil;
}

/// Turns Finder's own tab bar off, so its 36 pt row stops taking space.
/// Without this, the hidden bar leaves an empty gap under the tab strip.
void FIHideNativeTabRow(NSWindow *window) {
    if (!window) return;
    if (!FIFlag(@"hideNativeTabBar", YES)) return;
    if (FIHiddenTabBarCount <= 0) return;
    id controller = window.windowController;
    if (!controller) return;
    NSNumber *tries = objc_getAssociatedObject(window, "finderium.tabBarTries");
    NSInteger attempt = tries.integerValue;
    if (attempt >= 3) return;
    objc_setAssociatedObject(window, "finderium.tabBarTries", @(attempt + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    SEL visible = NSSelectorFromString(@"isTabBarVisible");
    if ([controller respondsToSelector:visible]) {
        BOOL shown = false;
        NSMethodSignature *signature = [controller methodSignatureForSelector:visible];
        if (signature && signature.methodReturnLength == sizeof(BOOL)) {
            NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
            invocation.target = controller;
            invocation.selector = visible;
            [invocation invoke];
            [invocation getReturnValue:&shown];
        }
        if (!shown) return;
    }
    SEL toggle = NSSelectorFromString(@"toggleTabBar:");
    if ([controller respondsToSelector:toggle]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [controller performSelector:toggle withObject:nil];
#pragma clang diagnostic pop
    }
}

static NSMapTable<NSWindow *, NSNumber *> *FIRowInsets(void) {
    static NSMapTable *insets;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ insets = [NSMapTable weakToStrongObjectsMapTable]; });
    return insets;
}

/// Finder keeps its toolbar and the titlebar accessories in one column.
/// Put the tab row on top, next to the traffic lights, and the toolbar under it.
/// The row keeps the left edge of Finder's toolbar, so both rows line up.
void FIRaiseTabRow(NSWindow *window) {
    NSView *frameView = window.contentView.superview;
    if (!frameView) return;
    NSView *accessory = FIFindSubview(frameView, @"TitlebarAccessoryContainer");
    NSView *toolbar = FIFindSubview(frameView, @"NSToolbarView");
    if (!accessory || !toolbar) return;
    NSView *board = accessory.superview;
    NSView *column = toolbar.superview;
    if (!board || !column) return;

    // Finder keeps a second accessory row for its own tab bar. It is hidden and
    // collapsed here, otherwise it leaves a 36 pt gap under the tabs.
    Class accessoryClass = NSClassFromString(@"NSTitlebarAccessoryContainerView");
    for (NSView *sibling in board.subviews) {
        if (sibling == accessory) continue;
        if (accessoryClass && ![sibling isKindOfClass:accessoryClass]) continue;
        if (!sibling.hidden) sibling.hidden = YES;
        if (!objc_getAssociatedObject(sibling, "finderium.collapsed")) {
            objc_setAssociatedObject(sibling, "finderium.collapsed", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSLayoutConstraint *zero = [sibling.heightAnchor constraintEqualToConstant:0];
            zero.priority = NSLayoutPriorityDefaultHigh;
            zero.active = YES;
        }
    }

    CGFloat columnHeight = NSHeight(column.bounds);
    CGFloat boardHeight = NSHeight(board.bounds);
    CGFloat toolbarHeight = NSHeight(toolbar.frame);
    if (columnHeight < boardHeight + toolbarHeight - 1.0) return;

    NSNumber *saved = [FIRowInsets() objectForKey:window];
    if (!saved) {
        CGFloat natural = NSMinX(board.frame);
        if (natural <= 78.0) natural = 78.0;
        saved = @(natural);
        [FIRowInsets() setObject:saved forKey:window];
    }
    CGFloat left = saved.doubleValue;

    // Tab row on top of the column, toolbar right under it.
    NSRect boardRect = NSMakeRect(left, columnHeight - boardHeight,
                                  NSWidth(column.bounds) - left - 4.0, boardHeight);
    if (!NSEqualRects(board.frame, boardRect)) board.frame = boardRect;

    NSRect toolbarRect = toolbar.frame;
    toolbarRect.origin.y = columnHeight - boardHeight - toolbarHeight;
    if (!NSEqualRects(toolbar.frame, toolbarRect)) toolbar.frame = toolbarRect;
}

NSString *FIWindowLayoutReport(NSWindow *window) {
    if (!window) return @"";
    NSView *frameView = window.contentView.superview;
    NSMutableString *report = [NSMutableString stringWithFormat:@"content=%@", NSStringFromRect(window.contentView.frame)];
    for (NSView *subview in frameView.subviews) {
        CGFloat top = NSMaxY(subview.frame);
        [report appendFormat:@" | %@ %.0fx%.0f@%.0f,%.0f(top=%.0f)",
            NSStringFromClass(subview.class), NSWidth(subview.frame), NSHeight(subview.frame),
            NSMinX(subview.frame), NSMinY(subview.frame), top];
        if ([subview isKindOfClass:NSClassFromString(@"NSTitlebarContainerView")]) {
            NSView *toolbar = FIFindSubview(subview, @"NSToolbarView");
            NSView *accessory = FIFindSubview(subview, @"TitlebarAccessoryContainer");
            [report appendFormat:@" [toolbar=%@ accessory=%@]",
                toolbar ? NSStringFromRect(toolbar.frame) : @"-",
                accessory ? NSStringFromRect(accessory.frame) : @"-"];
            for (NSView *inner in subview.subviews) {
                [report appendFormat:@" >>%@ %.0fx%.0f@%.0f,%.0f",
                    NSStringFromClass(inner.class), NSWidth(inner.frame), NSHeight(inner.frame),
                    NSMinX(inner.frame), NSMinY(inner.frame)];
                for (NSView *deep in inner.subviews) {
                    [report appendFormat:@" >>>%@ %.0fx%.0f@%.0f,%.0f",
                        NSStringFromClass(deep.class), NSWidth(deep.frame), NSHeight(deep.frame),
                        NSMinX(deep.frame), NSMinY(deep.frame)];
                    for (NSView *deeper in deep.subviews) {
                        [report appendFormat:@" >>>>%@ %.0fx%.0f@%.0f,%.0f",
                            NSStringFromClass(deeper.class), NSWidth(deeper.frame), NSHeight(deeper.frame),
                            NSMinX(deeper.frame), NSMinY(deeper.frame)];
                    }
                }
            }
        }
    }
    return report;
}

/// Finder draws its own tab bar. The strip replaces it.
/// AppKit puts the tab bar deep inside the window frame, so walk the whole tree
/// and repeat on every strip refresh: Finder shows it again when tabs change.
void FIHideNativeTabBar(NSWindow *window) {
    if (!window) return;
    if (!FIFlag(@"hideNativeTabBar", YES)) return;
    NSView *root = window.contentView.superview ?: window.contentView;
    if (!root) return;
    int found = 0;
    NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count > 0) {
        NSView *view = stack.lastObject;
        [stack removeLastObject];
        NSString *className = NSStringFromClass(view.class).lowercaseString;
        if ([className containsString:@"tabbar"] &&
            ![view isKindOfClass:[FinderiumTabStrip class]]) {
            found++;
            if (!view.hidden) view.hidden = YES;
            continue;
        }
        [stack addObjectsFromArray:view.subviews];
    }
    FIHiddenTabBarCount = found;
}

/// One row, created once per window, under Finder's toolbar. The toolbar stays
/// untouched: moving or hiding it breaks Finder's own tab handling.
void FIAttachTabStrip(NSWindow *window) {
    if (!window) return;
    if (!FIIsFolderWindow(window)) return;
    if (!FIFlag(@"tabsEnabled", YES)) return;

    FinderiumTabStrip *strip = [FIStrips() objectForKey:window];
    if (!strip) {
        strip = [[FinderiumTabStrip alloc] initWithHostWindow:window];
        NSTitlebarAccessoryViewController *accessory = [NSTitlebarAccessoryViewController new];
        accessory.view = strip;
        accessory.layoutAttribute = NSLayoutAttributeBottom;
        accessory.fullScreenMinHeight = 36.0;
        @try {
            [window addTitlebarAccessoryViewController:accessory];
        } @catch (NSException *exception) {
            return;
        }
        strip.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [FIStrips() setObject:strip forKey:window];
    }
    FIHideNativeTabBar(window);
    FIRemoveNativeTabRow(window);
    FIRaiseTabRow(window);
    [strip refresh];
}

#pragma mark - Keyboard

typedef NS_ENUM(NSInteger, FIAction) {
    FIActionNone = 0,
    FIActionToggleDual,
    FIActionSwitchPane,
    FIActionNextTab,
    FIActionPreviousTab,
    FIActionLastTab,
    FIActionReopen,
    FIActionCut,
    FIActionCopy,
    FIActionPaste,
    FIActionSelectTab
};

static BOOL FIIsEditing(NSWindow *window) {
    NSResponder *responder = window.firstResponder;
    if ([responder isKindOfClass:[NSTextView class]]) return YES;
    if ([responder isKindOfClass:[NSTextField class]]) return YES;
    NSString *className = responder ? NSStringFromClass(responder.class) : @"";
    if ([className containsString:@"FieldEditor"]) return YES;
    if ([className containsString:@"SearchField"]) return YES;
    if ([className containsString:@"TextView"]) return YES;
    return NO;
}

static FIAction FIActionForKey(NSString *key, NSEventModifierFlags flags, NSInteger *tabIndex) {
    BOOL command = (flags & NSEventModifierFlagCommand) != 0;
    BOOL option = (flags & NSEventModifierFlagOption) != 0;
    BOOL control = (flags & NSEventModifierFlagControl) != 0;
    BOOL shift = (flags & NSEventModifierFlagShift) != 0;
    if (command && !option && !control && !shift) {
        if ([key isEqualToString:@"u"]) return FIActionToggleDual;
        if ([key isEqualToString:@"x"]) return FIActionCut;
        if ([key isEqualToString:@"c"]) return FIActionCopy;
        if ([key isEqualToString:@"v"]) return FIActionPaste;
    }
    if (!command && option && !control && !shift && [key isEqualToString:@"tab"]) return FIActionSwitchPane;
    if (!command && !option && control && !shift && [key isEqualToString:@"tab"]) return FIActionNextTab;
    if (!command && !option && control && shift && [key isEqualToString:@"tab"]) return FIActionPreviousTab;
    if (command && !option && !control && shift && [key isEqualToString:@"t"]) return FIActionReopen;
    if (command && !option && !control && !shift && [key isEqualToString:@"9"]) return FIActionLastTab;
    if (command && !option && !control && !shift && FIFlag(@"chromeDigitsEnabled", NO)) {
        NSInteger number = key.integerValue;
        if (number >= 1 && number <= 8) {
            if (tabIndex) *tabIndex = number - 1;
            return FIActionSelectTab;
        }
    }
    return FIActionNone;
}

static NSEvent *FIDispatchKey(NSEvent *event, NSWindow *window) {
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if (key.length == 0) return event;
    if ([key isEqualToString:@"\t"]) key = @"tab";

    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSInteger index = -1;
    FIAction action = FIActionForKey(key, flags, &index);
    if (action == FIActionNone) return event;
    if (!FIIsFolderWindow(window) || FIIsEditing(window)) return event;
    if (window.attachedSheet) return event;

    switch (action) {
        case FIActionToggleDual:
            return [FinderiumDualMode toggleForWindow:window] ? nil : event;
        case FIActionSwitchPane:
            return [FinderiumDualMode switchActivePaneInWindow:window] ? nil : event;
        case FIActionNextTab:
            return FIStepTab(window, 1) ? nil : event;
        case FIActionPreviousTab:
            return FIStepTab(window, -1) ? nil : event;
        case FIActionLastTab:
            return FISelectTab(window, (NSInteger)FITabWindows(window).count - 1) ? nil : event;
        case FIActionSelectTab:
            return FISelectTab(window, index) ? nil : event;
        case FIActionReopen:
            return FIReopenClosedTab() ? nil : event;
        case FIActionCut:
            return FICutSelection(window) ? nil : event;
        case FIActionCopy:
            FIClearIntent();
            return event;
        case FIActionPaste:
            if (!FIIntentValid()) return event;
            return FIPerformMoveHere() ? nil : event;
        case FIActionNone:
            break;
    }
    return event;
}

#pragma mark - Window hooks

static void FISwizzle(Class cls, SEL original, SEL replacement) {
    Method first = class_getInstanceMethod(cls, original);
    Method second = class_getInstanceMethod(cls, replacement);
    if (first && second) method_exchangeImplementations(first, second);
}



@implementation NSObject (FinderiumTabBar)

/// Finder asks its window controller whether the tab bar is visible. Answering
/// no keeps its own tab row from being created, so no second row ever appears.
- (BOOL)fi_isTabBarVisible {
    return NO;
}

@end



@implementation NSWindow (Finderium)

- (void)fi_orderFront:(id)sender {
    [self fi_orderFront:sender];
    dispatch_async(dispatch_get_main_queue(), ^{ FIAttachTabStrip(self); });
}

- (void)fi_makeKeyAndOrderFront:(id)sender {
    [self fi_makeKeyAndOrderFront:sender];
    dispatch_async(dispatch_get_main_queue(), ^{ FIAttachTabStrip(self); });
}

@end

#pragma mark - Install

static void FIInstall(void) {
    NSInteger pid = getpid();
    NSLog(@"[Finderium] injected into Finder pid=%ld", (long)pid);

    FISwizzle([NSWindow class], @selector(orderFront:), @selector(fi_orderFront:));
    FISwizzle([NSWindow class], @selector(makeKeyAndOrderFront:), @selector(fi_makeKeyAndOrderFront:));
    FISwizzle([NSWindow class], @selector(addTitlebarAccessoryViewController:),
              @selector(fi_addTitlebarAccessoryViewController:));



    int classCount = objc_getClassList(NULL, 0);
    if (classCount > 0) {
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)classCount);
        classCount = objc_getClassList(classes, classCount);
        for (int i = 0; i < classCount; i++) {
            const char *name = class_getName(classes[i]);
            if (!name || !strstr(name, "BrowserWindowController")) continue;
            if (!class_getInstanceMethod(classes[i], @selector(isTabBarVisible))) continue;
            FISwizzle(classes[i], @selector(isTabBarVisible), @selector(fi_isTabBarVisible));
        }
        free(classes);
    }

    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                          handler:^NSEvent *(NSEvent *event) {
        return FIDispatchKey(event, event.window ?: FIActiveFolderWindow());
    }];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:NSWindowWillCloseNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        NSWindow *window = note.object;
        if (!FIIsFolderWindow(window)) return;
        FIRememberClosedURL(window);
        [FinderiumDualMode restoreAll];
    }];
    [center addObserverForName:NSApplicationWillTerminateNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        [FinderiumDualMode restoreAll];
    }];
    [center addObserverForName:NSApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        for (NSWindow *window in NSApp.windows) FIAttachTabStrip(window);
    }];

    for (NSWindow *window in NSApp.windows) FIAttachTabStrip(window);
}

__attribute__((constructor)) static void FIFinderiumEntry(void) {
    if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"Finder"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            FIInstall();
        }
    });
}
