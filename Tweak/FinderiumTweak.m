#import "FinderiumTweak.h"
#import <ApplicationServices/ApplicationServices.h>
#import <objc/runtime.h>

#ifdef FINDERIUM_CHROME_TESTING
NSString *const FIFinderiumPreferencesSuite = @"com.finderium.chrome-tests";
NSString *const FIStatusPath = @"/tmp/finderium-chrome-tests.status";
#else
NSString *const FIFinderiumPreferencesSuite = @"com.finderium.shared";
NSString *const FIStatusPath = @"/tmp/finderium.status";
#endif

#pragma mark - Preferences

BOOL FIFlag(NSString *key, BOOL fallback) {
    if (![key isEqualToString:@"serviceEnabled"] && !FIFlag(@"serviceEnabled", YES)) return NO;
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

/// Keep the original window configuration so disabling tabs restores Finder.
@interface FinderiumWindowChrome : NSObject
@property (nonatomic, strong) FinderiumTabStrip *strip;
@property (nonatomic, strong) NSTitlebarAccessoryViewController *accessory;
@property (nonatomic) NSWindowToolbarStyle originalToolbarStyle;
@property (nonatomic) NSWindowTitleVisibility originalTitleVisibility;
@property (nonatomic, strong) NSMapTable<NSSplitViewItem *, NSNumber *> *sidebarLayouts;
@property (nonatomic, strong) NSMapTable<NSView *, NSValue *> *sidebarInsets;
@property (nonatomic, weak) NSToolbarItem *insertedFlexibleSpace;
@property (nonatomic) BOOL attached;
@property (nonatomic) BOOL updating;
@property (nonatomic, strong) NSMapTable<NSTitlebarAccessoryViewController *, NSNumber *> *nativeAccessories;
@end
@implementation FinderiumWindowChrome
@end

static NSMapTable<NSWindow *, FinderiumWindowChrome *> *FIWindowChromes(void) {
    static NSMapTable *windows;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ windows = [NSMapTable weakToStrongObjectsMapTable]; });
    return windows;
}

int FIHiddenTabBarCount = 0;

static NSMenuItem *FIFindItemForKey(NSMenu *menu, NSString *key) {
    [menu update];
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isHidden) continue;
        NSString *equivalent = item.keyEquivalent.lowercaseString;
        if (equivalent.length > 0 && [equivalent isEqualToString:key.lowercaseString]) {
            NSEventModifierFlags mask = item.keyEquivalentModifierMask;
            NSEventModifierFlags modifiers = NSEventModifierFlagCommand | NSEventModifierFlagOption |
                NSEventModifierFlagControl | NSEventModifierFlagShift;
            if ((mask & modifiers) == NSEventModifierFlagCommand && item.isEnabled) return item;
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

static void FIGroupCreatedTab(NSWindow *host, NSSet<NSWindow *> *before, NSUInteger attempt) {
    NSMutableArray<NSWindow *> *created = [NSMutableArray array];
    for (NSWindow *candidate in NSApp.windows) {
        if (![before containsObject:candidate] && FIIsFolderWindow(candidate)) [created addObject:candidate];
    }
    if (created.count == 1 && [NSApp.windows containsObject:host]) {
        NSWindow *tab = created.firstObject;
        // Configure the new window before joining. Finder may instantiate it as
        // a separate unified window even when its New Tab command was invoked.
        FIAttachTabStrip(tab);
        NSWindowTabGroup *group = host.tabGroup;
        if (![group.windows containsObject:tab]) {
            NSUInteger index = [group.windows indexOfObjectIdenticalTo:host];
            if (index == NSNotFound) return;
            [group insertWindow:tab atIndex:index + 1];
        }
        group.selectedWindow = tab;
        [tab makeKeyAndOrderFront:nil];
        FIAttachTabStrip(tab);
        return;
    }
    // Never merge an unrelated pre-existing window, or guess among several
    // windows created concurrently. Allow asynchronous Finder creation to finish.
    if (created.count == 0 && attempt < 10) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            FIGroupCreatedTab(host, before, attempt + 1);
        });
    }
}

