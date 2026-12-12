#import "FinderiumTweak.h"

static void Settle(void);

// Exercise the actual AppKit integration without injecting into Finder or
// changing user preferences. The test binary uses a separate preference suite.
@interface FITestBrowserWindow : NSWindow
@end
@implementation FITestBrowserWindow
@end

@interface FITestWindowController : NSWindowController
@property (nonatomic) NSUInteger factoryCalls;
@end
@implementation FITestWindowController
- (void)newWindowForTab:(id)sender { self.factoryCalls++; }
@end

@interface FITestTabCommands : NSObject
@property (nonatomic, weak) NSWindow *host;
@property (nonatomic, strong) NSWindow *createdWindow;
@property (nonatomic) NSUInteger calls;
@end
@implementation FITestTabCommands
- (void)nativeNewTab:(id)sender {
    NSAssert([sender isKindOfClass:NSMenuItem.class], @"Use the native menu item as sender");
    self.calls++;
    self.createdWindow = [[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(0,0,520,400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    self.createdWindow.releasedWhenClosed = NO;
    self.createdWindow.toolbarStyle = NSWindowToolbarStyleUnified;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"test.created-tab"];
    toolbar.delegate = self.host.toolbar.delegate;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    self.createdWindow.toolbar = toolbar;
    // Reproduce Finder returning an independent window for New Tab. Finderium
    // must join only this newly created window to the originating tab group.
    [self.createdWindow makeKeyAndOrderFront:nil];
}
- (void)wrongCommand:(id)sender {
    @throw [NSException exceptionWithName:@"WrongCommand" reason:@"Plus invoked ⌥⌘T" userInfo:nil];
}
@end

@interface FITestToolbar : NSObject <NSToolbarDelegate>
@end
@implementation FITestToolbar
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return @[@"com.apple.finder.BACK", @"folder", @"views", @"search"];
}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarAllowedItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)flag {
    if ([identifier isEqual:@"search"]) return [[NSSearchToolbarItem alloc] initWithItemIdentifier:identifier];
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    if ([identifier isEqual:@"com.apple.finder.BACK"]) {
        item.view = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:@"Назад"] target:nil action:nil];
    } else if ([identifier isEqual:@"folder"]) {
        item.view = [NSTextField labelWithString:@"Projects · native toolbar"];
    } else {
        item.view = [NSSegmentedControl segmentedControlWithLabels:@[@"Icons", @"List", @"Columns"]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:nil];
    }
    item.label = identifier;
    return item;
}
@end

