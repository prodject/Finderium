#import "FinderiumTweak.h"

static void Settle(void);
static void AddSidebar(NSWindow *window);

// Exercise the actual AppKit integration without injecting into Finder or
// changing user preferences. The test binary uses a separate preference suite.
static BOOL FIRefreshingChrome;
static void FIRefreshChromeForTest(NSWindow *window) {
    FIRefreshingChrome = YES;
    @try { FIAttachTabStrip(window); }
    @finally { FIRefreshingChrome = NO; }
}
#define FIAttachTabStrip(window) FIRefreshChromeForTest(window)

// Finder uses one toolbar family for both existing and newly created windows.
// A layout refresh must never change its persistence policy after initialization.
@interface FISharedToolbar : NSToolbar
@property NSUInteger persistenceWrites;
@end
@implementation FISharedToolbar
- (void)setAutosavesConfiguration:(BOOL)value {
    NSAssert(!FIRefreshingChrome, @"Live toolbar persistence was changed during chrome refresh");
    [super setAutosavesConfiguration:value];
    self.persistenceWrites++;
}
@end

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
    AddSidebar(self.createdWindow);
    NSToolbar *toolbar = [[FISharedToolbar alloc] initWithIdentifier:@"FinderiumRegression.SharedBrowser"];
    toolbar.autosavesConfiguration = YES;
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
    return @[@"com.apple.finder.BACK", NSToolbarSpaceItemIdentifier, @"folder", NSToolbarSpaceItemIdentifier, @"views", NSToolbarSpaceItemIdentifier, @"search"];
}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarAllowedItemIdentifiers:toolbar];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)flag {
    if ([identifier isEqual:@"search"]) return [[NSSearchToolbarItem alloc] initWithItemIdentifier:identifier];
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    if ([identifier isEqual:@"com.apple.finder.BACK"]) {
        item.navigational = YES;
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
        FinderiumTabStrip *strip = (FinderiumTabStrip *)Find(accessory.view, @"FinderiumTabStrip");
        if (strip) return strip;
    }
    return nil;
}
// Finder can expose a newly created/orphaned row before it has a color.
@interface FITestTransientRow : NSTableRowView
@end
@implementation FITestTransientRow
- (NSColor *)backgroundColor { return nil; }
@end

// Populate the table: an empty table cannot expose per-row opaque fills.
@interface FITestNSTableView : NSTableView <NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation FITestNSTableView
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return 7; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSTextField labelWithString:[NSString stringWithFormat:@"File %ld.txt", (long)row + 1]];
}
- (NSTableRowView *)tableView:(NSTableView *)table rowViewForRow:(NSInteger)row {
    NSTableRowView *view = row == 3 ? [FITestTransientRow new] : [NSTableRowView new];
    view.backgroundColor = NSColor.controlBackgroundColor;
    return view;
}
@end