BOOL FIOpenNewTab(NSWindow *window) {
    if (!FIIsFolderWindow(window) || window.attachedSheet || !FIFlag(@"tabsEnabled", YES)) return NO;
    [window makeKeyAndOrderFront:nil];
    NSSet<NSWindow *> *before = [NSSet setWithArray:NSApp.windows];
    if (!FIPerformMenuItemKey(@"t")) return NO;
    FIGroupCreatedTab(window, before, 0);
    return YES;
}

/// Only read the frame hierarchy for diagnostics; never move AppKit's views.
NSString *FIWindowLayoutReport(NSWindow *window) {
    FinderiumWindowChrome *chrome = [FIWindowChromes() objectForKey:window];
    if (!chrome) return @"native";
    NSRect rect = [chrome.strip convertRect:chrome.strip.bounds toView:nil];
    return [NSString stringWithFormat:@"window=%ld groupTabs=%lu sidebars=%lu toolbarStyle=%ld fullSize=%d strip=%@ content=%@ contentLayout=%@ items=%@",
        (long)window.windowNumber, (unsigned long)window.tabGroup.windows.count,
        (unsigned long)chrome.sidebarLayouts.count,
        (long)window.toolbarStyle, (window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0,
        NSStringFromRect(rect), NSStringFromRect(window.contentView.frame), NSStringFromRect(window.contentLayoutRect),
        [window.toolbar.itemIdentifiers componentsJoinedByString:@","]];
}

void FIHideNativeTabBar(NSWindow *window) {
    if (!FIFlag(@"tabsEnabled", YES) || !FIFlag(@"hideNativeTabBar", YES)) return;
    FinderiumWindowChrome *chrome = [FIWindowChromes() objectForKey:window];
    if (!chrome.attached) return;
    FIHiddenTabBarCount = 0;
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers) {
        if (accessory == chrome.accessory || accessory.layoutAttribute != NSLayoutAttributeBottom) continue;
        NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:accessory.view];
        BOOL containsNativeTabs = NO;
        while (views.count) {
            NSView *view = views.lastObject;
            [views removeLastObject];
            if ([NSStringFromClass(view.class).lowercaseString containsString:@"tabbar"]) {
                containsNativeTabs = YES;
                break;
            }
            [views addObjectsFromArray:view.subviews];
        }
        if (!containsNativeTabs) continue;
        if (![chrome.nativeAccessories objectForKey:accessory]) {
            [chrome.nativeAccessories setObject:@(accessory.isHidden) forKey:accessory];
        }
        // AppKit requires its native bar when there are multiple tabs. The public
        // accessory API collapses that row without removing it or changing its views.
        accessory.hidden = YES;
        FIHiddenTabBarCount++;
    }
}

static void FIRestoreNativeAccessories(FinderiumWindowChrome *chrome) {
    for (NSTitlebarAccessoryViewController *accessory in chrome.nativeAccessories) {
        accessory.hidden = [[chrome.nativeAccessories objectForKey:accessory] boolValue];
    }
    [chrome.nativeAccessories removeAllObjects];
}