static void Check(BOOL condition, NSString *message) {
    if (!condition) @throw [NSException exceptionWithName:@"ChromeTestFailure" reason:message userInfo:nil];
}
static void SetFlag(NSString *key, BOOL value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, value ? kCFBooleanTrue : kCFBooleanFalse,
        (__bridge CFStringRef)FIFinderiumPreferencesSuite);
    CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
}
static void Settle(void) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:0.15];
    while (end.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
}
static NSView *Find(NSView *root, NSString *name) {
    if ([NSStringFromClass(root.class) containsString:name]) return root;
    for (NSView *child in root.subviews) {
        NSView *match = Find(child, name);
        if (match) return match;
    }
    return nil;
}
static FinderiumTabStrip *Strip(NSWindow *window) {
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers) {
        if ([accessory.view isKindOfClass:FinderiumTabStrip.class]) return (FinderiumTabStrip *)accessory.view;
    }
    return nil;
}
static void AddSidebar(NSWindow *window) {
    NSViewController *sidebar = [NSViewController new];
    NSVisualEffectView *material = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,0,200,400)];
    material.material = NSVisualEffectMaterialSidebar;
    material.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    sidebar.view = material;
    NSViewController *content = [NSViewController new];
    content.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,800,400)];
    NSSplitViewController *split = [NSSplitViewController new];
    NSSplitViewItem *item = [NSSplitViewItem sidebarWithViewController:sidebar];
    item.minimumThickness = 160;
    item.maximumThickness = 240;
    item.allowsFullHeightLayout = YES;
    [split addSplitViewItem:item];
    [split addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:content]];
    window.contentViewController = split;
}
static void VerifyGeometry(NSWindow *window) {
    NSRect originalFrame = window.frame;
    FIAttachTabStrip(window);
    Settle();
    Check(NSEqualRects(window.frame, originalFrame), @"Applying chrome resized the user's window");
    FinderiumTabStrip *strip = Strip(window);
    Check(strip != nil, @"Tab strip missing");
    NSRect tabs = [strip convertRect:strip.bounds toView:nil];
    NSView *toolbar = Find(window.contentView.superview, @"NSToolbarView");
    Check(toolbar != nil, @"Native toolbar missing");
    NSRect tools = [toolbar convertRect:toolbar.bounds toView:nil];
    Check(NSHeight(tools) >= 30, @"Test toolbar has no real controls");
    Check(NSMinY(tabs) >= NSMaxY(tools) - 0.5, @"Tabs overlap native toolbar");
    Check((window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0,
        @"Applying chrome changed the window frame style");
    NSSplitViewController *split = (NSSplitViewController *)window.contentViewController;
    if ([split isKindOfClass:NSSplitViewController.class]) {
        NSView *sidebar = split.splitViewItems.firstObject.viewController.view;
        NSRect sidebarRect = [sidebar convertRect:sidebar.safeAreaRect toView:nil];
        Check(NSMaxY(sidebarRect) <= NSMinY(tools) + 0.5, @"Full-height sidebar covers the header");
        if (!split.splitViewItems.firstObject.isCollapsed) {
            NSRect sidebarBounds = [sidebar convertRect:sidebar.bounds toView:nil];
            Check(NSMinX(tabs) >= NSMaxX(sidebarBounds), @"Tabs extend over the sidebar");
        }
    }
    Check(NSMaxX(tabs) <= NSWidth(window.frame) + 0.5, @"Strip extends beyond window");
    NSButton *zoom = [window standardWindowButton:NSWindowZoomButton];
    NSRect traffic = [zoom convertRect:zoom.bounds toView:nil];
    Check(NSMinX(tabs) >= NSMaxX(traffic), @"Tabs overlap traffic lights");
    Check(NSHeight(tabs) >= 28, @"Title row is too short");
    NSView *nativeTabs = Find(window.contentView.superview, @"NSTabBar");
    Check(!nativeTabs || NSIsEmptyRect(nativeTabs.visibleRect) || nativeTabs.isHiddenOrHasHiddenAncestor,
        @"Duplicate native tab row remains visible");
    NSLog(@"geometry OK: tabs=%@ nativeToolbar=%@", NSStringFromRect(tabs), NSStringFromRect(tools));
}
static void Snapshot(NSWindow *window, NSString *name, NSString *output) {
    NSView *root = window.contentView.superview;
    NSRect rect = NSMakeRect(0, NSHeight(root.bounds) - 112, NSWidth(root.bounds), 112);
    NSBitmapImageRep *rep = [root bitmapImageRepForCachingDisplayInRect:rect];
    [root cacheDisplayInRect:rect toBitmapImageRep:rep];
    NSString *path = [output stringByAppendingPathComponent:name];
    Check([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES], @"Snapshot failed");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        NSString *output = argc > 1 ? @(argv[1]) : NSTemporaryDirectory();
        [[NSFileManager defaultManager] createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:NULL];
        SetFlag(@"tabsEnabled", YES);
        SetFlag(@"hideNativeTabBar", YES);
        SetFlag(@"compactTabs", NO);
        NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
        FITestToolbar *delegate = [FITestToolbar new];
        @try {
            for (NSString *title in @[@"Projects", @"Downloads", @"Work", @"Images"]) {
                NSWindow *window = [[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(100, 100, 1000, 400)
                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                        NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                    backing:NSBackingStoreBuffered defer:NO];
                window.releasedWhenClosed = NO;
                window.title = title;
                AddSidebar(window);
                NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:[@"test." stringByAppendingString:title]];
                toolbar.delegate = delegate;
                toolbar.displayMode = NSToolbarDisplayModeIconOnly;
                window.toolbar = toolbar;
                window.toolbarStyle = NSWindowToolbarStyleUnified;
                [windows addObject:window];
            }
            NSWindow *host = windows[0];
            [host makeKeyAndOrderFront:nil];
            [app activateIgnoringOtherApps:YES];
            for (NSUInteger i = 1; i < windows.count; i++) [host.tabGroup addWindow:windows[i]];
            host.tabGroup.selectedWindow = host;
            VerifyGeometry(host);
            Check(host.tabGroup.windows.count == 4, @"Hiding native tab row changed the tab group");
            NSSplitViewController *split = (NSSplitViewController *)host.contentViewController;
            [split.splitView setPosition:230 ofDividerAtIndex:0];
            VerifyGeometry(host);
            NSRect expandedRow = [Strip(host) convertRect:Strip(host).bounds toView:nil];
            split.splitViewItems.firstObject.collapsed = YES;
            VerifyGeometry(host);
            NSRect collapsedRow = [Strip(host) convertRect:Strip(host).bounds toView:nil];
            Check(NSMinX(collapsedRow) < NSMinX(expandedRow), @"Tab row did not follow sidebar collapse");
            split.splitViewItems.firstObject.collapsed = NO;
            VerifyGeometry(host);
            for (NSAppearanceName theme in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
                host.appearance = [NSAppearance appearanceNamed:theme];
                [host makeKeyAndOrderFront:nil];
                Settle();
                Snapshot(host, [theme isEqual:NSAppearanceNameAqua] ? @"chrome-light.png" : @"chrome-dark.png", output);
            }
            // Native group changes must be reflected by the strip.
            host.tabGroup.selectedWindow = windows[2];
            VerifyGeometry(windows[2]);
            host.tabGroup.selectedWindow = host;
            NSRect small = host.frame; small.size.width = 520;
            [host setFrame:small display:YES];
            VerifyGeometry(host);
            FinderiumTabStrip *strip = Strip(host);
            NSView *plus = [strip valueForKey:@"plusButton"];
            Check(NSMaxX(plus.frame) <= NSWidth(strip.bounds), @"Plus button clipped after resize");
            NSArray *tabs = [strip valueForKey:@"tabs"];
            Check(tabs.count == 4, @"Tab count out of sync");
            for (NSView *tab in tabs) Check(NSWidth(tab.frame) >= 112, @"Tabs became unusably small");
            Snapshot(host, @"chrome-narrow.png", output);

            // Pressing a custom tab must select the corresponding native window.
            Check([tabs[1] accessibilityPerformPress], @"Custom tab press was rejected");
            Check(host.tabGroup.selectedWindow == windows[1], @"Custom tab selected the wrong native window");
            host.tabGroup.selectedWindow = host;
            FIAttachTabStrip(host);

            // The + button must dispatch the exact ⌘T menu item, never Finder's
            // generic window factory, and add the resulting window to this group.
            FITestWindowController *controller = [[FITestWindowController alloc] initWithWindow:host];
            FITestTabCommands *commands = [FITestTabCommands new];
            commands.host = host;
            NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Test"];
            NSMenuItem *file = [[NSMenuItem alloc] initWithTitle:@"File" action:nil keyEquivalent:@""];
            NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
            fileMenu.autoenablesItems = NO;
            NSMenuItem *wrong = [[NSMenuItem alloc] initWithTitle:@"Toolbar" action:@selector(wrongCommand:) keyEquivalent:@"t"];
            wrong.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
            wrong.target = commands;
            [fileMenu addItem:wrong];
            NSMenuItem *newTab = [[NSMenuItem alloc] initWithTitle:@"New Tab" action:@selector(nativeNewTab:) keyEquivalent:@"t"];
            newTab.keyEquivalentModifierMask = NSEventModifierFlagCommand;
            newTab.target = commands;
            [fileMenu addItem:newTab];
            file.submenu = fileMenu;
            [mainMenu addItem:file];
            NSApp.mainMenu = mainMenu;
            [(NSButton *)plus performClick:nil];
            Check(commands.calls == 1, @"Plus did not invoke the native New Tab menu action");
            Check(controller.factoryCalls == 0, @"Plus called the generic window factory");
            Check(host.tabGroup.windows.count == 5 && [host.tabGroup.windows containsObject:commands.createdWindow],
                @"New tab was not in the host tab group");
            // Regression: a new Finder tab initially uses a full-size unified
            // frame. Applying chrome AFTER it joins the group must not detach it.
            for (NSUInteger pass = 0; pass < 3; pass++) {
                for (NSWindow *window in [host.tabGroup.windows copy]) FIAttachTabStrip(window);
                Settle();
                Check(host.tabGroup.windows.count == 5 && commands.createdWindow.tabGroup == host.tabGroup,
                    @"Chrome refresh detached the newly created tab");
            }
            host.tabGroup.selectedWindow = host;
            [host.tabGroup removeWindow:commands.createdWindow];
            [commands.createdWindow orderOut:nil];
            newTab.enabled = NO;
            [(NSButton *)plus performClick:nil];
            Check(commands.calls == 1 && controller.factoryCalls == 0, @"Disabled New Tab command created a window");
            NSApp.mainMenu = nil;

            // More tabs overflow horizontally; the new-tab button stays reachable.
            NSMutableArray<NSWindow *> *overflow = [NSMutableArray array];
            for (NSUInteger i = 0; i < 16; i++) {
                NSWindow *extra = [[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(0,0,520,400)
                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                    backing:NSBackingStoreBuffered defer:NO];
                extra.releasedWhenClosed = NO;
                extra.title = [NSString stringWithFormat:@"Folder %lu", (unsigned long)i];
                [overflow addObject:extra];
                [host.tabGroup addWindow:extra];
            }
            host.tabGroup.selectedWindow = host;
            VerifyGeometry(host);
            tabs = [strip valueForKey:@"tabs"];
            Check(tabs.count == 20, @"Overflow tabs missing");
            Check(NSMaxX(plus.frame) <= NSWidth(strip.bounds), @"Plus button inaccessible with 20 tabs");
            NSScrollView *scroll = [strip valueForKey:@"scrollView"];
            [scroll.documentView scrollRectToVisible:((NSView *)tabs.lastObject).frame];
            Check(NSMaxX(scroll.documentVisibleRect) >= NSMaxX(((NSView *)tabs.lastObject).frame) - 1,
                @"Last overflow tab cannot be reached");
            for (NSWindow *extra in overflow) { [host.tabGroup removeWindow:extra]; [extra orderOut:nil]; }
            VerifyGeometry(host);

            // Show-native-bar preference restores its row and can hide it again.
            SetFlag(@"hideNativeTabBar", NO);
            FIAttachTabStrip(host);
            Settle();
            NSView *nativeTabs = Find(host.contentView.superview, @"NSTabBar");
            Check(nativeTabs && !nativeTabs.isHiddenOrHasHiddenAncestor, @"Native tab row was not restored");
            SetFlag(@"hideNativeTabBar", YES);
            VerifyGeometry(host);

            // Disabling restores exactly the original style and title visibility,
            // and leaves other titlebar accessories alone.
            NSTitlebarAccessoryViewController *other = [NSTitlebarAccessoryViewController new];
            other.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,20,20)];
            other.layoutAttribute = NSLayoutAttributeBottom;
            [host addTitlebarAccessoryViewController:other];
            SetFlag(@"tabsEnabled", NO);
            for (NSWindow *window in windows) FIAttachTabStrip(window);
            Check(Strip(host) == nil, @"Strip was not removed");
            Check(host.toolbarStyle == NSWindowToolbarStyleUnified, @"Original toolbar style was not restored");
            Check(host.titleVisibility == NSWindowTitleVisible, @"Original title visibility was not restored");
            Check(![host.toolbar.itemIdentifiers containsObject:NSToolbarFlexibleSpaceItemIdentifier],
                @"Disabling chrome left its toolbar spacer behind");
            Check((host.styleMask & NSWindowStyleMaskFullSizeContentView) != 0,
                @"Original full-size sidebar layout was not restored");
            Check([host.titlebarAccessoryViewControllers containsObject:other], @"Another accessory was removed");
            nativeTabs = Find(host.contentView.superview, @"NSTabBar");
            Check(nativeTabs && !NSIsEmptyRect(nativeTabs.visibleRect), @"Disabling tabs left the native bar collapsed");
            SetFlag(@"tabsEnabled", YES);
            FIAttachTabStrip(host);
            Check(Strip(host) != nil, @"Re-enabling tabs failed");
            NSLog(@"PASS: header/sidebar separation, native New Tab action, themes, tab selection, resize, overflow, disable and re-enable");
        } @catch (NSException *exception) {
            NSLog(@"FAIL: %@", exception.reason);
            return 1;
        } @finally {
            SetFlag(@"tabsEnabled", NO);
            for (NSWindow *window in windows) { FIAttachTabStrip(window); [window orderOut:nil]; }
            [NSUserDefaults.standardUserDefaults removePersistentDomainForName:FIFinderiumPreferencesSuite];
            [[NSFileManager defaultManager] removeItemAtPath:FIStatusPath error:NULL];
        }
    }
    return 0;
}