static void AddSidebar(NSWindow *window) {
    NSViewController *sidebar = [NSViewController new];
    NSVisualEffectView *material = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,0,200,400)];
    material.material = NSVisualEffectMaterialSidebar;
    material.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    sidebar.view = material;
    NSViewController *content = [NSViewController new];
    content.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,800,400)];
    NSScrollView *files = [[NSScrollView alloc] initWithFrame:content.view.bounds];
    files.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    files.drawsBackground = YES;
    FITestNSTableView *table = [[FITestNSTableView alloc] initWithFrame:files.bounds];
    table.delegate = table;
    table.dataSource = table;
    table.usesAlternatingRowBackgroundColors = YES;
    table.backgroundColor = NSColor.controlBackgroundColor;
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"files"]];
    table.headerView = nil;
    files.documentView = table;
    [table reloadData];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [content.view addSubview:files];
    NSTextField *sidebarTitle = [NSTextField labelWithString:@"Favorites · Projects"];
    sidebarTitle.identifier = @"sidebarFirstItem";
    sidebarTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [material addSubview:sidebarTitle];
    [NSLayoutConstraint activateConstraints:@[
        [sidebarTitle.leadingAnchor constraintEqualToAnchor:material.leadingAnchor constant:16],
        [sidebarTitle.topAnchor constraintEqualToAnchor:material.safeAreaLayoutGuide.topAnchor constant:-8],
        [sidebarTitle.widthAnchor constraintEqualToConstant:180],
        [sidebarTitle.heightAnchor constraintEqualToConstant:22]
    ]];
    NSTableRowView *nativeSidebarRow = [[NSTableRowView alloc] initWithFrame:NSMakeRect(12,100,170,22)];
    nativeSidebarRow.backgroundColor = NSColor.controlBackgroundColor;
    nativeSidebarRow.selected = YES;
    [material addSubview:nativeSidebarRow];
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
    CGFloat nativeTopGap = -1;
    if (!Strip(window)) {
        Settle();
        NSSplitViewController *nativeSplit = (NSSplitViewController *)window.contentViewController;
        NSView *nativeSidebar = nativeSplit.splitViewItems.firstObject.viewController.view;
        NSView *firstItem = Find(nativeSidebar, @"NSTextField");
        NSRect itemFrame = [firstItem convertRect:firstItem.bounds toView:nil];
        nativeTopGap = NSHeight(window.contentView.superview.bounds) - NSMaxY(itemFrame);
    }
    NSUInteger persistenceWrites = [(FISharedToolbar *)window.toolbar persistenceWrites];
    FIAttachTabStrip(window);
    Settle();
    Check([(FISharedToolbar *)window.toolbar persistenceWrites] == persistenceWrites, @"Deferred alignment changed toolbar persistence");
    NSUInteger spaces = 0;
    for (NSString *identifier in window.toolbar.itemIdentifiers) if ([identifier isEqualToString:NSToolbarFlexibleSpaceItemIdentifier]) spaces++;
    Check(spaces == 1, @"Expected exactly one native flexible space");
    for (NSToolbarItem *item in window.toolbar.visibleItems) {
        if ([item.itemIdentifier isEqualToString:@"search"] && item.view.window == window && NSWidth(window.frame) >= 900) {
            NSRect search = [item.view convertRect:item.view.bounds toView:nil];
            Check(NSMaxX(search) >= NSWidth(window.frame) - 40, @"Search is not aligned with the right edge");
        }
    }
    Check(NSEqualRects(window.frame, originalFrame), @"Applying chrome resized the user's window");
    FinderiumTabStrip *strip = Strip(window);
    Check(strip != nil, @"Tab strip missing");
    NSRect tabs = [strip convertRect:strip.bounds toView:nil];
    NSView *toolbar = Find(window.contentView.superview, @"NSToolbarView");
    Check(toolbar != nil, @"Native toolbar missing");
    NSRect tools = [toolbar convertRect:toolbar.bounds toView:nil];
    Check(NSHeight(tools) >= 30, @"Test toolbar has no real controls");
    NSView *surface = Find(toolbar, @"FinderiumToolbarBackdrop");
    Check(surface != nil && surface.superview == toolbar, @"Dedicated toolbar surface is missing");
    Check([surface hitTest:NSMakePoint(10,10)] == nil, @"Toolbar decoration intercepts control clicks");
    Check([[surface valueForKeyPath:@"layer.cornerRadius"] doubleValue] == 0, @"Toolbar backdrop still has rounded corners");
    Check(window.titlebarSeparatorStyle == NSTitlebarSeparatorStyleNone, @"Full-width titlebar separator remains visible");
    NSView *tabSurface = Find(strip, @"FinderiumTabBackdrop");
    Check(tabSurface != nil && [tabSurface hitTest:NSMakePoint(10,10)] == nil, @"Tab backing is missing or intercepts clicks");
    NSView *searchField = Find(toolbar, @"NSSearchField");
    if (NSWidth(window.frame) >= 900) {
        Check(searchField != nil, @"Native search field is missing");
        NSRect search = [searchField convertRect:searchField.bounds toView:nil];
        Check(NSMaxX(search) >= NSWidth(window.frame) - 20, [NSString stringWithFormat:@"Toolbar is centered instead of right-aligned: search=%@ window=%@", NSStringFromRect(search), NSStringFromRect(window.frame)]);
        Check(NSMaxX(search) <= NSWidth(window.frame) - 8, @"Right-aligned toolbar overflows the window edge");
    }
    Check(NSMinY(tabs) >= NSMaxY(tools) - 0.5, [NSString stringWithFormat:@"Tabs overlap toolbar: %@ / %@",NSStringFromRect(tabs),NSStringFromRect(tools)]);
    Check((window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0,
        @"Applying chrome changed the window frame style");
    NSSplitViewController *split = (NSSplitViewController *)window.contentViewController;
    if ([split isKindOfClass:NSSplitViewController.class]) {
        NSView *sidebar = split.splitViewItems.firstObject.viewController.view;
        Check(split.splitViewItems.firstObject.allowsFullHeightLayout, @"Chrome changed native sidebar layout policy");
        Check(sidebar.additionalSafeAreaInsets.top <= 0, @"Chrome added a positive sidebar top inset");
        if (nativeTopGap >= 0) {
            NSView *firstItem = Find(sidebar, @"NSTextField");
            NSRect itemFrame = [firstItem convertRect:firstItem.bounds toView:nil];
            CGFloat topGap = NSHeight(window.contentView.superview.bounds) - NSMaxY(itemFrame);
            Check(fabs(topGap - nativeTopGap) <= .5, [NSString stringWithFormat:@"Enabling tabs added sidebar padding: %.1f -> %.1f", nativeTopGap, topGap]);
        }
        if (!split.splitViewItems.firstObject.isCollapsed) {
            NSRect sidebarBounds = [sidebar convertRect:sidebar.bounds toView:nil];
            Check(fabs(NSMinX(tabs) - NSMaxX(sidebarBounds)) <= .5, @"First tab rail has a gap at the sidebar boundary");
            NSArray *tabViews = [strip valueForKey:@"tabs"];
            if (tabViews.count) {
                NSView *first = tabViews[0];
                NSBezierPath *outline = [first valueForKey:@"tabOutline"];
                Check([outline containsPoint:NSMakePoint(.5, NSHeight(first.bounds)-4)], @"First tab has an inset/curved leading edge");
            }
            NSRect panel = [surface convertRect:surface.bounds toView:nil];
            Check(NSMinX(panel) >= NSMaxX(sidebarBounds) - 0.5, @"Toolbar backdrop extends over the sidebar");
        }
    }
    Check([window.toolbar.delegate isKindOfClass:FITestToolbar.class], @"Chrome replaced the native toolbar delegate");
    Check(![window.toolbar.itemIdentifiers containsObject:@"com.finderium.sidebar-spacing"], @"Chrome inserted a shared custom toolbar item");
    for (NSToolbarItem *item in window.toolbar.items) {
        if ([item.itemIdentifier isEqualToString:@"com.apple.finder.BACK"]) Check(!item.isNavigational, @"Back remains in the sidebar section");
    }
    for (NSToolbarItem *item in window.toolbar.visibleItems) {
        if ([item.itemIdentifier isEqualToString:@"com.apple.finder.BACK"] && item.view.window == window) {
            NSRect back = [item.view convertRect:item.view.bounds toView:nil];
            Check(NSMinY(tabs) - NSMaxY(back) >= 7.5, @"Toolbar controls have no vertical gap below tabs");
            if ([split isKindOfClass:NSSplitViewController.class] && !split.splitViewItems.firstObject.isCollapsed) {
                NSView *sidebar = split.splitViewItems.firstObject.viewController.view;
                NSRect edge = [sidebar convertRect:sidebar.bounds toView:nil];
                Check(NSMinX(back) >= NSMaxX(edge) - 1, [NSString stringWithFormat:@"Back still overlaps the sidebar: back=%@ sidebar=%@ items=%@", NSStringFromRect(back),NSStringFromRect(edge),window.toolbar.itemIdentifiers]);
            }
        }
    }
    if ([split isKindOfClass:NSSplitViewController.class] && !split.splitViewItems.firstObject.isCollapsed) {
        NSView *sidebar = split.splitViewItems.firstObject.viewController.view;
        CGFloat sidebarEdge = NSMaxX([sidebar convertRect:sidebar.bounds toView:nil]);
        for (NSView *child in toolbar.subviews) {
            if (![NSStringFromClass(child.class) isEqual:@"FinderiumDesignSurface"]) continue;
            NSRect tint = [child convertRect:child.bounds toView:nil];
            Check(NSMinX(tint) >= sidebarEdge - .5, @"Themed toolbar background extends into sidebar");
        }
        NSView *titlebar = Find(window.contentView.superview, @"NSTitlebarView");
        for (NSView *child in titlebar.subviews) {
            if (![NSStringFromClass(child.class) isEqual:@"FinderiumDesignSurface"]) continue;
            NSRect tint = [child convertRect:child.bounds toView:nil];
            Check(NSMinY(tint) >= NSMinY(tabs) - .5, @"Titlebar tint spills into tools above sidebar");
        }
    }
    Check(NSMaxX(tabs) <= NSWidth(window.frame) + 0.5, @"Strip extends beyond window");
    NSButton *zoom = [window standardWindowButton:NSWindowZoomButton];
    NSRect traffic = [zoom convertRect:zoom.bounds toView:nil];
    Check(NSMinX(tabs) >= NSMaxX(traffic), @"Tabs overlap traffic lights");
    Check(fabs(NSMidY(tabs) - NSMidY(traffic)) <= 1, @"Traffic lights moved down into the toolbar row");
    Check(NSHeight(tabs) >= 28, @"Title row is too short");
    NSRect frameBounds = [window.contentView.superview convertRect:window.contentView.superview.bounds toView:nil];
    Check(NSMaxY(tabs) <= NSMaxY(frameBounds) + 0.5, [NSString stringWithFormat:@"Tabs clipped above window: tabs=%@ frame=%@ outer=%@ accessory=%@",NSStringFromRect(tabs),NSStringFromRect(frameBounds),NSStringFromRect(window.frame),NSStringFromRect(strip.visibleRect)]);
    NSView *nativeTabs = Find(window.contentView.superview, @"NSTabBar");
    Check(!nativeTabs || NSIsEmptyRect(nativeTabs.visibleRect) || nativeTabs.isHiddenOrHasHiddenAncestor,
        @"Duplicate native tab row remains visible");
    NSLog(@"geometry OK: tabs=%@ nativeToolbar=%@", NSStringFromRect(tabs), NSStringFromRect(tools));
}
static NSColor *SampleBackground(NSWindow *window, NSString *path, NSPoint point) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithData:[NSData dataWithContentsOfFile:path]];
    NSView *root = window.contentView.superview;
    NSInteger x = point.x / NSWidth(root.bounds) * rep.pixelsWide;
    NSInteger y = (1 - point.y / NSHeight(root.bounds)) * rep.pixelsHigh;
    return [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.genericRGBColorSpace];
}
static CGFloat ColorDifference(NSColor *a, NSColor *b) {
    return fabs(a.redComponent-b.redComponent) + fabs(a.greenComponent-b.greenComponent) + fabs(a.blueComponent-b.blueComponent);
}
static void Snapshot(NSWindow *window, NSString *name, NSString *output) {
    // WindowServer capture includes the live Liquid Glass compositor, unlike
    // cacheDisplayInRect, which can return black regions for glass surfaces.
    NSTask *capture = [NSTask new];
    capture.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
    capture.arguments = @[@"-x", @"-o", @"-l", [NSString stringWithFormat:@"%ld",(long)window.windowNumber], [output stringByAppendingPathComponent:name]];
    [capture launchAndReturnError:NULL];
    [capture waitUntilExit];
    if (capture.terminationStatus == 0) return;
    NSView *root = window.contentView.superview;
    NSRect rect = root.bounds;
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
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"NSToolbar Configuration FinderiumRegression.SharedBrowser"];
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
                NSToolbar *toolbar = [[FISharedToolbar alloc] initWithIdentifier:@"FinderiumRegression.SharedBrowser"];
                toolbar.autosavesConfiguration = YES;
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
            NSAppearance *originalAppearance = host.appearance;
            BOOL originalOpaque = host.opaque;
            NSColor *originalWindowBackground = host.backgroundColor;
            NSTableView *fileTable = (NSTableView *)Find(host.contentView, @"NSTableView");
            NSColor *originalFileBackground = fileTable.backgroundColor;
            BOOL originalAlternating = fileTable.usesAlternatingRowBackgroundColors;
            NSIndexSet *originalSelection = [fileTable.selectedRowIndexes copy];
            NSTableRowView *originalRow = [fileTable rowViewAtRow:0 makeIfNecessary:YES];
            NSColor *originalRowBackground = originalRow.backgroundColor;
            NSScrollView *fileScroll = fileTable.enclosingScrollView;
            NSMutableDictionary<NSString *, NSColor *> *sidebarColors = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSString *, NSColor *> *headerColors = [NSMutableDictionary dictionary];
            for (NSString *design in @[@"glacier", @"pearl", @"obsidian", @"candy", @"mist", @"aurora", @"twilight", @"spectrum"]) {
                for (NSString *key in @[@"finderDesign", @"tabDesign"])
                    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)design,
                        (__bridge CFStringRef)FIFinderiumPreferencesSuite);
                CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences();
                VerifyGeometry(host);
                Check(host.tabGroup.windows.count == 4, @"Design changed native tab membership");
                NSView *glass = Find(host.contentView.superview, @"FinderiumWindowGlass");
                Check(glass != nil && [glass hitTest:NSMakePoint(2,2)] == nil, @"Missing non-interactive unified glass");
                Check(!host.opaque && host.backgroundColor.alphaComponent == 0, @"Window still hides the glass backdrop");
                Check(fileTable.backgroundColor.alphaComponent == 0 && !fileScroll.drawsBackground,
                    @"Opaque file-list background hides glass material");
                Check(!fileTable.usesAlternatingRowBackgroundColors, @"Alternating empty-row stripes hide the glass");
                for (NSInteger row = 0; row < fileTable.numberOfRows; row++) {
                    NSTableRowView *rowView = [fileTable rowViewAtRow:row makeIfNecessary:NO];
                    if (rowView) Check(rowView.backgroundColor.alphaComponent == 0, @"Opaque file row survived theming");
                }
                NSTableRowView *firstRow = [fileTable rowViewAtRow:0 makeIfNecessary:NO];
                NSView *separator = Find(firstRow, @"FinderiumFileSeparator");
                Check(separator != nil && !separator.hidden && NSHeight(separator.frame) <= 1,
                    @"Missing thin separator between file rows");
                Check([separator hitTest:NSMakePoint(1,0)] == nil, @"File separator intercepts selection");
                NSTableRowView *lastRow = [fileTable rowViewAtRow:fileTable.numberOfRows-1 makeIfNecessary:NO];
                NSView *lastSeparator = Find(lastRow, @"FinderiumFileSeparator");
                Check(lastSeparator == nil || lastSeparator.hidden, @"Separator drawn after the last file");
                Check([fileTable.selectedRowIndexes isEqual:originalSelection], [NSString stringWithFormat:@"Theme changed file selection: %@ -> %@", originalSelection, fileTable.selectedRowIndexes]);
                Snapshot(host, [design stringByAppendingString:@".png"], output);
                Check(Find(host.contentView.superview, @"FinderiumSidebarHeader") == nil,
                    @"Synthetic sidebar header must not be created");
                NSSplitViewItem *nativeItem = ((NSSplitViewController *)host.contentViewController).splitViewItems.firstObject;
                NSVisualEffectView *nativeSidebar = (NSVisualEffectView *)nativeItem.viewController.view;
                Check(nativeItem.allowsFullHeightLayout, @"Theme changed native sidebar full-height flag");
                Check(nativeSidebar.material == NSVisualEffectMaterialSidebar && nativeSidebar.maskImage == nil,
                    @"Theme modified native sidebar material or mask");
                NSEdgeInsets nativeInsets = nativeSidebar.additionalSafeAreaInsets;
                Check(nativeInsets.top <= 0 && nativeInsets.bottom == 0 && nativeInsets.left == 0 && nativeInsets.right == 0,
                    @"Theme changed native sidebar insets");
                NSTableRowView *nativeRow = (NSTableRowView *)Find(nativeSidebar, @"NSTableRowView");
                Check(nativeRow.selected && [nativeRow.backgroundColor isEqual:NSColor.controlBackgroundColor] &&
                    Find(nativeRow, @"FinderiumFileSeparator") == nil, @"Theme changed a native sidebar row");
                sidebarColors[design] = SampleBackground(host, [output stringByAppendingPathComponent:[design stringByAppendingString:@".png"]], NSMakePoint(40,280));
                headerColors[design] = SampleBackground(host, [output stringByAppendingPathComponent:[design stringByAppendingString:@".png"]], NSMakePoint(950,360));
                NSView *surface = Find(host.contentView.superview, @"FinderiumDesignSurface");
                Check(surface != nil && [surface hitTest:NSMakePoint(2,2)] == nil, @"Glass background intercepts native input");
            }
            // Geometry-only checks missed the previous invisible tint bug.
            for (NSString *design in @[@"aurora", @"twilight", @"spectrum"]) {
                Check(ColorDifference(sidebarColors[@"obsidian"], sidebarColors[design]) > .01,
                    [@"Sidebar palette did not change: " stringByAppendingString:design]);
                Check(ColorDifference(headerColors[@"obsidian"], headerColors[design]) > .06,
                    [@"Header palette did not change: " stringByAppendingString:design]);
            }
            Check(ColorDifference(sidebarColors[@"candy"], sidebarColors[@"mist"]) > .01, @"Candy and Mist sidebar backgrounds look identical");
            [fileTable reloadData];
            Settle();
            FIAttachTabStrip(host);
            Settle();
            FIAttachTabStrip(host);
            NSTableRowView *reusedRow = [fileTable rowViewAtRow:0 makeIfNecessary:NO];
            Check(reusedRow != nil && reusedRow.backgroundColor.alphaComponent == 0,
                @"Recreated file row regained an opaque background");
            SetFlag(@"clearGlassEnabled", NO);
            FIApplyPreferences();
            NSGlassEffectView *glass = (NSGlassEffectView *)Find(host.contentView.superview, @"FinderiumWindowGlass");
            Check(glass.style == NSGlassEffectViewStyleRegular, @"Dense glass style was not applied");
            SetFlag(@"liquidGlassEnabled", NO);
            FIApplyPreferences();
            Check(Find(host.contentView.superview, @"FinderiumWindowGlass") == nil && host.opaque == originalOpaque,
                @"Disabling glass left the window transparent");
            SetFlag(@"liquidGlassEnabled", YES);
            SetFlag(@"clearGlassEnabled", YES);
            SetFlag(@"glassGlowEnabled", NO);
            FIApplyPreferences();
            Check(Find(host.contentView.superview, @"FinderiumDesignRim").hidden, @"Glow toggle was ignored");
            SetFlag(@"glassGlowEnabled", YES);
            // A tab override must leave the Finder design untouched.
            CFPreferencesSetAppValue(CFSTR("tabDesign"), CFSTR("pearl"), (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences();
            Check([FIDesign(@"finderDesign") isEqualToString:@"spectrum"], @"Tab override changed Finder design");
            Check([host.appearance.name isEqualToString:NSAppearanceNameDarkAqua], @"Tab override changed window appearance");
            SetFlag(@"serviceEnabled", NO);
            FIApplyPreferences();
            Check(host.appearance == originalAppearance, @"Stopping service did not restore original appearance");
            Check(host.opaque == originalOpaque && [host.backgroundColor isEqual:originalWindowBackground], @"Stop did not restore window transparency");
            Check(Find(host.contentView.superview, @"FinderiumWindowGlass") == nil, @"Stop left unified glass behind");
            Check(Find(host.contentView.superview, @"FinderiumSidebarHeader") == nil, @"Stop left sidebar header behind");
            Check(Find(host.contentView, @"FinderiumFileSeparator") == nil, @"Stop left file separators behind");
            Check([fileTable.backgroundColor isEqual:originalFileBackground] && fileScroll.drawsBackground,
                @"Stop did not restore native file-list backgrounds");
            Check(fileTable.usesAlternatingRowBackgroundColors == originalAlternating, @"Stop did not restore alternating rows");
            NSView *restoredSidebar = ((NSSplitViewController *)host.contentViewController).splitViewItems.firstObject.viewController.view;
            Check(restoredSidebar.additionalSafeAreaInsets.top == 0, @"Stop did not restore original sidebar inset");
            Check([originalRow.backgroundColor isEqual:originalRowBackground], @"Stop did not restore row background");
            Check(Find(host.contentView.superview, @"FinderiumDesignSurface") == nil, @"Stop left a glass panel behind");
            Check(Find(host.contentView.superview, @"FinderiumDesignRim") == nil, @"Stop left a glow rim behind");
            SetFlag(@"serviceEnabled", YES);
            for (NSString *key in @[@"finderDesign", @"tabDesign"])
                CFPreferencesSetAppValue((__bridge CFStringRef)key, CFSTR("chromium"), (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences();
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
            CFPreferencesSetAppValue(CFSTR("finderDesign"), CFSTR("obsidian"), (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIAttachTabStrip(host);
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
            CFPreferencesSetAppValue(CFSTR("finderDesign"), CFSTR("chromium"), (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences();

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
            Check(Find(host.contentView.superview, @"FinderiumToolbarBackdrop") == nil, @"Disabling tabs left the custom toolbar surface behind");
            Check(host.toolbarStyle == NSWindowToolbarStyleUnified, @"Original toolbar style was not restored");
            Check(host.titleVisibility == NSWindowTitleVisible, @"Original title visibility was not restored");
            Check(host.toolbar.delegate == delegate, @"Original toolbar delegate was not restored");
            Check(![host.toolbar.itemIdentifiers containsObject:@"com.finderium.sidebar-spacing"], @"Tracking separator survived disable");
            for (NSToolbarItem *item in host.toolbar.items) {
                if ([item.itemIdentifier isEqualToString:@"com.apple.finder.BACK"]) Check(item.isNavigational, @"Native navigation flag was not restored");
            }
            Check(![host.toolbar.itemIdentifiers containsObject:NSToolbarFlexibleSpaceItemIdentifier],
                @"Disabling chrome left its toolbar spacer behind");
            Check((host.styleMask & NSWindowStyleMaskFullSizeContentView) != 0,
                @"Original full-size sidebar layout was not restored");
            Check([host.titlebarAccessoryViewControllers containsObject:other], @"Another accessory was removed");
            nativeTabs = Find(host.contentView.superview, @"NSTabBar");
            Check(nativeTabs && !NSIsEmptyRect(nativeTabs.visibleRect), @"Disabling tabs left the native bar collapsed");
            // A user-provided native space is neither duplicated nor removed.
            [host.toolbar insertItemWithItemIdentifier:NSToolbarFlexibleSpaceItemIdentifier atIndex:1];
            [host.toolbar insertItemWithItemIdentifier:NSToolbarSidebarTrackingSeparatorItemIdentifier atIndex:0];
            NSTrackingSeparatorToolbarItem *userTracking = (NSTrackingSeparatorToolbarItem *)host.toolbar.items[0];
            userTracking.splitView = ((NSSplitViewController *)host.contentViewController).splitView;
            userTracking.dividerIndex = 0;
            SetFlag(@"tabsEnabled", YES);
            VerifyGeometry(host);
            SetFlag(@"tabsEnabled", NO);
            for (NSWindow *window in windows) FIAttachTabStrip(window);
            Check([host.toolbar.itemIdentifiers containsObject:NSToolbarFlexibleSpaceItemIdentifier], @"Disabling removed an existing user spacer");
            Check([host.toolbar.itemIdentifiers containsObject:NSToolbarSidebarTrackingSeparatorItemIdentifier], @"Disabling removed an existing native tracking separator");
            [host.toolbar removeItemAtIndex:[host.toolbar.itemIdentifiers indexOfObject:NSToolbarSidebarTrackingSeparatorItemIdentifier]];
            NSUInteger userSpace = [host.toolbar.itemIdentifiers indexOfObject:NSToolbarFlexibleSpaceItemIdentifier];
            [host.toolbar removeItemAtIndex:userSpace];
            SetFlag(@"tabsEnabled", YES);
            FIAttachTabStrip(host);
            Check(Strip(host) != nil, @"Re-enabling tabs failed");
            // The private layout seam must leave unrelated preference windows
            // centered, even after Finderium has installed its scoped hook.
            NSWindow *unmanaged = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,400)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                backing:NSBackingStoreBuffered defer:NO];
            unmanaged.releasedWhenClosed = NO;
            unmanaged.toolbarStyle = NSWindowToolbarStylePreference;
            NSToolbar *unmanagedToolbar = [[NSToolbar alloc] initWithIdentifier:@"FinderiumRegression.Unmanaged"];
            unmanagedToolbar.delegate = delegate;
            unmanagedToolbar.displayMode = NSToolbarDisplayModeIconOnly;
            unmanaged.toolbar = unmanagedToolbar;
            [windows addObject:unmanaged];
            [unmanaged makeKeyAndOrderFront:nil];
            Settle();
            NSView *unmanagedSearch = Find(unmanaged.contentView.superview, @"NSSearchField");
            Check(unmanagedSearch != nil, @"Unmanaged toolbar search missing");
            NSRect unmanagedRect = [unmanagedSearch convertRect:unmanagedSearch.bounds toView:nil];
            Check(NSMaxX(unmanagedRect) < NSWidth(unmanaged.frame) - 25, @"Alignment hook changed an unrelated window");
            [unmanaged orderOut:nil];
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