void FIAttachTabStrip(NSWindow *window) {
    if (!FIIsFolderWindow(window)) return;
    if ([FinderiumDualMode isBorrowedWindow:window]) return;
    FinderiumWindowChrome *chrome = [FIWindowChromes() objectForKey:window];
    if (chrome.updating) return;
    NSRect originalFrame = window.frame;
    if (!FIFlag(@"tabsEnabled", YES)) {
        if (!chrome.attached) return;
        chrome.updating = YES;
        NSUInteger index = [window.titlebarAccessoryViewControllers indexOfObjectIdenticalTo:chrome.accessory];
        if (index != NSNotFound) [window removeTitlebarAccessoryViewControllerAtIndex:index];
        window.toolbarStyle = chrome.originalToolbarStyle;
        window.titleVisibility = chrome.originalTitleVisibility;
        for (NSSplitViewItem *item in chrome.sidebarLayouts) {
            item.allowsFullHeightLayout = [[chrome.sidebarLayouts objectForKey:item] boolValue];
        }
        [chrome.sidebarLayouts removeAllObjects];
        for (NSView *view in chrome.sidebarInsets) {
            NSEdgeInsets insets;
            [[chrome.sidebarInsets objectForKey:view] getValue:&insets size:sizeof(insets)];
            view.additionalSafeAreaInsets = insets;
        }
        [chrome.sidebarInsets removeAllObjects];
        NSUInteger spaceIndex = [window.toolbar.items indexOfObjectIdenticalTo:chrome.insertedFlexibleSpace];
        if (spaceIndex != NSNotFound) [window.toolbar removeItemAtIndex:spaceIndex];
        chrome.insertedFlexibleSpace = nil;
        chrome.attached = NO;
        FIRestoreNativeAccessories(chrome);
        if (!NSEqualRects(window.frame, originalFrame)) [window setFrame:originalFrame display:NO];
        chrome.updating = NO;
        return;
    }
    if (!chrome) {
        chrome = [FinderiumWindowChrome new];
        chrome.nativeAccessories = [NSMapTable weakToStrongObjectsMapTable];
        chrome.sidebarLayouts = [NSMapTable weakToStrongObjectsMapTable];
        chrome.sidebarInsets = [NSMapTable weakToStrongObjectsMapTable];
        [FIWindowChromes() setObject:chrome forKey:window];
        chrome.strip = [[FinderiumTabStrip alloc] initWithHostWindow:window];
        chrome.accessory = [NSTitlebarAccessoryViewController new];
        chrome.accessory.view = chrome.strip;
        // Expanded puts this accessory in the title row ABOVE the native toolbar.
        chrome.accessory.layoutAttribute = NSLayoutAttributeRight;
    }
    chrome.updating = YES;
    if (!chrome.attached) {
        chrome.originalToolbarStyle = window.toolbarStyle;
        chrome.originalTitleVisibility = window.titleVisibility;
        window.toolbarStyle = NSWindowToolbarStyleExpanded;
        window.titleVisibility = NSWindowTitleHidden;
        [window addTitlebarAccessoryViewController:chrome.accessory];
        chrome.attached = YES;
    }
    // Finder may reset its window configuration after tab changes.
    if (window.toolbarStyle != NSWindowToolbarStyleExpanded) window.toolbarStyle = NSWindowToolbarStyleExpanded;
    if (window.titleVisibility != NSWindowTitleHidden) window.titleVisibility = NSWindowTitleHidden;
    // Never change styleMask on a live tab. Rebuilding its frame can detach it
    // from the native tab group. Control only the sidebar's documented layout.
    NSMutableArray<NSViewController *> *controllers = [NSMutableArray array];
    if (window.contentViewController) [controllers addObject:window.contentViewController];
    // Finder can own its content controllers outside NSWindow's controller
    // property. Discover those via public responder/delegate relationships too.
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    if (window.contentView) [views addObject:window.contentView];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view.nextResponder isKindOfClass:NSViewController.class]) {
            [controllers addObject:(NSViewController *)view.nextResponder];
        }
        if ([view isKindOfClass:NSSplitView.class]) {
            id delegate = ((NSSplitView *)view).delegate;
            if ([delegate isKindOfClass:NSViewController.class]) [controllers addObject:delegate];
        }
        [views addObjectsFromArray:view.subviews];
    }
    NSHashTable<NSViewController *> *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    while (controllers.count) {
        NSViewController *controller = controllers.lastObject;
        [controllers removeLastObject];
        if ([visited containsObject:controller]) continue;
        [visited addObject:controller];
        if ([controller isKindOfClass:NSSplitViewController.class]) {
            for (NSSplitViewItem *item in ((NSSplitViewController *)controller).splitViewItems) {
                if (item.behavior != NSSplitViewItemBehaviorSidebar) continue;
                if (![chrome.sidebarLayouts objectForKey:item]) {
                    [chrome.sidebarLayouts setObject:@(item.allowsFullHeightLayout) forKey:item];
                }
                item.allowsFullHeightLayout = NO;
                NSView *view = item.viewController.view;
                if (![chrome.sidebarInsets objectForKey:view]) {
                    NSEdgeInsets insets = view.additionalSafeAreaInsets;
                    [chrome.sidebarInsets setObject:[NSValue valueWithBytes:&insets objCType:@encode(NSEdgeInsets)] forKey:view];
                }
            }
        }
        [controllers addObjectsFromArray:controller.childViewControllers];
    }
    // Expanded toolbars do not supply Finder's implicit spacing around the
    // inline title. Add an AppKit spacer so view/share/search stay on the right.
    NSArray<NSToolbarItem *> *items = window.toolbar.items;
    if (!chrome.insertedFlexibleSpace && items.count > 1) {
        NSUInteger back = NSNotFound;
        BOOL hasSpace = NO;
        for (NSUInteger i = 0; i < items.count; i++) {
            if ([items[i].itemIdentifier isEqualToString:@"com.apple.finder.BACK"]) back = i;
            if ([items[i].itemIdentifier isEqualToString:NSToolbarFlexibleSpaceItemIdentifier]) hasSpace = YES;
        }
        if (back != NSNotFound && !hasSpace) {
            BOOL autosaves = window.toolbar.autosavesConfiguration;
            window.toolbar.autosavesConfiguration = NO;
            [window.toolbar insertItemWithItemIdentifier:NSToolbarFlexibleSpaceItemIdentifier atIndex:back + 1];
            chrome.insertedFlexibleSpace = window.toolbar.items[back + 1];
            window.toolbar.autosavesConfiguration = autosaves;
        }
    }

    CGFloat leading = 12.0;
    for (NSNumber *type in @[@(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton)]) {
        NSButton *button = [window standardWindowButton:type.integerValue];
        if (!button || button.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [button convertRect:button.bounds toView:nil];
        leading = MAX(leading, NSMaxX(rect) + 14.0);
    }
    // Keep every tab, including its left shoulder, over the file area rather
    // than over the sidebar. Measure in window coordinates so resizing the
    // sidebar or hiding it does not depend on a fixed pixel offset.
    for (NSSplitViewItem *item in chrome.sidebarLayouts) {
        NSView *sidebar = item.viewController.view;
        if (item.isCollapsed || sidebar.window != window || sidebar.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [sidebar convertRect:sidebar.bounds toView:nil];
        if (NSWidth(rect) <= 0 || NSHeight(rect) <= 0) continue;
        // A sidebar in the right half of Dual Mode must not shift the whole row.
        if (NSMinX(rect) > NSMinX(window.contentLayoutRect) + 1.0) continue;
        leading = MAX(leading, NSMaxX(rect));
    }
    // AppKit observes accessory width and lays it out; no private frame changes.
    CGFloat width = MAX(0.0, NSWidth(window.frame) - leading - 10.0);
    [chrome.strip setFrameSize:NSMakeSize(width, NSHeight(chrome.strip.frame))];
    if (!FIFlag(@"hideNativeTabBar", YES)) FIRestoreNativeAccessories(chrome);
    FIHideNativeTabBar(window);
    // Changing toolbar style can resize an AppKit window
    // to preserve its old content size. Keep the user's outer window unchanged.
    if (!NSEqualRects(window.frame, originalFrame)) [window setFrame:originalFrame display:NO];
    [window.contentView layoutSubtreeIfNeeded];
    for (NSView *view in chrome.sidebarInsets) {
        if (view.window != window) continue;
        NSEdgeInsets original;
        [[chrome.sidebarInsets objectForKey:view] getValue:&original size:sizeof(original)];
        NSEdgeInsets insets = view.additionalSafeAreaInsets;
        NSRect safe = [view convertRect:view.safeAreaRect toView:nil];
        CGFloat baseline = NSMaxY(safe) + insets.top - original.top;
        insets.top = original.top + MAX(0, baseline - NSMaxY(window.contentLayoutRect));
        view.additionalSafeAreaInsets = insets;
    }
    [chrome.strip refresh];
    chrome.updating = NO;
}

#pragma mark - Keyboard

typedef NS_ENUM(NSInteger, FIAction) {
    FIActionNone = 0,
    FIActionNewTab,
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
        if ([key isEqualToString:@"t"]) return FIActionNewTab;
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

NSString *FIShortcutKeyForEvent(NSEvent *event) {
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if ([key isEqualToString:@"\t"]) return @"tab";
    // Russian and other non-Latin layouts do not necessarily expose the Latin
    // command character here. Keep Latin layouts (including Dvorak) semantic;
    // use ANSI positions only for non-Latin command characters we support.
    if ((event.modifierFlags & NSEventModifierFlagCommand) && key.length == 1 && [key characterAtIndex:0] > 127) {
        switch (event.keyCode) {
            case 32: return @"u";
            case 17: return @"t";
            case 7: return @"x";
            case 8: return @"c";
            case 9: return @"v";
            default: break;
        }
    }
    return key ?: @"";
}

static NSEvent *FIDispatchKey(NSEvent *event, NSWindow *window) {
    if (!FIFlag(@"serviceEnabled", YES)) return event;
    NSString *key = FIShortcutKeyForEvent(event);
    if (key.length == 0) return event;

    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSInteger index = -1;
    FIAction action = FIActionForKey(key, flags, &index);
    if (action == FIActionNone) return event;
    if (!FIIsFolderWindow(window) || FIIsEditing(window)) return event;
    if (window.attachedSheet) return event;

    switch (action) {
        case FIActionNewTab:
            return FIOpenNewTab(window) ? nil : event;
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
            if (!FIFlag(@"cutPasteEnabled", YES) || !FIIntentValid()) return event;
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

static void FIWriteServiceStatus(void) {
    NSWindow *window = FIActiveFolderWindow();
    NSString *status = [NSString stringWithFormat:@"pid=%d version=1.12 service=%d tabs=%lu dual=%d\nlayout: %@\ndualLayout: %@\n",
        getpid(), FIFlag(@"serviceEnabled", YES),
        (unsigned long)(window ? FITabWindows(window).count : 0),
        window ? [FinderiumDualMode isDualForWindow:window] : NO,
        window ? FIWindowLayoutReport(window) : @"no folder window",
        window ? [FinderiumDualMode layoutReportForWindow:window] : @"single"];
    [status writeToFile:FIStatusPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

void FIApplyPreferences(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
    if (!FIFlag(@"dualModeEnabled", YES) || !FIFlag(@"tabsEnabled", YES)) [FinderiumDualMode restoreAll];
    if (!FIFlag(@"cutPasteEnabled", YES)) FIClearIntent();
    for (NSWindow *window in NSApp.windows) FIAttachTabStrip(window);
    FIWriteServiceStatus();
}

#pragma mark - Install

static void FIInstall(void) {
    NSInteger pid = getpid();
    NSLog(@"[Finderium] injected into Finder pid=%ld", (long)pid);

    FISwizzle([NSWindow class], @selector(orderFront:), @selector(fi_orderFront:));
    FISwizzle([NSWindow class], @selector(makeKeyAndOrderFront:), @selector(fi_makeKeyAndOrderFront:));

    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                          handler:^NSEvent *(NSEvent *event) {
        return FIDispatchKey(event, event.window ?: FIActiveFolderWindow());
    }];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:NSSplitViewDidResizeSubviewsNotification object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:NSView.class]) FIAttachTabStrip(((NSView *)note.object).window);
        }];
    for (NSNotificationName name in @[NSWindowDidResizeNotification, NSWindowDidBecomeKeyNotification,
                                     NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification]) {
        [center addObserverForName:name object:nil queue:[NSOperationQueue mainQueue]
                       usingBlock:^(NSNotification *note) { FIAttachTabStrip(note.object); }];
    }
    [[NSDistributedNotificationCenter defaultCenter] addObserverForName:@"com.finderium.preferencesChanged"
        object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            FIApplyPreferences();
        }];
    [center addObserverForName:NSWindowWillCloseNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        NSWindow *window = note.object;
        if (!FIIsFolderWindow(window)) return;
        FIRememberClosedURL(window);
        [FinderiumDualMode restoreForClosingWindow:window];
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

    FIApplyPreferences();
    NSTimer *heartbeat = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        FIWriteServiceStatus();
    }];
    [[NSRunLoop mainRunLoop] addTimer:heartbeat forMode:NSRunLoopCommonModes];
}

__attribute__((constructor)) static void FIFinderiumEntry(void) {
    if (![[[NSProcessInfo processInfo] processName] isEqualToString:@"Finder"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            FIInstall();
        }
    });
}
