#import "FinderiumTweak.h"
#import "FinderiumAlternativeDesign.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static __weak FinderiumTabStrip *FIIdleProbe;
static NSUInteger FIIdleRefreshCount;
@implementation FinderiumTabStrip (IdlePollingTest)
- (void)fi_countedRefresh {
    if (self == FIIdleProbe) FIIdleRefreshCount++;
    [self fi_countedRefresh];
}
@end

static void Settle(void);
static void AddSidebar(NSWindow *window);
static void Snapshot(NSWindow *window, NSString *name, NSString *output);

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

@interface FIAddressBrowserController : NSWindowController
@property (nonatomic, copy) NSURL *folderURL;
@end
@implementation FIAddressBrowserController
- (NSURL *)restorableStateRepresentedURL { return self.folderURL; }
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
@property (nonatomic) NSUInteger intermediateRefreshes;
@property (nonatomic) BOOL styledBeforePresentation;
@property (nonatomic) BOOL nativeResetRepaired;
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
    FIHandleChromeWindowEventForTesting(self.createdWindow);
    self.styledBeforePresentation=FIWindowTabStrip(self.createdWindow)!=nil && !self.createdWindow.isVisible;
    Method refresh=class_getInstanceMethod(FinderiumTabStrip.class,@selector(refresh));
    Method probe=class_getInstanceMethod(FinderiumTabStrip.class,@selector(fi_countedRefresh));
    FIIdleProbe=FIWindowTabStrip(self.createdWindow); FIIdleRefreshCount=0;
    method_exchangeImplementations(refresh,probe);
    @try {
        for (NSUInteger i=0;i<8;i++) FIHandleChromeWindowEventForTesting(self.createdWindow);
        self.intermediateRefreshes=FIIdleRefreshCount;
        self.createdWindow.toolbarStyle=NSWindowToolbarStyleUnified;
        self.createdWindow.titleVisibility=NSWindowTitleVisible;
        FIHandleChromeWindowEventForTesting(self.createdWindow);
        self.nativeResetRepaired=self.createdWindow.toolbarStyle==NSWindowToolbarStyleExpanded &&
            self.createdWindow.titleVisibility==NSWindowTitleHidden && FIIdleRefreshCount==1;
    } @finally {
        method_exchangeImplementations(refresh,probe); FIIdleProbe=nil;
    }
    // Reproduce Finder returning an independent window for New Tab. Finderium
    // must join only this newly created window to the originating tab group.
    [self.createdWindow makeKeyAndOrderFront:nil];
}
- (void)wrongCommand:(id)sender {
    @throw [NSException exceptionWithName:@"WrongCommand" reason:@"Plus invoked ⌥⌘T" userInfo:nil];
}
@end

@interface FITestViewModeControl : NSSegmentedControl
@property NSUInteger styleWrites;
@property NSUInteger sizeWrites;
@end
@implementation FITestViewModeControl
- (void)setControlSize:(NSControlSize)size {
    self.sizeWrites++;
    [super setControlSize:size];
}
- (void)setSegmentStyle:(NSSegmentStyle)style {
    self.styleWrites++;
    [super setSegmentStyle:style];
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
        NSArray *names=@[@"square.grid.2x2",@"list.bullet",@"rectangle.split.3x1",@"rectangle.inset.filled"];
        NSMutableArray<NSImage *> *images=[NSMutableArray array];
        for (NSString *name in names) [images addObject:[NSImage imageWithSystemSymbolName:name accessibilityDescription:name]];
        item.view = [FITestViewModeControl segmentedControlWithImages:images
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(selectViewMode:)];
    }
    item.label = identifier;
    return item;
}
- (void)selectViewMode:(NSSegmentedControl *)sender { /* Preserve native tracking in the fixture. */ }
@end

@interface FITestFinderToolbar : FITestToolbar
@end
@implementation FITestFinderToolbar
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return @[@"com.apple.finder.BACK",@"views",NSToolbarSpaceItemIdentifier,@"search"];
}
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)flag {
    if (![identifier isEqual:@"com.apple.finder.BACK"]) return [super toolbar:toolbar itemForItemIdentifier:identifier willBeInsertedIntoToolbar:flag];
    NSToolbarItem *item=[[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.navigational=YES;
    item.view=[NSSegmentedControl segmentedControlWithImages:@[
        [NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:@"Back"],
        [NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:@"Forward"]]
        trackingMode:NSSegmentSwitchTrackingMomentary target:nil action:nil];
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
static NSPoint ToolbarBackgroundPoint(NSWindow *window, CGFloat x) {
    CGFloat left=NSMinX(window.contentLayoutRect);
    if ([window.contentViewController isKindOfClass:NSSplitViewController.class]) {
        for (NSSplitViewItem *item in ((NSSplitViewController *)window.contentViewController).splitViewItems) {
            if (item.behavior!=NSSplitViewItemBehaviorSidebar || item.isCollapsed || item.viewController.view.window!=window) continue;
            NSView *sidebar=item.viewController.view;
            NSRect sidebarRect=[sidebar convertRect:sidebar.bounds toView:nil];
            if (NSMinX(sidebarRect)<=left+1) left=MAX(left,NSMaxX(sidebarRect));
        }
    }
    // Sample the central toolbar's empty bottom padding, not the sidebar or a native bezel.
    return NSMakePoint(MAX(x,left+8),NSMaxY(window.contentLayoutRect)+2);
}
static FinderiumTabStrip *Strip(NSWindow *window) {
    return FIWindowTabStrip(window);
}

static void TestAddressBar(NSWindow *host) {
    NSWindowController *originalController = host.windowController;
    NSURL *originalURL = host.representedURL;
    NSRect originalFrame = host.frame;
    FIAddressBrowserController *controller = [[FIAddressBrowserController alloc] initWithWindow:host];
    controller.folderURL = [NSURL fileURLWithPath:@"/tmp/Folder A's $data"];
    host.representedURL = [NSURL URLWithString:@"FilesystemPlaceholder"];
    __block NSURL *requested = nil;
    FISetAddressNavigationHandlerForTesting(^(NSWindow *source, NSURL *url, void (^done)(BOOL)) {
        Check(source == host, @"Address navigation targeted another window");
        requested = url;
        controller.folderURL = url;
        done(YES);
    });
    @try {
        for (NSUInteger attempt=0; attempt<3; attempt++) {
            SetFlag(@"addressBarEnabled",YES);
            FIApplyPreferences(); Settle(); FIAttachTabStrip(host); Settle();
            FinderiumAddressBar *bar = (FinderiumAddressBar *)Find(host.contentView.superview,@"FinderiumAddressBar");
            Check(bar && NSHeight(bar.frame)==40,@"Address row missing or wrong height");
            NSGlassEffectView *surface = [bar valueForKey:@"surface"];
            Check(NSHeight(surface.frame)==30 && NSMinX(surface.frame)==8 && NSMinY(surface.frame)==5 &&
                NSMaxX(surface.frame)==NSWidth(bar.bounds)-8 && surface.cornerRadius==11,@"Address field geometry differs from specification");
            NSTextField *field = [bar valueForKey:@"field"];
            Check(field.font.pointSize==13 && field.isEditable,@"Address field is not editable at 13pt");
            Check(NSWidth(field.frame)>100 && NSMaxX(field.frame)<NSMinX(((NSButton *)[bar valueForKey:@"pathButton"]).frame),@"Deferred glass layout collapsed the address controls");
            NSArray<NSButton *> *crumbs = [bar valueForKey:@"crumbs"];
            Check(crumbs.count==3 && field.hidden,@"Folder breadcrumbs missing");
            [crumbs[1] performClick:nil];
            Check([requested.path isEqual:@"/tmp"],@"Ancestor click did not navigate to its folder");
            controller.folderURL = [NSURL fileURLWithPath:@"/tmp/Folder A's $data"];
            [bar refresh];
            NSPoint blank = NSMakePoint(NSWidth(bar.bounds)-40,20);
            NSView *blankHit = [bar hitTest:[bar convertPoint:blank toView:bar.superview]];
            Check(blankHit==bar,@"Empty address space cannot start editing");
            [bar mouseDown:[NSEvent new]];
            Check(!field.hidden && field.currentEditor!=nil,@"Blank click did not open the path editor");
            [host makeFirstResponder:nil];
            Settle();
            Check(field.hidden,@"Leaving an unchanged editor did not restore breadcrumbs");
            [bar mouseDown:[NSEvent new]];
            NSView *root = host.contentView.superview;
            NSPoint inputPoint = [field convertPoint:NSMakePoint(NSMidX(field.bounds),NSMidY(field.bounds)) toView:root.superview];
            NSView *inputHit = [root hitTest:inputPoint];
            Check(inputHit==field || [inputHit isDescendantOf:field],@"Address input is blocked by the titlebar/glass hit hierarchy");
            Check([field.stringValue isEqualToString:controller.folderURL.path],@"Address used the Finder placeholder URL");
            NSRect row = [bar convertRect:bar.bounds toView:nil];
            NSSplitViewController *split = (NSSplitViewController *)host.contentViewController;
            NSView *sidebar = split.splitViewItems.firstObject.viewController.view;
            NSRect side = [sidebar convertRect:sidebar.bounds toView:nil];
            Check(NSMinX(row)>=NSMaxX(side)-1,@"Single-pane address covers the sidebar");
            Check(fabs(NSMinY(row)-NSMaxY(host.contentLayoutRect))<1,@"Address row overlaps the folder's working area");
            Check(NSEqualRects(host.frame,originalFrame),@"Enabling the address bar resized the window");
            NSButton *button = [bar valueForKey:@"pathButton"];
            NSPoint buttonPoint = [button convertPoint:NSMakePoint(NSMidX(button.bounds),NSMidY(button.bounds)) toView:root.superview];
            NSView *buttonHit = [root hitTest:buttonPoint];
            Check(buttonHit==button || [buttonHit isDescendantOf:button],@"Address copy button is blocked by the titlebar/glass hit hierarchy");
            [(NSButton *)buttonHit performClick:nil];
            NSString *copied = [[NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.address"] stringForType:NSPasteboardTypeString];
            Check([copied isEqualToString:controller.folderURL.path],@"Copy path changed quotes or shell characters");
            field.stringValue = @"../Folder B's $(data)";
            [field sendAction:field.action to:field.target];
            Check([requested.path isEqualToString:@"/tmp/Folder B's $(data)"],@"Relative address navigation changed its path");
            [bar mouseDown:[NSEvent new]];
            [host makeFirstResponder:field];
            NSTextView *editor = (NSTextView *)field.currentEditor;
            Check(editor != nil,@"Address field cannot receive keyboard focus");
            editor.string = @"Unfinished edit";
            controller.folderURL = [NSURL fileURLWithPath:@"/tmp/Externally navigated"];
            [bar refresh];
            Check([editor.string isEqualToString:@"Unfinished edit"],@"Refresh overwrote an unfinished address edit");
            [host makeFirstResponder:nil];
            [bar refresh];
            Check([field.stringValue isEqualToString:controller.folderURL.path],@"Address did not follow external navigation");
            [bar mouseDown:[NSEvent new]];
            [host makeFirstResponder:field];
            ((NSTextView *)field.currentEditor).string = @"/tmp/Typed in the actual field editor";
            Check([bar control:field textView:(NSTextView *)field.currentEditor doCommandBySelector:@selector(insertNewline:)],@"Enter was not handled by the address editor");
            Check([requested.path isEqual:@"/tmp/Typed in the actual field editor"],@"Enter navigated using the previous field value");
            requested = nil;
            field.stringValue = @"https://example.com";
            [field sendAction:field.action to:field.target];
            Check(requested == nil,@"Address opened a non-file URL");
            controller.folderURL = nil;
            [bar refresh];
            Check(field.isEditable && [field.stringValue isEqual:host.title],@"A location without a file URL must still accept an absolute address");
            FISetAddressFolderResolverForTesting(^(NSWindow *source, void (^done)(NSURL *)) {
                Check(source==host,@"Copy fallback targeted another source");
                done([NSURL fileURLWithPath:@"/Volumes/Data"]);
            });
            [button performClick:nil];
            Check([[[NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.address"] stringForType:NSPasteboardTypeString] isEqual:@"/Volumes/Data"],@"Copy fallback did not resolve a volume's real path");
            FISetAddressFolderResolverForTesting(nil);
            controller.folderURL = nil; [bar refresh];
            field.stringValue = @"/tmp/Absolute address from a virtual location";
            [field sendAction:field.action to:field.target];
            Check([requested.path isEqual:@"/tmp/Absolute address from a virtual location"],@"Absolute navigation was locked without an initial URL");
            controller.folderURL = [NSURL fileURLWithPath:@"/tmp/Folder A's $data"];
            SetFlag(@"addressBarEnabled",NO);
            FIApplyPreferences(); Settle();
            Check(Find(host.contentView.superview,@"FinderiumAddressBar")==nil,@"Address row survived disable");
        }
        NSLog(@"PASS: address geometry, real folder URL, copy, navigation, editing preservation, virtual locations and reversible enable/disable");
    } @finally {
        [host makeFirstResponder:nil];
        FISetAddressNavigationHandlerForTesting(nil);
        FISetAddressFolderResolverForTesting(nil);
        SetFlag(@"addressBarEnabled",NO);
        host.windowController = originalController;
        host.representedURL = originalURL;
        FIAttachTabStrip(host); Settle();
        [[NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.address"] releaseGlobally];
    }
}

static void TestIdlePolling(NSWindow *host) {
    FinderiumTabStrip *strip = Strip(host);
    NSTimer *timer = [strip valueForKey:@"timer"];
    Check(timer.isValid, @"Tab change fallback timer missing");
    [timer fire]; Settle(); [timer fire];
    Method refresh = class_getInstanceMethod(FinderiumTabStrip.class, @selector(refresh));
    Method probe = class_getInstanceMethod(FinderiumTabStrip.class, @selector(fi_countedRefresh));
    FIIdleProbe = strip;
    FIIdleRefreshCount = 0;
    NSString *title = host.title;
    NSURL *url = host.representedURL;
    method_exchangeImplementations(refresh, probe);
    @try {
        for (NSUInteger i = 0; i < 10; i++) [timer fire];
        Check(FIIdleRefreshCount == 0, @"Idle polling still rebuilds window chrome");
        for (NSUInteger i = 0; i < 10; i++) [strip invalidateContent];
        [timer fire];
        Check(FIIdleRefreshCount == 1, @"Content changes were not coalesced into one refresh");
        [timer fire];
        Check(FIIdleRefreshCount == 1, @"Content invalidation kept refreshing an unchanged window");
        FIIdleRefreshCount = 0;
        host.title = @"Idle polling renamed folder";
        [timer fire];
        Check(FIIdleRefreshCount == 1, @"Polling missed a folder title change");
        NSView *tab = [[strip valueForKey:@"tabs"] firstObject];
        Check([[[tab valueForKey:@"label"] stringValue] isEqualToString:host.title], @"Renamed tab label is stale");
        [timer fire];
        Check(FIIdleRefreshCount == 1, @"Unchanged title triggered another refresh");
        host.representedURL = [NSURL fileURLWithPath:@"/Applications"];
        [timer fire];
        Check(FIIdleRefreshCount == 2, @"Polling missed folder navigation");
        [host orderOut:nil];
        host.title = @"Hidden folder";
        [timer fire];
        Check(FIIdleRefreshCount == 2, @"Hidden window still rebuilds chrome");
        [host orderFront:nil];
        [timer fire];
        Check(FIIdleRefreshCount == 3, @"Showing a hidden window did not refresh it");
    } @finally {
        method_exchangeImplementations(refresh, probe);
        FIIdleProbe = nil;
        host.title = title;
        host.representedURL = url;
        [host orderFront:nil];
        FIAttachTabStrip(host);
        Settle();
    }
}

static void TestDiskImageShoulder(void) {
    NSWindow *window=[[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,640,420)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    NSView *content=window.contentView;
    [window orderFront:nil]; FIAttachTabStrip(window); Settle();
    NSView *backdrop=Find(window.contentView.superview,@"FinderiumTrafficBackdrop");
    Check(backdrop!=nil,@"Disk image traffic backdrop missing");
    [backdrop layoutSubtreeIfNeeded];
    NSView *material=backdrop.subviews.firstObject;
    CAShapeLayer *mask=(CAShapeLayer *)material.layer.mask;
    CGFloat w=NSWidth(material.bounds),h=NSHeight(material.bounds);
    Check(mask.path && !CGPathContainsPoint(mask.path,NULL,CGPointMake(w-15,h/2),NO),
        @"Narrow disk image rail squeezed the shoulder into a vertical cusp");
    Check(window.contentView==content && window.toolbar==nil,@"Disk image content or toolbar was replaced");
    SetFlag(@"tabsEnabled",NO); FIAttachTabStrip(window); SetFlag(@"tabsEnabled",YES);
    [window close];
}

static void TestIdlePollingFixture(void) {
    NSWindow *host = [[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,1000,400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
            NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    host.releasedWhenClosed = NO;
    host.tabbingMode = NSWindowTabbingModeDisallowed;
    host.title = @"Idle polling fixture";
    AddSidebar(host);
    [host makeKeyAndOrderFront:nil];
    FIAttachTabStrip(host); Settle();
    @try {
        NSMutableArray<NSView *> *pending=[NSMutableArray arrayWithObject:host.contentView.superview];
        while (pending.count) {
            NSView *view=pending.lastObject; [pending removeLastObject];
            if ([NSStringFromClass(view.class) isEqual:@"FinderiumDesignSurface"])
                Check([view valueForKey:@"glass"]==nil,@"Opaque surfaces allocated an unused material backdrop");
            [pending addObjectsFromArray:view.subviews];
        }
        TestIdlePolling(host);
    }
    @finally {
        SetFlag(@"tabsEnabled",NO);
        FIAttachTabStrip(host);
        SetFlag(@"tabsEnabled",YES);
        [host close];
    }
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

// A native sidebar may contain an opaque background above its material.
@interface FITestSidebarBackground : NSView
@end
@implementation FITestSidebarBackground
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor colorWithWhite:.6 alpha:1] setFill]; NSRectFill(self.bounds);
    [NSColor.blackColor setFill]; NSRectFill(NSMakeRect(20,20,10,10));
    [NSColor.whiteColor setFill]; NSRectFill(NSMakeRect(40,20,10,10));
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
    NSView *fileWrapper=[[NSView alloc] initWithFrame:files.bounds];
    table.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [fileWrapper addSubview:table];
    files.documentView = fileWrapper;
    [table reloadData];
    table.frame=fileWrapper.bounds;
    [table sizeLastColumnToFit];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [content.view addSubview:files];
    NSTextField *sidebarTitle = [NSTextField labelWithString:@"Favorites · Projects"];
    sidebarTitle.identifier = @"sidebarFirstItem";
    sidebarTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [material addSubview:sidebarTitle];
    [NSLayoutConstraint activateConstraints:@[
        [sidebarTitle.leadingAnchor constraintEqualToAnchor:material.leadingAnchor constant:16],
        [sidebarTitle.topAnchor constraintEqualToAnchor:material.safeAreaLayoutGuide.topAnchor constant:8],
        [sidebarTitle.widthAnchor constraintEqualToConstant:180],
        [sidebarTitle.heightAnchor constraintEqualToConstant:22]
    ]];
    // Finder's full-height sidebar can keep its own native content inset rather
    // than following the window content-layout guide. Catch header paint over it.
    NSTextField *unadjusted=[NSTextField labelWithString:@"Native sidebar row"];
    unadjusted.identifier=@"sidebarUnadjustedRow";
    unadjusted.frame=NSMakeRect(16,NSHeight(material.bounds)-102,170,20);
    unadjusted.autoresizingMask=NSViewMinYMargin;
    [material addSubview:unadjusted];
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
static void VerifyAlternativeSidebarPainting(NSWindow *window) {
    NSSplitViewController *split=(NSSplitViewController *)window.contentViewController;
    NSView *sidebar=split.splitViewItems.firstObject.viewController.view;
    NSRect sidebarRect=[sidebar convertRect:sidebar.bounds toView:nil];
    Check(sidebar.additionalSafeAreaInsets.top==FIGeometry().sidebarTopSpacing,@"Alternative mode changed native sidebar insets");
    Check(Find(sidebar,@"FinderiumAlternativeDesignSurface")==nil,@"Alternative mode added a paint surface inside the native sidebar");
    NSView *tint=Find(sidebar,@"FinderiumSidebarTint");
    Check(tint!=nil && [tint hitTest:NSMakePoint(2,2)]==nil,@"Sidebar tint is missing or intercepts native input");
    NSRect tintRect=[tint convertRect:tint.bounds toView:nil];
    Check(NSContainsRect(NSInsetRect(sidebarRect,-.5,-.5),tintRect),@"Sidebar tint extends outside its native sidebar");
    NSMutableArray<NSView *> *views=[NSMutableArray arrayWithObject:window.contentView.superview];
    while (views.count) {
        NSView *view=views.lastObject; [views removeLastObject];
        NSString *name=NSStringFromClass(view.class);
        if (([name isEqual:@"FinderiumAlternativeDesignSurface"] || [name isEqual:@"FinderiumAlternativeWindowGlass"]) && !view.isHiddenOrHasHiddenAncestor && !NSIsEmptyRect(view.bounds)) {
            NSRect world=[view convertRect:view.bounds toView:nil];
            if (view.superview==window.contentView || [view.superview isDescendantOf:window.contentView])
                Check(NSMinX(world)>=NSMaxX(sidebarRect)-.5,@"File-area theme paint overlaps the left sidebar column");
        }
        [views addObjectsFromArray:view.subviews];
    }
}

static void VerifyGeometry(NSWindow *window) {
    NSRect original=window.frame;
    NSUInteger writes=[(FISharedToolbar *)window.toolbar persistenceWrites];
    FIAttachTabStrip(window);
    Settle();
    Check([(FISharedToolbar *)window.toolbar persistenceWrites]==writes,@"Toolbar persistence changed during refresh");
    Check(NSEqualRects(window.frame,original),@"Chrome resized the window");
    FinderiumTabStrip *strip=Strip(window);
    Check(strip!=nil,@"Tab strip missing");
    NSRect tabs=[strip convertRect:strip.bounds toView:nil];
    NSButton *zoom=[window standardWindowButton:NSWindowZoomButton];
    NSRect traffic=[zoom convertRect:zoom.bounds toView:nil];
    CGFloat leading=NSMaxX(traffic)+FIGeometry().trafficTabGap;
    if ([window.contentViewController isKindOfClass:NSSplitViewController.class]) {
        NSSplitViewController *split=(NSSplitViewController *)window.contentViewController;
        for (NSSplitViewItem *item in split.splitViewItems) {
            if (item.behavior!=NSSplitViewItemBehaviorSidebar || item.isCollapsed || item.viewController.view.isHiddenOrHasHiddenAncestor) continue;
            NSRect column=[item.viewController.view convertRect:item.viewController.view.bounds toView:nil];
            if (NSMinX(column)<=NSMinX(window.contentLayoutRect)+1) leading=MAX(leading,NSMaxX(column)-FIGeometry().tabBarHeight);
        }
    }
    if (!zoom.isHiddenOrHasHiddenAncestor) {
        NSButton *close=[window standardWindowButton:NSWindowCloseButton];
        NSRect closeRect=[close convertRect:close.bounds toView:nil];
        Check(fabs(NSMinX(closeRect)-FIGeometry().trafficLeadingInset)<.5,@"Traffic lights have insufficient leading inset");
    }
    if (!zoom.isHiddenOrHasHiddenAncestor) Check(fabs(NSMinX(tabs)-leading)<=.5,[NSString stringWithFormat:@"Tabs do not follow the sidebar boundary: %@ / %@",NSStringFromRect(tabs),NSStringFromRect(traffic)]);
    if (!zoom.isHiddenOrHasHiddenAncestor) Check(fabs(NSMidY(tabs)-NSMidY(traffic))<=1,[NSString stringWithFormat:@"Traffic lights are not in the tab row: %@ / %@",NSStringFromRect(tabs),NSStringFromRect(traffic)]);
    Check(NSMaxX(tabs)<=NSWidth(window.frame)+.5,@"Tabs overflow the window");
    NSView *nativeToolbar=FINativeToolbarView(window);
    NSRect header=[nativeToolbar.superview convertRect:nativeToolbar.superview.bounds toView:nil];
    Check(fabs(NSMaxY(tabs)-NSMaxY(header))<.5,[NSString stringWithFormat:@"Tab row does not meet the top of the window: %@ / %@",NSStringFromRect(tabs),NSStringFromRect(window.frame)]);
    NSView *toolbar=FINativeToolbarView(window);
    Check(toolbar!=nil,@"Native toolbar missing");
    NSRect tools=[toolbar convertRect:toolbar.bounds toView:nil];
    Check(NSHeight(tools)>=30,@"Native toolbar is collapsed");
    NSView *padding=Find(nativeToolbar.superview,@"FinderiumToolbarSpace");
    Check(padding!=nil,@"Toolbar density padding missing");
    NSRect space=[padding convertRect:padding.bounds toView:nil];
    NSRect band=NSUnionRect(tools,space);
    band.size.height=NSMinY(tabs)-NSMinY(band);
    Check(fabs(NSHeight(tabs)-FIGeometry().tabBarHeight)<.5,@"Tab row density is incorrect");
    Check(fabs(NSHeight(band)-FIGeometry().toolbarHeight)<.5,[NSString stringWithFormat:@"Toolbar row density is incorrect: %@",NSStringFromRect(band)]);
    CGFloat externalHeight=0;
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers)
        if (![accessory.view isKindOfClass:NSClassFromString(@"FinderiumToolbarSpace")] &&
            accessory.layoutAttribute==NSLayoutAttributeBottom && !accessory.hidden) externalHeight+=NSHeight(accessory.view.frame);
    Check(fabs(NSHeight(header)-externalHeight-FIGeometry().tabBarHeight-FIGeometry().toolbarHeight)<.5,@"Header does not reserve the requested content space");
    for (NSToolbarItem *item in window.toolbar.items) {
        if (![item.itemIdentifier isEqual:@"com.apple.finder.BACK"] || !item.view || item.view.isHiddenOrHasHiddenAncestor) continue;
        NSRect control=[item.view convertRect:item.view.bounds toView:nil];
        Check(fabs(NSMidY(control)-(NSMinY(tabs)-FIGeometry().toolbarHeight/2))<.5,@"Native navigation is not centered in the toolbar row");
    }
    NSView *surface=Find(toolbar,@"FinderiumToolbarBackdrop");
    Check(surface!=nil && surface.superview==toolbar,@"Shared toolbar background missing");
    Check([surface hitTest:NSMakePoint(10,10)]==nil,@"Toolbar background intercepts native controls");
    Check([[surface valueForKeyPath:@"layer.cornerRadius"] doubleValue]==0,@"Toolbar background has separate rounded corners");
    Check(window.titlebarSeparatorStyle==NSTitlebarSeparatorStyleNone,@"Full-width titlebar separator remains");
    Check([window.toolbar.delegate isKindOfClass:FITestToolbar.class],@"Native toolbar delegate changed");
    Check((window.styleMask & NSWindowStyleMaskFullSizeContentView)!=0,@"Native full-size layout changed");
    NSSplitViewController *split=(NSSplitViewController *)window.contentViewController;
    if ([split isKindOfClass:NSSplitViewController.class]) {
        NSSplitViewItem *item=split.splitViewItems.firstObject;
        Check(item.allowsFullHeightLayout && item.viewController.view.additionalSafeAreaInsets.top==FIGeometry().sidebarTopSpacing,@"Native sidebar layout was modified");
    }
    for (NSView *tab in [strip valueForKey:@"tabs"]) {
        NSBezierPath *path=[tab valueForKey:@"tabOutline"];
        CGFloat width=NSWidth(tab.bounds),height=NSHeight(tab.bounds)-2;
        for (CGFloat x=.25;x<width/2;x+=4) for (CGFloat y=1;y<height;y+=3)
            Check([path containsPoint:NSMakePoint(x,y)]==[path containsPoint:NSMakePoint(width-x,y)],@"Tab shoulders are asymmetric");
    }
    NSView *native=Find(window.contentView.superview,@"NSTabBar");
    Check(!native || native.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(native.visibleRect),@"Duplicate native tab bar");
    NSLog(@"geometry OK: tabs=%@ nativeToolbar=%@",NSStringFromRect(tabs),NSStringFromRect(tools));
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

static void TestSidebarHeaderRegression(NSString *output) {
    SetFlag(@"serviceEnabled",YES); SetFlag(@"tabsEnabled",YES); SetFlag(@"hideNativeTabBar",YES);
    SetFlag(@"liquidGlassEnabled",NO); SetFlag(@"clearGlassEnabled",NO);
    CFPreferencesSetAppValue(CFSTR("interfaceDensity"),CFSTR("default"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    NSWindow *window=[[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,1000,400)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO; window.title=@"Sidebar regression";
    AddSidebar(window);
    FITestFinderToolbar *delegate=[FITestFinderToolbar new];
    NSToolbar *toolbar=[[FISharedToolbar alloc] initWithIdentifier:@"FinderiumRegression.SidebarHeader"];
    toolbar.delegate=delegate;
    toolbar.displayMode=NSToolbarDisplayModeIconOnly;
    window.toolbar=toolbar;
    window.toolbarStyle=NSWindowToolbarStyleUnified;
    [window makeKeyAndOrderFront:nil]; Settle();
    NSSplitViewController *split=(NSSplitViewController *)window.contentViewController;
    NSView *sidebar=split.splitViewItems.firstObject.viewController.view;
    NSView *nativeRow=nil;
    for (NSView *child in sidebar.subviews) if ([child.identifier isEqualToString:@"sidebarUnadjustedRow"]) nativeRow=child;
    Check(nativeRow!=nil,@"Native sidebar fixture missing");
    NSRect originalRow=nativeRow.frame;
    for (NSString *theme in @[@"chromium",@"classicLightRU",@"glacier"]) for (NSNumber *alternative in @[@NO,@YES,@NO]) {
        CFPreferencesSetAppValue(CFSTR("finderDesign"),(__bridge CFStringRef)theme,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        CFPreferencesSetAppValue(CFSTR("tabDesign"),(__bridge CFStringRef)theme,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        SetFlag(@"alternativeAppearanceEnabled",alternative.boolValue);
        FIApplyPreferences(); Settle(); FIAttachTabStrip(window); Settle();
        Check(FIAlternativeAppearance()==alternative.boolValue,@"Alternative appearance cannot be toggled for the selected palette");
        if ([theme isEqual:@"chromium"])
            Check([[window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua],@"Chromium alternative lost its dark palette");
        Check(NSEqualRects(nativeRow.frame,originalRow),@"Header moved the native sidebar row");
        Check(sidebar.additionalSafeAreaInsets.top==FIGeometry().sidebarTopSpacing && split.splitViewItems.firstObject.allowsFullHeightLayout,@"Header changed native sidebar layout");
        NSRect column=[sidebar convertRect:sidebar.bounds toView:nil];
        NSView *header=FINativeToolbarView(window).superview;
        Check(Find(header,@"FinderiumSidebarHeaderCorner")==nil,@"Decorative sidebar patch returned");
        NSView *paint=Find(header,@"FinderiumToolbarBackdrop");
        NSRect fill=[paint convertRect:paint.bounds toView:nil];
        Check(NSMinX(fill)>=NSMaxX(column)-.5,@"Toolbar covers the sidebar column");
        NSRect row=[nativeRow convertRect:nativeRow.bounds toView:nil];
        Check(!NSIntersectsRect(fill,row),@"Toolbar background covers a native sidebar row");
        NSView *frameRoot=window.contentView.superview;
        NSPoint rowPoint=[frameRoot convertPoint:NSMakePoint(NSMidX(row),NSMidY(row)) fromView:nil];
        NSView *rowHit=[frameRoot hitTest:rowPoint];
        Check(rowHit==sidebar || [rowHit isDescendantOf:sidebar],@"Header intercepts clicks on a native sidebar row");
        NSView *firstItem=nil;
        for (NSView *child in sidebar.subviews) if ([child.identifier isEqualToString:@"sidebarFirstItem"]) firstItem=child;
        Check(firstItem!=nil,@"First sidebar item missing");
        NSRect firstRect=[firstItem convertRect:firstItem.bounds toView:nil];
        NSPoint firstPoint=[frameRoot convertPoint:NSMakePoint(NSMidX(firstRect),NSMidY(firstRect)) fromView:nil];
        NSView *firstHit=[frameRoot hitTest:firstPoint];
        Check(firstHit==sidebar || [firstHit isDescendantOf:sidebar],[NSString stringWithFormat:@"Header intercepts first sidebar item: %@",NSStringFromClass(firstHit.class)]);
        NSMutableArray<NSView *> *headerViews=[NSMutableArray arrayWithObject:header];
        while (headerViews.count) {
            NSView *view=headerViews.lastObject; [headerViews removeLastObject];
            NSString *name=NSStringFromClass(view.class);
            if (([name isEqual:@"FinderiumToolbarBackdrop"] || [name isEqual:@"FinderiumAlternativeDesignSurface"] || [name isEqual:@"FinderiumDesignSurface"]) && !view.isHiddenOrHasHiddenAncestor && !NSIsEmptyRect(view.bounds))
                Check(!NSIntersectsRect([view convertRect:view.bounds toView:nil],row),@"Header paint hides the native sidebar row");
            [headerViews addObjectsFromArray:view.subviews];
        }
        Check(window.toolbarStyle==NSWindowToolbarStyleExpanded,@"Header changed the native toolbar layout");
        NSView *alternativeSurface=Find(window.contentView.superview,@"FinderiumAlternativeDesignSurface");
        Check((alternativeSurface!=nil)==alternative.boolValue,@"Alternative renderer did not switch in or out");
        [[NSFileManager defaultManager] createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:NULL];
        Snapshot(window,[NSString stringWithFormat:@"sidebar-%@-alternative-%d.png",theme,alternative.boolValue],output);
    }
    split.splitViewItems.firstObject.collapsed=YES;
    FIApplyPreferences(); Settle();
    Check(Find(FINativeToolbarView(window).superview,@"FinderiumSidebarHeaderCorner")==nil,@"Collapsed sidebar left a decorative patch");
    split.splitViewItems.firstObject.collapsed=NO;
    FIApplyPreferences(); Settle();
    SetFlag(@"serviceEnabled",NO); FIApplyPreferences();
    Check(Find(window.contentView.superview,@"FinderiumSidebarHeaderCorner")==nil,@"Stopping left the sidebar corner behind");
    Check(Find(window.contentView.superview,@"FinderiumSidebarInputBridge")==nil,@"Stopping left sidebar input routing behind");
    Check(sidebar.additionalSafeAreaInsets.top==0,@"Stopping did not restore original sidebar spacing");
    [window close];
    NSLog(@"PASS: sidebar rows unobscured, unchanged native layout, alternative switching");
}

static void SetFullscreen(NSWindow *window, BOOL enabled) {
    __block BOOL finished=NO;
    NSNotificationName name=enabled ? NSWindowDidEnterFullScreenNotification : NSWindowDidExitFullScreenNotification;
    id observer=[NSNotificationCenter.defaultCenter addObserverForName:name object:window queue:nil
        usingBlock:^(NSNotification *note) { finished=YES; }];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp activateIgnoringOtherApps:YES];
    [window makeKeyAndOrderFront:nil];
    window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary;
    [window toggleFullScreen:nil];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:5];
    while (!finished && deadline.timeIntervalSinceNow>0) {
        NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:.01]
            inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    Check(finished,@"Fullscreen transition did not complete");
    FIAttachTabStrip(window); Settle();

}

static void TestStockToolbarLayout(NSString *output) {
    CFPreferencesSetAppValue(CFSTR("interfaceDensity"),CFSTR("default"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    SetFlag(@"serviceEnabled",YES); SetFlag(@"tabsEnabled",YES);
    CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    CFPreferencesSetAppValue(CFSTR("tabDesign"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    CFPreferencesSetAppValue(CFSTR("toolbarIconScalePercent"),(__bridge CFNumberRef)@100,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    NSWindow *window=[[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,1200,480)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO; window.title=@"WORK_PROGRAMMER";
    AddSidebar(window);
    FITestFinderToolbar *delegate=[FITestFinderToolbar new];
    NSToolbar *toolbar=[[FISharedToolbar alloc] initWithIdentifier:@"FinderiumRegression.StockToolbar"];
    toolbar.delegate=delegate;
    toolbar.displayMode=NSToolbarDisplayModeIconOnly;
    window.toolbarStyle=NSWindowToolbarStyleUnified;
    window.toolbar=toolbar;
    [window makeKeyAndOrderFront:nil]; Settle();
    NSView *modes=nil,*back=nil;
    for (NSToolbarItem *item in toolbar.items) {
        if ([item.itemIdentifier isEqual:@"views"]) modes=item.view;
        if ([item.itemIdentifier isEqual:@"com.apple.finder.BACK"]) back=item.view;
    }
    CGFloat stockHeight=NSHeight(modes.frame);
    Check(stockHeight>0 && back!=nil,@"Stock toolbar fixture missing");
    NSRect originalFrame=window.frame;
    FIAttachTabStrip(window); Settle(); FIAttachTabStrip(window); Settle();
    Check(NSEqualRects(window.frame,originalFrame),@"Stock toolbar metrics resized the window");
    Check(window.toolbarStyle==NSWindowToolbarStyleExpanded,@"Tab and toolbar rows are not separated");
    Check(((NSControl *)modes).controlSize==NSControlSizeLarge,@"Custom toolbar forced a larger native control size");
    NSImage *defaultIcon=[((NSSegmentedControl *)modes) imageForSegment:0];
    Check(fabs(MAX(defaultIcon.size.width,defaultIcon.size.height)-18)<.5,@"Custom toolbar default glyph is too small");
    NSView *title=Find(window.contentView.superview,@"FinderiumFolderTitle");
    Check(title!=nil && !title.isHidden && [((NSTextField *)title).stringValue isEqual:@"WORK_PROGRAMMER"],@"Folder title missing next to native navigation");
    NSRect nav=[back convertRect:back.bounds toView:nil], caption=[title convertRect:title.bounds toView:nil];
    NSRect tools=[modes convertRect:modes.bounds toView:nil];
    NSSplitViewController *split=(NSSplitViewController *)window.contentViewController;
    NSView *sidebar=split.splitViewItems.firstObject.viewController.view;
    NSRect sidebarRect=[sidebar convertRect:sidebar.bounds toView:nil];
    Check(NSMinX(nav)>=NSMaxX(sidebarRect)-1 && NSMinX(nav)<=NSMaxX(sidebarRect)+24,@"Navigation does not start at the content edge");
    Check(NSMinX(caption)>=NSMaxX(nav)+8 && NSMaxX(caption)<=NSMinX(tools)-8,@"Folder title overlaps navigation or trailing tools");
    Check([title hitTest:NSMakePoint(2,2)]==nil,@"Folder title intercepts native toolbar input");
    VerifyGeometry(window);
    NSView *toolbarView=FINativeToolbarView(window);
    Check(isfinite(toolbarView.bounds.origin.y),@"Toolbar origin is invalid");
    NSRect tabRow=[Strip(window) convertRect:Strip(window).bounds toView:nil];
    NSRect navAxis=[back convertRect:back.bounds toView:nil];
    Check(fabs(NSMidY(navAxis)-(NSMinY(tabRow)-FIGeometry().toolbarHeight/2))<.5,@"Native toolbar controls do not share the row axis");
    Check(fabs(NSHeight(modes.bounds)-FIGeometry().controlHeight)<.5,[NSString stringWithFormat:@"Native view-mode control has the wrong height: %@",NSStringFromRect(modes.bounds)]);
    for (NSString *density in @[@"compact",@"comfortable",@"default",@"unknown"]) {
        CFPreferencesSetAppValue(CFSTR("interfaceDensity"),(__bridge CFStringRef)density,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        FIApplyPreferences(); Settle(); VerifyGeometry(window);
        Check(NSEqualRects(window.frame,originalFrame),@"Changing interface density resized the outer window");
        for (NSString *shape in @[@"chromium",@"compact",@"capsule",@"slanted",@"rounded"]) {
            CFPreferencesSetAppValue(CFSTR("tabShape"),(__bridge CFStringRef)shape,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences(); Settle(); VerifyGeometry(window);
        }
        NSRect rail=[Strip(window) convertRect:Strip(window).bounds toView:nil];
        NSRect control=[back convertRect:back.bounds toView:nil];
        Check(fabs(NSMidY(control)-(NSMinY(rail)-FIGeometry().toolbarHeight/2))<.5,@"Density change misaligned native navigation");
        for (NSView *tab in [Strip(window) valueForKey:@"tabs"]) {
            NSView *icon=[tab valueForKey:@"iconView"];
            NSView *close=[tab valueForKey:@"closeButton"];
            NSTextField *label=[tab valueForKey:@"label"];
            Check(fabs(NSHeight(tab.bounds)-FIGeometry().tabHeight)<.5,@"Tab top inset/height incorrect");
            Check(NSEqualSizes(icon.frame.size,NSMakeSize(16,16)),@"Folder icon dimensions incorrect");
            Check(NSEqualSizes(close.frame.size,NSMakeSize(24,24)),@"Close hit target dimensions incorrect");
            Check(fabs(label.font.pointSize-13)<.01,@"Tab label font size incorrect");
            Check(fabs(NSMidY(icon.frame)-NSMidY(close.frame))<.01,@"Tab icon and close control axes differ");
        }
    }
    CFPreferencesSetAppValue(CFSTR("interfaceDensity"),CFSTR("default"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    CFPreferencesSetAppValue(CFSTR("tabShape"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    FIApplyPreferences(); Settle();
    NSRect targetRect=[back convertRect:back.bounds toView:nil];
    NSPoint lowerHit=NSMakePoint(NSMidX(targetRect),NSMinY(targetRect)+2);
    NSView *frameRoot=back.window.contentView.superview;
    NSView *hit=[frameRoot hitTest:lowerHit];
    Check(hit==back || [hit isDescendantOf:back],@"Reserved toolbar padding blocks native control input");
    Check(NSHeight(back.visibleRect)>=FIGeometry().controlHeight-.5,@"Native navigation is clipped by the resized header");
    NSRect insetNavigation=[back convertRect:back.bounds toView:nil];
    FITestViewModeControl *modeControl=(FITestViewModeControl *)modes;
    NSUInteger sizeWrites=modeControl.sizeWrites, styleWrites=modeControl.styleWrites;
    for (NSInteger refresh=0; refresh<10; refresh++) { FIAttachTabStrip(window); Settle(); }
    Check(NSEqualRects([back convertRect:back.bounds toView:nil],insetNavigation),@"Toolbar top inset accumulates on refresh");
    Check(modeControl.sizeWrites==sizeWrites && modeControl.styleWrites==styleWrites,@"Stock toolbar refresh repeatedly rebuilt native controls");
    Check([modeControl imageForSegment:0]!=nil,@"Stock toolbar lost the first view-mode icon");
    [[NSFileManager defaultManager] createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:NULL];
    Snapshot(window,@"stock-navigation-wide.png",output);
    NSView *activeTab=[[Strip(window) valueForKey:@"tabs"] firstObject];
    NSRect activeRect=[activeTab convertRect:activeTab.bounds toView:nil];
    Check(!NSIsEmptyRect(activeTab.visibleRect),@"The tab scroll view clipped its document");
    NSString *imagePath=[output stringByAppendingPathComponent:@"stock-navigation-wide.png"];
    NSView *sidebarColumn=((NSSplitViewController *)window.contentViewController).splitViewItems.firstObject.viewController.view;
    NSRect seamSidebar=[sidebarColumn convertRect:sidebarColumn.bounds toView:nil];
    CGFloat seamX=MAX(NSMidX(activeRect),NSMaxX(seamSidebar)+8);
    NSColor *tabEdge=SampleBackground(window,imagePath,NSMakePoint(seamX,NSMinY(activeRect)+1));
    NSColor *toolbarEdge=SampleBackground(window,imagePath,NSMakePoint(seamX,NSMinY(activeRect)-1));
    Check(ColorDifference(tabEdge,toolbarEdge)<.02,@"Active tab has a visible seam against the toolbar");
    window.title=@"Renamed project"; FIAttachTabStrip(window);
    Check([((NSTextField *)title).stringValue isEqual:window.title],@"Folder title did not update after navigation");
    for (NSNumber *width in @[@800,@640,@520]) {
        NSRect frame=window.frame; frame.size.width=width.doubleValue; [window setFrame:frame display:YES];
        FIAttachTabStrip(window); Settle(); FIAttachTabStrip(window);
        if (!title.isHidden) {
            NSRect titleRect=[title convertRect:title.bounds toView:nil];
            NSRect modesRect=[modes convertRect:modes.bounds toView:nil];
            Check(NSMaxX(titleRect)<=NSMinX(modesRect)-8,@"Folder title collides with controls after narrowing");
        }
    }
    Snapshot(window,@"stock-navigation-narrow.png",output);
    [window setFrame:originalFrame display:YES]; Settle();
    NSWindow *sibling=[[FITestBrowserWindow alloc] initWithContentRect:originalFrame
        styleMask:window.styleMask backing:NSBackingStoreBuffered defer:NO];
    sibling.releasedWhenClosed=NO; sibling.title=@"Fullscreen companion";
    AddSidebar(sibling);
    sibling.toolbar=[[FISharedToolbar alloc] initWithIdentifier:@"FinderiumRegression.FullscreenCompanion"];
    sibling.toolbar.delegate=delegate;
    sibling.toolbar.displayMode=NSToolbarDisplayModeIconOnly;
    [sibling setFrame:originalFrame display:NO];
    FIAttachTabStrip(sibling);
    [window.tabGroup addWindow:sibling];
    window.tabGroup.selectedWindow=window;
    SetFullscreen(window,YES);
    VerifyGeometry(window);
    Check(fabs(NSHeight(FINativeToolbarView(window).window.frame)-FIGeometry().tabBarHeight-FIGeometry().toolbarHeight)<.5,
        @"Fullscreen retained an empty native tab-row reservation");
    NSView *fullscreenTab=[[Strip(window) valueForKey:@"tabs"] firstObject];
    Check([fullscreenTab accessibilityPerformPress],@"Fullscreen tab selection used the toolbar host instead of the Finder tab group");
    SetFullscreen(window,NO);
    [window.tabGroup removeWindow:sibling];
    [sibling close];
    VerifyGeometry(window);
    Check(NSEqualRects(window.frame,originalFrame),@"Fullscreen changed the restored outer frame");
    SetFlag(@"serviceEnabled",NO); FIApplyPreferences(); Settle();
    Check(NSEqualPoints(toolbarView.bounds.origin,NSZeroPoint),@"Stopping did not restore the toolbar origin");
    Check(Find(window.contentView.superview,@"FinderiumFolderTitle")==nil && window.toolbarStyle==NSWindowToolbarStyleUnified,@"Stop did not restore the stock toolbar");
    Check(NSHeight(modes.frame)>=stockHeight-.5,[NSString stringWithFormat:@"Stop did not restore stock icon metrics: size=%lu height=%.1f original=%.1f",(unsigned long)((NSControl *)modes).controlSize,NSHeight(modes.frame),stockHeight]);
    [window close];
    NSLog(@"Toolbar: larger default glyphs, leading back/forward and folder title, trailing tools, narrow layout and restoration passed");
}

static void TestStableToolbarOrigin(NSWindow *window) {
    NSView *toolbar=FINativeToolbarView(window);
    Check(toolbar!=nil,@"Toolbar-origin regression fixture has no toolbar");
    FIAttachTabStrip(window); Settle();
    Class cls=toolbar.class;
    SEL setter=@selector(setBoundsOrigin:);
    Method method=class_getInstanceMethod(cls,setter);
    IMP original=method_getImplementation(method);
    __block NSUInteger changes=0;
    IMP probe=imp_implementationWithBlock(^(NSView *view,NSPoint origin) {
        if (view==toolbar && !NSEqualPoints(view.bounds.origin,origin)) changes++;
        ((void (*)(id,SEL,NSPoint))original)(view,setter,origin);
    });
    class_replaceMethod(cls,setter,probe,method_getTypeEncoding(method));
    @try {
        NSPoint aligned=toolbar.bounds.origin;
        for (NSUInteger i=0;i<8;i++) { FIAttachTabStrip(window); Settle(); }
        Check(changes==0,[NSString stringWithFormat:@"Unchanged chrome reset the toolbar origin %lu times",(unsigned long)changes]);
        Check(NSEqualPoints(toolbar.bounds.origin,aligned),@"Stable toolbar alignment drifted");
    } @finally {
        class_replaceMethod(cls,setter,original,method_getTypeEncoding(method));
        imp_removeBlock(probe);
    }
}

static void TestChromiumPalette(void) {
    NSDictionary *expected=@{@"Tab strip":@"#202124",@"Active tab":@"#35363A",@"Inactive tab":@"#202124",@"Tab hover":@"#2D2E31",
        @"Toolbar":@"#35363A",@"Sidebar":@"#292A2D",@"Sidebar selection":@"#414247",@"Content":@"#202124",
        @"Alternating row":@"#292A2D",@"Search field":@"#202124",@"Toolbar button":@"#414247",@"Separator":@"#3C4043",
        @"Window border":@"#525357",@"Primary text":@"#F1F3F4",@"Secondary text":@"#9AA0A6",@"Inactive text":@"#BDC1C6",
        @"Disabled text":@"#5F6368",@"Accent":@"#8AB4F8",@"Selection":@"#394B66"};
    Check([FIPaletteCatalog()[@"chromium"] isEqual:expected] && FIPaletteIsFlat(@"chromium"),@"Chromium colors or effects metadata mismatch");
    CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    CFPreferencesSetAppValue(CFSTR("tabDesign"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    SetFlag(@"serviceEnabled",YES); SetFlag(@"tabsEnabled",YES);
    SetFlag(@"alternativeAppearanceEnabled",NO);
    SetFlag(@"clearGlassEnabled",YES);
    Check(FIFlag(@"clearGlassEnabled",NO),@"Flat palettes block explicit transparency");
    SetFlag(@"clearGlassEnabled",NO);
    NSArray *effects=@[@"liquidGlassEnabled",@"contentTintEnabled",@"toolbarTintEnabled"];
    for (NSString *key in effects) {
        SetFlag(key,YES);
        Check(!FIFlag(key,YES),@"Chromium enabled an incompatible effect");
        id stored=CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,(__bridge CFStringRef)FIFinderiumPreferencesSuite));
        Check([stored boolValue],@"Chromium overwrote the effect preference for other themes");
    }
    NSAppearance *originalAppAppearance=NSApp.appearance;
    NSWindow *window=[[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    NSAppearance *originalWindowAppearance=window.appearance;
    AddSidebar(window);
    FITestToolbar *delegate=[FITestToolbar new];
    NSToolbar *toolbar=[[NSToolbar alloc] initWithIdentifier:@"FinderiumRegression.Chromium"];
    toolbar.delegate=delegate;
    window.toolbar=toolbar;
    [window.contentView.superview layoutSubtreeIfNeeded];
    NSTableView *table=(NSTableView *)Find(window.contentView,@"FITestNSTableView");
    NSTableRowView *selected=[table rowViewAtRow:1 makeIfNecessary:YES];
    NSTableViewSelectionHighlightStyle nativeStyle=selected.selectionHighlightStyle;
    NSSearchField *search=nil;
    for (NSToolbarItem *item in toolbar.items) if ([item isKindOfClass:NSSearchToolbarItem.class]) search=((NSSearchToolbarItem *)item).searchField;
    Check(search!=nil,@"Chromium test search toolbar item missing");
    BOOL nativeBezeled=search.isBezeled, nativeBordered=search.isBordered, nativeDraws=search.drawsBackground;
    NSColor *nativeSearchBackground=search.backgroundColor;
    FITestViewModeControl *viewModes=nil;
    NSButton *back=nil;
    for (NSToolbarItem *item in toolbar.items) {
        if ([item.view isKindOfClass:FITestViewModeControl.class]) viewModes=(FITestViewModeControl *)item.view;
        if ([item.itemIdentifier isEqual:@"com.apple.finder.BACK"]) back=(NSButton *)item.view;
    }
    Check(viewModes.segmentCount==4 && back!=nil,@"Native four-icon toolbar fixture missing");
    viewModes.selectedSegment=1; // The disappearing icon is the unselected first segment.
    NSSegmentStyle nativeSegmentStyle=viewModes.segmentStyle;
    BOOL nativeBackBorder=back.isBordered;
    NSImage *nativeFirstImage=[viewModes imageForSegment:0];
    NSColor *nativeSegmentBezel=viewModes.selectedSegmentBezelColor;
    for (NSAppearanceName mode in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]) {
        NSApp.appearance=[NSAppearance appearanceNamed:mode];
        FIApplyPreferences();
        Check([[window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua],@"Chromium followed system light mode");
        Check(window.isOpaque && fabs(FIBackgroundOpacity()-1)<.001 && !FITransparentBackground(),@"Chromium was translucent");
        Check(ColorDifference(table.backgroundColor,FIPaletteColor(@"chromium",@"Content"))<.001,@"Chromium content color mismatch");
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast)
            Check(ColorDifference(selected.backgroundColor,FIPaletteColor(@"chromium",@"Alternating row"))<.001,@"Selection was baked into the row background");
        Check(search.isBezeled==nativeBezeled && search.isBordered==nativeBordered && search.drawsBackground==nativeDraws &&
            [search.backgroundColor isEqual:nativeSearchBackground],@"Chromium changed managed search properties");
        Check(viewModes.segmentStyle==nativeSegmentStyle && back.isBordered==nativeBackBorder,@"Chromium changed native toolbar bezels or segment style");
        Check(viewModes.selectedSegmentBezelColor==nativeSegmentBezel || [viewModes.selectedSegmentBezelColor isEqual:nativeSegmentBezel],@"Chromium overrode native segment validation styling");
        NSImage *defaultFirstImage=[viewModes imageForSegment:0];
        NSSize defaultGlyphSize=defaultFirstImage.size;
        Check(defaultFirstImage!=nil,@"Chromium lost the default first view-mode icon");
        Settle();
        NSUInteger writes=viewModes.styleWrites;
        NSRect nativeModeFrame=viewModes.frame;
        NSView *nativeModeParent=viewModes.superview;
        for (NSInteger refresh=0; refresh<12; refresh++) { FIApplyPreferences(); Settle(); }
        Check(viewModes.styleWrites==writes,@"Theme refresh repeatedly rebuilt the native view-mode cell");
        Check(viewModes.selectedSegment==1 && [viewModes imageForSegment:0]==defaultFirstImage,@"First view-mode icon disappeared or the selected mode changed after repeated refresh");
        Check(NSEqualRects(viewModes.frame,nativeModeFrame) && viewModes.superview==nativeModeParent,@"Theme refresh moved or reparented native view-mode controls");
        TestStableToolbarOrigin(window);
        for (NSNumber *scale in @[@80,@100,@125,@100]) {
            CFPreferencesSetAppValue(CFSTR("toolbarIconScalePercent"),(__bridge CFNumberRef)scale,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            for (NSInteger refresh=0; refresh<4; refresh++) FIApplyPreferences();
            Check(viewModes.segmentStyle==nativeSegmentStyle,@"Icon size reset the native view-mode style");
            for (NSInteger index=0; index<4; index++) {
                NSImage *image=[viewModes imageForSegment:index];
                Check(image!=nil && image.size.width>0 && image.size.height>0,@"A view-mode icon disappeared during icon resizing");
            }
        }
        Check(NSEqualSizes([viewModes imageForSegment:0].size,defaultGlyphSize),@"100% reset did not restore the default glyph size");
        Check(Find(window.contentView.superview,@"FinderiumPaletteDecoration")!=nil,@"Chromium window border missing");
        NSView *tab=[[Strip(window) valueForKey:@"tabs"] firstObject];
        Check(tab!=nil,@"Chromium tab missing");
        NSEvent *hover=[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSZeroPoint modifierFlags:0 timestamp:0
            windowNumber:window.windowNumber context:nil eventNumber:0 trackingNumber:0 userData:NULL];
        [tab setValue:@NO forKey:@"selected"]; [tab mouseEntered:hover];
        CAGradientLayer *fill=[tab valueForKey:@"fillLayer"];
        Check(ColorDifference([NSColor colorWithCGColor:(__bridge CGColorRef)fill.colors.firstObject],FIPaletteColor(@"chromium",@"Tab hover"))<.001,@"Chromium hover color mismatch");
        Check(ColorDifference(((NSTextField *)[tab valueForKey:@"label"]).textColor,FIPaletteColor(@"chromium",@"Inactive text"))<.001,@"Chromium inactive tab text color mismatch");
        [tab mouseExited:hover]; [tab setValue:@YES forKey:@"selected"];
        Check(ColorDifference([NSColor colorWithCGColor:(__bridge CGColorRef)fill.colors.firstObject],FIPaletteColor(@"chromium",@"Active tab"))<.001,@"Chromium active tab color mismatch");
    }
    SetFlag(@"serviceEnabled",NO); FIApplyPreferences();
    Check([viewModes imageForSegment:0]==nativeFirstImage,@"Stopping did not restore the original view-mode image");
    Check(window.appearance==originalWindowAppearance && selected.selectionHighlightStyle==nativeStyle,@"Stop did not restore native appearance and selection");
    Check(search.isBezeled==nativeBezeled && [search.backgroundColor isEqual:nativeSearchBackground],@"Stop did not restore native search field");
    Check(Find(window.contentView.superview,@"FinderiumPaletteDecoration")==nil,@"Stop left custom Chromium backgrounds or border behind");
    [window close]; NSApp.appearance=originalAppAppearance;
    for (NSString *key in effects) SetFlag(key,NO);
    NSLog(@"Chromium: palette, four view-mode icons, delayed refresh, native toolbar styles, 80/100/125%% sizes, search and restoration passed");
}

static NSColor *DrawSelectionColor(NSTableRowView *row) {
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:MAX(1,(NSInteger)ceil(NSWidth(row.bounds))) pixelsHigh:MAX(1,(NSInteger)ceil(NSHeight(row.bounds)))
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    [[NSColor colorWithSRGBRed:.3 green:.3 blue:.3 alpha:1] setFill]; NSRectFill(row.bounds);
    [row drawSelectionInRect:row.bounds];
    [NSGraphicsContext restoreGraphicsState];
    return [[bitmap colorAtX:bitmap.pixelsWide/2 y:bitmap.pixelsHigh/2] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
}

static void TestFrostedLavenderPalette(void) {
    NSDictionary *expected = @{@"Tab strip":@"#D6D6EC",@"Active tab":@"#F5F5FA",@"Inactive tab":@"#CED0E7",
        @"Toolbar":@"#E0E2ED",@"Sidebar":@"#DFE0F2",@"Sidebar bottom":@"#DDD2E9",@"Selection":@"#C4C5D6",
        @"Content":@"#FCFCFD",@"Alternating row":@"#EFF0F3",@"Separator":@"#D8D9E2",@"Primary text":@"#17171C",
        @"Secondary text":@"#62636E",@"Accent":@"#007AFF"};
    Check([FIPaletteCatalog()[@"classicLightRU"] isEqual:expected], @"Frosted Lavender colors differ from the requested palette");
    SetFlag(@"serviceEnabled",YES); SetFlag(@"tabsEnabled",YES);
    SetFlag(@"clearGlassEnabled",NO); SetFlag(@"liquidGlassEnabled",NO); SetFlag(@"contentTintEnabled",NO);
    NSWindow *window = [[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(0,0,1000,400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    AddSidebar(window);
    [window.contentView.superview layoutSubtreeIfNeeded];
    NSTableView *table = (NSTableView *)Find(window.contentView,@"FITestNSTableView");
    Check(table != nil,@"Palette test file table missing");
    NSTableRowView *selected = [table rowViewAtRow:1 makeIfNecessary:YES];
    NSTableRowView *alternate = [table rowViewAtRow:5 makeIfNecessary:YES];
    NSTableViewSelectionHighlightStyle nativeStyle = selected.selectionHighlightStyle;
    NSTextField *primary = [NSTextField labelWithString:@"File name"];
    NSTextField *secondary = [NSTextField labelWithString:@"File metadata"];
    primary.textColor = NSColor.labelColor; secondary.textColor = NSColor.secondaryLabelColor;
    [window.contentView addSubview:primary]; [window.contentView addSubview:secondary];
    for (NSNumber *legacy in @[@NO,@YES]) {
        SetFlag(@"alternativeAppearanceEnabled",legacy.boolValue);
        CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("classicLightRU"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        CFPreferencesSetAppValue(CFSTR("tabDesign"),CFSTR("classicLightRU"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        FIApplyPreferences();
        Check([table.selectedRowIndexes containsIndex:1],@"Palette changed the native selection");
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
            Check(selected.selectionHighlightStyle == nativeStyle,@"Custom selection was not applied");
            Check(ColorDifference(selected.backgroundColor,FIPaletteColor(@"classicLightRU",@"Alternating row"))<.001,@"Selection was baked into the row background");
            Check(ColorDifference(primary.textColor,FIPaletteColor(@"classicLightRU",@"Primary text"))<.001,@"Primary text color mismatch");
            Check(ColorDifference(secondary.textColor,FIPaletteColor(@"classicLightRU",@"Secondary text"))<.001,@"Secondary text color mismatch");
        }
        Check(ColorDifference(alternate.backgroundColor,FIPaletteColor(@"classicLightRU",@"Alternating row"))<.001,@"Alternating row color mismatch");
        CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("pearl"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        FIApplyPreferences();
        Check(selected.selectionHighlightStyle == nativeStyle,@"Theme switch did not restore native selection rendering");
        Check([primary.textColor isEqual:NSColor.labelColor] && [secondary.textColor isEqual:NSColor.secondaryLabelColor],@"Theme switch did not restore native text colors");
    }
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:5] byExtendingSelection:NO];
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
        CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("classicLightRU"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        FIApplyPreferences();
        Check(ColorDifference(DrawSelectionColor(alternate),FIPaletteColor(@"classicLightRU",@"Selection"))<.01,
            @"First selection draw used the system accent instead of the theme");
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        Check(ColorDifference(DrawSelectionColor(selected),FIPaletteColor(@"classicLightRU",@"Selection"))<.01,
            @"New selection needs a chrome refresh before displaying the theme");
        Check(ColorDifference(DrawSelectionColor(alternate),[NSColor colorWithSRGBRed:.3 green:.3 blue:.3 alpha:1])<.02,
            @"Deselected row still draws a theme selection");
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:5] byExtendingSelection:NO];
    }
    FIRefreshTableSelection(table);
    Check(!selected.isSelected && alternate.isSelected,@"Native selection did not change immediately");
    Check(selected.selectionHighlightStyle==nativeStyle,@"Deselected row retained a custom selection style");
    SetFlag(@"serviceEnabled",NO); FIApplyPreferences();
    [window close];
    NSLog(@"Frosted Lavender: all 13 colors, both renderers, rows, text, selection and native restoration passed");
}

static BOOL IconImagesMatch(NSImage *a, NSImage *b) {
    if (!a || !b) return a==b;
    NSMutableArray<NSBitmapImageRep *> *images=[NSMutableArray array];
    for (NSImage *image in @[a,b]) {
        NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:32
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
        [image drawInRect:NSMakeRect(0,0,32,32) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
        [NSGraphicsContext restoreGraphicsState];
        [images addObject:bitmap];
    }
    for (NSInteger y=8;y<=24;y+=8) for (NSInteger x=8;x<=24;x+=8)
        if (ColorDifference([images[0] colorAtX:x y:y],[images[1] colorAtX:x y:y])>.06) return NO;
    return YES;
}

static void TestToolbarIconSizing(void) {
    SetFlag(@"serviceEnabled", YES);
    NSImage *originalApplicationIcon=NSApp.applicationIconImage;
    NSString *projectRoot=[[[@__FILE__ stringByDeletingLastPathComponent] stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
    NSImage *replacementIcon=[[NSImage alloc] initWithContentsOfFile:[projectRoot stringByAppendingPathComponent:@"icon/icon.png"]];
    NSImage *otherIcon=[NSImage imageWithSystemSymbolName:@"star.fill" accessibilityDescription:nil];
    FIUpdateFinderApplicationIcon(replacementIcon,YES);
    Check(IconImagesMatch(NSApp.applicationIconImage,replacementIcon),@"Finder icon preference did not apply its image");
    FIUpdateFinderApplicationIcon(otherIcon,YES);
    Check(IconImagesMatch(NSApp.applicationIconImage,replacementIcon),@"Repeated refresh replaced the icon's original restore point");
    FIUpdateFinderApplicationIcon(nil,NO);
    Check(IconImagesMatch(NSApp.applicationIconImage,originalApplicationIcon),@"Disabling Finder icon replacement did not restore the original image");
    FIUpdateFinderApplicationIcon(replacementIcon,YES);
    SetFlag(@"serviceEnabled",NO); FIApplyPreferences();
    Check(IconImagesMatch(NSApp.applicationIconImage,originalApplicationIcon),@"Stopping service retained the replacement Finder icon");
    SetFlag(@"serviceEnabled",YES);
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0,0,420,40)];
    NSImage *original = [[NSImage imageWithSystemSymbolName:@"square.grid.2x2" accessibilityDescription:@"Views"] copy];
    original.size = NSMakeSize(16,16);
    NSButton *button = [NSButton buttonWithImage:original target:nil action:@selector(copy:)];
    button.frame = NSMakeRect(0,0,32,28);
    button.imageScaling = NSImageScaleProportionallyDown;
    [root addSubview:button];
    NSRect frame = button.frame;
    SEL action = button.action;
    NSRect nativeImageRect = [button.cell imageRectForBounds:button.bounds];
    FIApplyToolbarIconScale(root, 1.25);
    Check(button.image.size.width > 16 && button.image.size.width <= 24, @"Toolbar image did not grow within its cell");
    Check(NSWidth([button.cell imageRectForBounds:button.bounds]) > NSWidth(nativeImageRect), @"Native button drawing geometry did not grow");
    Check(NSEqualSizes(original.size,NSMakeSize(16,16)), @"Shared original image was mutated");
    NSSize enlarged = button.image.size;
    for (NSInteger i=0; i<10; i++) FIApplyToolbarIconScale(root,1.25);
    Check(NSEqualSizes(button.image.size,enlarged), @"Repeated layout accumulated icon scaling");
    FIApplyToolbarIconScale(root,.8);
    Check(button.image.size.width < 16, @"Toolbar image did not shrink");
    button.frame = NSMakeRect(0,0,18,18);
    FIApplyToolbarIconScale(root,1.25);
    Check(button.image.size.width <= 10 && button.image.size.height <= 12, @"Narrow button icon overflowed");
    NSRect narrowImageRect = [button.cell imageRectForBounds:button.bounds];
    Check(NSWidth(narrowImageRect) <= NSWidth(button.bounds) && NSHeight(narrowImageRect) <= NSHeight(button.bounds), @"Narrow native symbol drawing overflowed its button");
    button.frame = frame;
    FIApplyToolbarIconScale(root,10);
    Check(NSEqualSizes(button.image.size,enlarged), @"Invalid scale bypassed bounds or resize lost the original size");
    FIApplyToolbarIconScale(root,1);
    Check(button.image == original, @"100% did not restore the native image");
    Check(NSEqualRects(frame,button.frame) && button.action == action, @"Sizing changed native geometry or command");

    NSSegmentedControl *segments = [NSSegmentedControl segmentedControlWithImages:@[original,original]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:@selector(copy:)];
    segments.frame = NSMakeRect(40,0,80,28);
    [segments setWidth:40 forSegment:0]; [segments setWidth:40 forSegment:1];
    segments.selectedSegment = 1;
    [root addSubview:segments];
    FIApplyToolbarIconScale(root,1.25);
    Check([segments imageForSegment:0].size.width > 16, @"Segmented toolbar images did not grow");
    NSImageSymbolConfiguration *preserved=[segments imageForSegment:0].symbolConfiguration;
    Check(preserved==original.symbolConfiguration || [preserved isEqual:original.symbolConfiguration],
        @"Segment sizing changed native symbol metrics and can clip the SwiftUI toolbar picker");
    Check(segments.selectedSegment == 1 && [segments widthForSegment:0] == 40, @"Sizing changed view mode or segment geometry");
    [segments setWidth:20 forSegment:0];
    FIApplyToolbarIconScale(root,1.25);
    Check([segments imageForSegment:0].size.width <= 8, @"Narrow segment image overflowed");
    FIApplyToolbarIconScale(root,1);
    Check([segments imageForSegment:0] == original && [segments imageForSegment:1] == original, @"Segment reset lost the original images");

    NSImage *replacement = [[NSImage imageWithSystemSymbolName:@"list.bullet" accessibilityDescription:@"List"] copy];
    replacement.size = NSMakeSize(16,16);
    FIApplyToolbarIconScale(root,1.25);
    button.image = replacement;
    FIApplyToolbarIconScale(root,1.25);
    FIApplyToolbarIconScale(root,1);
    Check(button.image == replacement, @"Reset reverted Finder's newer icon");

    for (NSNumber *input in @[@100000,@-10,@100]) {
        CFPreferencesSetAppValue(CFSTR("toolbarIconScalePercent"), (__bridge CFNumberRef)input,
            (__bridge CFStringRef)FIFinderiumPreferencesSuite);
        CGFloat expected = input.doubleValue > 125 ? 1.25 : input.doubleValue < 80 ? .8 : 1;
        Check(fabs(FIToolbarIconScale()-expected)<.001, @"Stored icon scale was not bounded");
    }
    FIApplyToolbarIconScale(root,1.25);
    SetFlag(@"serviceEnabled",NO);
    FIApplyPreferences();
    Check(button.image == replacement && [segments imageForSegment:0] == original, @"Stopping service did not restore toolbar icons");
    CFPreferencesSetAppValue(CFSTR("toolbarIconScalePercent"),NULL,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    SetFlag(@"serviceEnabled",YES);
    NSLog(@"Toolbar icon sizing: native rendering geometry, bounded scale, narrow controls, reset, dynamic images and stop passed");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        if (argc > 1 && [@(argv[1]) isEqualToString:@"--sidebar-header-only"]) {
            @try { TestSidebarHeaderRegression(argc>2 ? @(argv[2]) : NSTemporaryDirectory()); return 0; }
            @catch (NSException *exception) { NSLog(@"Sidebar header test failed: %@",exception.reason); return 1; }
        }
        if (argc > 1 && [@(argv[1]) isEqualToString:@"--stock-layout-only"]) {
            @try { TestStockToolbarLayout(argc>2 ? @(argv[2]) : NSTemporaryDirectory()); return 0; }
            @catch (NSException *exception) { NSLog(@"Stock toolbar test failed: %@",exception.reason); return 1; }
        }
        if (argc > 1 && [@(argv[1]) isEqualToString:@"--chromium-only"]) {
            @try { TestChromiumPalette(); return 0; }
            @catch (NSException *exception) { NSLog(@"Chromium test failed: %@",exception.reason); return 1; }
        }
        if (argc > 1 && [@(argv[1]) isEqualToString:@"--palette-only"]) {
            @try { TestFrostedLavenderPalette(); return 0; }
            @catch (NSException *exception) { NSLog(@"Palette test failed: %@",exception.reason); return 1; }
        }
        if (argc > 1 && [@(argv[1]) isEqualToString:@"--toolbar-icons-only"]) {
            @try { TestToolbarIconSizing(); return 0; }
            @catch (NSException *exception) { NSLog(@"Toolbar icon test failed: %@",exception.reason); return 1; }
        }
        BOOL idleOnly = argc > 1 && [@(argv[1]) isEqualToString:@"--idle-only"];
        BOOL addressOnly = argc > 1 && [@(argv[1]) isEqualToString:@"--address-only"];
        NSString *output = argc > 1 && !idleOnly && !addressOnly ? @(argv[1]) : NSTemporaryDirectory();
        [[NSFileManager defaultManager] createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:NULL];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"NSToolbar Configuration FinderiumRegression.SharedBrowser"];
        SetFlag(@"toolbarTintEnabled",NO);
        SetFlag(@"alternativeAppearanceEnabled",NO);
        SetFlag(@"serviceEnabled", YES);
        SetFlag(@"tabsEnabled", YES);
        SetFlag(@"hideNativeTabBar", YES);
        SetFlag(@"compactTabs", NO);
        SetFlag(@"tabColorsEnabled",NO);
        SetFlag(@"clearGlassEnabled",NO);
        SetFlag(@"liquidGlassEnabled",NO);
        SetFlag(@"contentTintEnabled",NO);
        CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        CFPreferencesSetAppValue(CFSTR("tabDesign"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        NSMutableArray<NSWindow *> *windows = [NSMutableArray array];
        FITestToolbar *delegate = [FITestToolbar new];
        @try {
            TestDiskImageShoulder();
            TestIdlePollingFixture();
            if (idleOnly) {
                FIApplyPreferences();
                NSDictionary *before = [NSFileManager.defaultManager attributesOfItemAtPath:FIStatusPath error:NULL];
                FIApplyPreferences();
                NSDictionary *after = [NSFileManager.defaultManager attributesOfItemAtPath:FIStatusPath error:NULL];
                Check(before && [before[NSFileSystemFileNumber] isEqual:after[NSFileSystemFileNumber]] &&
                    [before[NSFileModificationDate] isEqual:after[NSFileModificationDate]],
                    @"Unchanged service status was rewritten");
                NSLog(@"PASS: idle polls skip chrome refresh, navigation/title/show refresh, hidden windows skip work, unchanged status skips disk writes");
                return 0;
            }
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
            FIAttachTabStrip(host); Settle();
            TestAddressBar(host);
            if (addressOnly) return 0;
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
            Check(NSMinX(collapsedRow)<=NSMinX(expandedRow)+.5,@"Collapsing the sidebar moved tabs away from the traffic lights");
            split.splitViewItems.firstObject.collapsed = NO;
            VerifyGeometry(host);
            for (NSAppearanceName theme in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
                host.appearance = [NSAppearance appearanceNamed:theme];
                [host makeKeyAndOrderFront:nil];
                Settle();
                FIAttachTabStrip(host); Settle();
                NSString *shot=[theme isEqual:NSAppearanceNameAqua] ? @"chrome-light.png" : @"chrome-dark.png";
                Snapshot(host,shot,output);
                NSRect rail=[Strip(host) convertRect:Strip(host).bounds toView:nil];
                NSColor *left=SampleBackground(host,[output stringByAppendingPathComponent:shot],NSMakePoint(NSMinX(rail)-.25,NSMaxY(rail)-3));
                NSColor *right=SampleBackground(host,[output stringByAppendingPathComponent:shot],NSMakePoint(NSMinX(rail)+2,NSMaxY(rail)-3));
                Check(ColorDifference(left,right)<.03,@"Traffic lights have a different rail background");
                SetFlag(@"toolbarTintEnabled",YES);
                CFPreferencesSetAppValue(CFSTR("toolbarTintPercent"),(__bridge CFNumberRef)@100,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences(); Settle();
                NSString *tinted=[theme isEqual:NSAppearanceNameAqua] ? @"chromium-light-toolbar.png" : @"chromium-dark-toolbar.png";
                Snapshot(host,tinted,output);
                NSColor *toolbar=SampleBackground(host,[output stringByAppendingPathComponent:tinted],ToolbarBackgroundPoint(host,500));
                CGFloat luminance=toolbar.redComponent*.2126+toolbar.greenComponent*.7152+toolbar.blueComponent*.0722;
                Check(luminance<.4,@"Chromium toolbar must remain dark in both system appearances");
                NSView *activeTab=[[Strip(host) valueForKey:@"tabs"] firstObject];
                CAGradientLayer *activeFill=[activeTab valueForKey:@"fillLayer"];
                NSColor *activeBottom=[[NSColor colorWithCGColor:(__bridge CGColorRef)activeFill.colors.lastObject] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                CGFloat bottomLight=activeBottom.redComponent*.2126+activeBottom.greenComponent*.7152+activeBottom.blueComponent*.0722;
                Check(bottomLight<.4,@"Chromium active tab must remain dark in both system appearances");
                SetFlag(@"toolbarTintEnabled",NO); FIApplyPreferences(); Settle();
            }
            // Check the paint boundary before the lengthy palette/snapshot scenarios.
            CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("obsidian"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            SetFlag(@"alternativeAppearanceEnabled",YES);
            FIApplyPreferences(); Settle();
            VerifyAlternativeSidebarPainting(host);
            CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("candy"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            NSView *nativeSidebar=((NSSplitViewController *)host.contentViewController).splitViewItems.firstObject.viewController.view;
            NSView *sidebarTint=Find(nativeSidebar,@"FinderiumSidebarTint");
            FITestSidebarBackground *opaqueBackground=[[FITestSidebarBackground alloc] initWithFrame:sidebarTint.superview.bounds];
            opaqueBackground.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
            NSView *firstNativeItem=nil;
            for (NSView *child in nativeSidebar.subviews) if ([child.identifier isEqualToString:@"sidebarFirstItem"]) firstNativeItem=child;
            [nativeSidebar addSubview:opaqueBackground positioned:NSWindowBelow relativeTo:firstNativeItem];
            FIApplyPreferences(); Settle();
            Snapshot(host,@"sidebar-candy-opaque-background.png",output);
            NSPoint sample=[nativeSidebar convertPoint:NSMakePoint(80,60) toView:nil];
            NSColor *color=SampleBackground(host,[output stringByAppendingPathComponent:@"sidebar-candy-opaque-background.png"],sample);
            CGFloat chroma=MAX(color.redComponent,MAX(color.greenComponent,color.blueComponent))-MIN(color.redComponent,MIN(color.greenComponent,color.blueComponent));
            Check(chroma>.05,@"Opaque native sidebar background hides the theme tint");
            NSColor *black=SampleBackground(host,[output stringByAppendingPathComponent:@"sidebar-candy-opaque-background.png"],[nativeSidebar convertPoint:NSMakePoint(25,25) toView:nil]);
            NSColor *white=SampleBackground(host,[output stringByAppendingPathComponent:@"sidebar-candy-opaque-background.png"],[nativeSidebar convertPoint:NSMakePoint(45,25) toView:nil]);
            Check(MAX(black.redComponent,MAX(black.greenComponent,black.blueComponent))<.05 && MIN(white.redComponent,MIN(white.greenComponent,white.blueComponent))>.95,@"Sidebar tint reduces native text contrast");
            [opaqueBackground removeFromSuperview];
            SetFlag(@"alternativeAppearanceEnabled",NO);
            CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences(); Settle();
            SetFlag(@"serviceEnabled",NO); FIApplyPreferences(); Settle();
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
            SetFlag(@"serviceEnabled",YES);
            NSMutableDictionary<NSString *, NSColor *> *sidebarColors = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSString *, NSColor *> *headerColors = [NSMutableDictionary dictionary];
            CFPreferencesSetAppValue(CFSTR("tabShape"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            NSMutableArray<NSBezierPath *> *shapeFamilies=[NSMutableArray array];
            for (NSString *design in FIDesignIdentifiers()) {
                if ([design isEqual:@"chromium"]) continue;
                for (NSString *key in @[@"finderDesign", @"tabDesign"])
                    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)design,
                        (__bridge CFStringRef)FIFinderiumPreferencesSuite);
                CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences();
                VerifyGeometry(host);
                NSView *geometryTab=[[Strip(host) valueForKey:@"tabs"] firstObject];
                NSBezierPath *outline=[geometryTab valueForKey:@"tabOutline"];
                BOOL knownShape=NO;
                for (NSBezierPath *known in shapeFamilies) if (CGPathEqualToPath(known.CGPath,outline.CGPath)) knownShape=YES;
                if (!knownShape) [shapeFamilies addObject:outline];
                Check(NSWidth(((NSView *)[geometryTab valueForKey:@"iconView"]).frame)==16 &&
                    NSWidth(((NSView *)[geometryTab valueForKey:@"closeButton"]).frame)==24,@"Theme changed icon/button dimensions");
                Check(host.tabGroup.windows.count == 4, @"Design changed native tab membership");
                Check(Find(host.contentView.superview,@"FinderiumWindowGlass")==nil,@"Whole-window glass must not be added");
                Check(host.opaque==originalOpaque,@"Theme forced window transparency");
                Check([fileTable.backgroundColor isEqual:FIPaletteColor(design,@"Content")] && fileScroll.drawsBackground,
                    @"File list does not use its opaque palette color");
                Check(!fileTable.usesAlternatingRowBackgroundColors, @"Alternating empty-row stripes hide the glass");
                for (NSInteger row = 0; row < fileTable.numberOfRows; row++) {
                    NSTableRowView *rowView = [fileTable rowViewAtRow:row makeIfNecessary:NO];
                    if (rowView) Check(rowView.backgroundColor == nil || rowView.backgroundColor.alphaComponent == 1, @"A file row is translucent");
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
                Check(nativeInsets.top == FIGeometry().sidebarTopSpacing && nativeInsets.bottom == 0 && nativeInsets.left == 0 && nativeInsets.right == 0,
                    @"Theme changed native sidebar insets");
                NSTableRowView *nativeRow = (NSTableRowView *)Find(nativeSidebar, @"NSTableRowView");
                Check(nativeRow.selected && [nativeRow.backgroundColor isEqual:NSColor.controlBackgroundColor] &&
                    Find(nativeRow, @"FinderiumFileSeparator") == nil, @"Theme changed a native sidebar row");
                sidebarColors[design] = SampleBackground(host, [output stringByAppendingPathComponent:[design stringByAppendingString:@".png"]], NSMakePoint(40,280));
                headerColors[design] = SampleBackground(host, [output stringByAppendingPathComponent:[design stringByAppendingString:@".png"]], ToolbarBackgroundPoint(host,950));
                NSView *surface = Find(host.contentView.superview, @"FinderiumDesignSurface");
                Check(surface != nil && [surface hitTest:NSMakePoint(2,2)] == nil, @"Glass background intercepts native input");
            }
            Check(shapeFamilies.count==1,@"Changing the tab palette changed its independent shape");
            NSMutableArray<NSBezierPath *> *distinctShapes=[NSMutableArray array];
            NSColor *shapeContent=fileTable.backgroundColor;
            NSString *shapePalette=[FIDesign(@"tabDesign") copy];
            for (NSString *shape in @[@"chromium",@"compact",@"capsule",@"slanted",@"rounded"]) {
                CFPreferencesSetAppValue(CFSTR("tabShape"),(__bridge CFStringRef)shape,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences(); Settle();
                NSView *tab=[[Strip(host) valueForKey:@"tabs"] firstObject];
                NSBezierPath *outline=[tab valueForKey:@"tabOutline"];
                CAShapeLayer *mask=[tab valueForKey:@"fillMask"];
                Check(CGPathEqualToPath(mask.path,outline.CGPath),@"Shape did not update the rendered mask without resizing");
                for (NSBezierPath *other in distinctShapes) Check(!CGPathEqualToPath(other.CGPath,outline.CGPath),@"Shape options have identical outlines");
                [distinctShapes addObject:outline];
                Check([FIDesign(@"tabDesign") isEqual:shapePalette] && [fileTable.backgroundColor isEqual:shapeContent],@"Shape changed colors/content");
                Snapshot(host,[@"shape-" stringByAppendingFormat:@"%@.png",shape],output);
            }
            CFPreferencesSetAppValue(CFSTR("tabShape"),CFSTR("chromium"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            SetFlag(@"clearGlassEnabled",YES);
            NSString *opacityTheme=[FIDesign(@"finderDesign") copy];
            for (NSString *design in @[@"chromium",@"classicLightRU",@"obsidian"]) {
              CFPreferencesSetAppValue(CFSTR("finderDesign"),(__bridge CFStringRef)design,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
              for (NSNumber *glass in @[@NO,@YES]) {
                SetFlag(@"liquidGlassEnabled",glass.boolValue);
                for (NSNumber *percent in @[@0,@25,@60,@100]) {
                CFPreferencesSetAppValue(CFSTR("transparencyPercent"),(__bridge CFNumberRef)percent,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences(); Settle();
                CGFloat expected=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency ? 1 : 1-percent.doubleValue/200;
                Check(fabs(FIBackgroundOpacity()-expected)<.001,@"Transparency percentage is incorrect");
                if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency) {
                    Check(!host.opaque && !fileScroll.drawsBackground && fileTable.backgroundColor.alphaComponent==0,@"Transparency requires Liquid Glass or is hidden by a file container");
                }
                NSString *shot=[NSString stringWithFormat:@"%@-glass-%d-transparency-%@.png",design,glass.boolValue,percent];
                Snapshot(host,shot,output);
                NSColor *pixel=SampleBackground(host,[output stringByAppendingPathComponent:shot],NSMakePoint(900,80));
                CGFloat renderedExpected=glass.boolValue && FIFlag(@"liquidGlassEnabled",NO) ? 1-(1-expected)*(1-expected) : expected;
                Check(fabs(pixel.alphaComponent-renderedExpected)<.12,[NSString stringWithFormat:@"Rendered opacity mismatch: %@ glass=%@ slider=%@ actual=%.3f expected=%.3f",design,glass,percent,pixel.alphaComponent,renderedExpected]);
                if (percent.intValue==100 && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency) {
                    NSView *surface=Find(host.contentView,@"FinderiumDesignSurface");
                    NSView *blur=[surface valueForKey:@"glass"];
                    if (FIFlag(@"liquidGlassEnabled",NO))
                        Check(blur && blur.alphaValue==.5,@"Maximum slider value did not cap blur transparency at 50%");
                    else Check(blur==nil,@"Disabled blur retained its material allocation");
                }
                }
              }
            }
            CFPreferencesSetAppValue(CFSTR("finderDesign"),(__bridge CFStringRef)opacityTheme,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            SetFlag(@"liquidGlassEnabled",NO);
            SetFlag(@"clearGlassEnabled",NO);
            FIApplyPreferences(); Settle();
            // Decorative background modes are independent and fully reversible.
            NSString *backgroundTheme=[FIDesign(@"finderDesign") copy];
            for (NSString *design in @[backgroundTheme,@"chromium",@"obsidian"]) {
            CFPreferencesSetAppValue(CFSTR("finderDesign"),(__bridge CFStringRef)design,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            for (NSNumber *tint in @[@NO,@YES]) for (NSNumber *glass in @[@NO,@YES]) {
                SetFlag(@"liquidGlassEnabled",glass.boolValue);
                SetFlag(@"contentTintEnabled",tint.boolValue);
                FIApplyPreferences(); Settle();
                BOOL flat=FIPaletteIsFlat(design);
                BOOL transparent=!flat && glass.boolValue && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
                BOOL decorated=transparent || (!flat && tint.boolValue);
                Check(host.opaque==(flat ? YES : transparent ? NO : originalOpaque),@"Liquid Glass did not update window opacity");
                Check(fileScroll.drawsBackground==!decorated,[NSString stringWithFormat:@"File scroll obscures background %@ tint=%@ glass=%@ draws=%d",design,tint,glass,fileScroll.drawsBackground]);
                Check(fileTable.backgroundColor.alphaComponent==(decorated ? 0 : 1),@"File table obscures the optional background");
                Check([fileTable.selectedRowIndexes isEqual:originalSelection],@"Background switch changed selection");
                Snapshot(host,[NSString stringWithFormat:@"background-%@-tint-%d-glass-%d.png",design,tint.boolValue,glass.boolValue],output);
            }
            }
            CFPreferencesSetAppValue(CFSTR("finderDesign"),(__bridge CFStringRef)backgroundTheme,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            SetFlag(@"liquidGlassEnabled",NO); SetFlag(@"contentTintEnabled",NO);
            FIApplyPreferences(); Settle();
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
            Check(reusedRow != nil && reusedRow.backgroundColor.alphaComponent==1,@"Recreated row lost its opaque background");
            NSView *animationTab=[[Strip(host) valueForKey:@"tabs"] lastObject];
            NSEvent *hoverEvent=[NSEvent mouseEventWithType:NSEventTypeMouseMoved location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:host.windowNumber context:nil eventNumber:0 clickCount:0 pressure:0];
            [animationTab mouseEntered:hoverEvent];
            CAGradientLayer *fill=[animationTab valueForKey:@"fillLayer"];
            if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
                Check([fill animationForKey:@"appearance"]!=nil,@"Hover has no smooth color transition");
            [animationTab mouseExited:hoverEvent];
            [animationTab setValue:@YES forKey:@"selected"];
            Check(CGColorEqualToColor((__bridge CGColorRef)fill.colors.lastObject,FIChromeColor(host).CGColor),@"Active tab does not join the toolbar color");
            if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
                Check([fill animationForKey:@"appearance"]!=nil,@"Selection has no smooth color transition");
            [animationTab setValue:@NO forKey:@"selected"];
            // Color marking is opt-in and does not change the outline or fill.
            FinderiumTabStrip *markStrip=Strip(host);
            NSView *markTab=[[markStrip valueForKey:@"tabs"] firstObject];
            CAShapeLayer *marker=[markTab valueForKey:@"markerLayer"];
            Check(marker.hidden,@"Tab colors must be opt-in");
            NSArray *unmarkedFill=[((CAGradientLayer *)[markTab valueForKey:@"fillLayer"]).colors copy];
            SetFlag(@"tabColorsEnabled",YES);
            FIAttachTabStrip(host);
            Settle();
            Check(!marker.hidden,@"Tab color marking did not enable");
            Check([((CAGradientLayer *)[markTab valueForKey:@"fillLayer"]).colors isEqual:unmarkedFill],@"Color marker changed the tab background");
            SetFlag(@"tabColorsEnabled",NO);
            FIAttachTabStrip(host);
            Settle();
            Check(marker.hidden,@"Tab color marking did not disable");
            // Reordering preserves window identity, selection, and view instances.
            NSArray *nativeOrder=[host.tabGroup.windows copy];
            NSWindow *selected=host.tabGroup.selectedWindow;
            NSRect frameBeforeReorder=host.frame;
            NSView *firstTab=[[markStrip valueForKey:@"tabs"] firstObject];
            Check([markStrip moveTabWindow:nativeOrder[0] toIndex:2],@"Native tab reorder failed");
            Settle();
            Check(host.tabGroup.windows.count==nativeOrder.count && host.tabGroup.windows[2]==nativeOrder[0],@"Native tab membership/order changed incorrectly");
            Check(host.tabGroup.selectedWindow==selected,@"Dragging changed native selection");
            Check(NSEqualRects(host.frame,frameBeforeReorder),@"Reordering resized the window");
            Check([[markStrip valueForKey:@"tabs"] objectAtIndex:2]==firstTab,@"Reorder replaced the existing tab view");
            Check([markStrip moveTabWindow:nativeOrder[0] toIndex:0],@"Native tab reorder could not be restored");
            Settle();
            // A tab override must leave the Finder design/content untouched.
            NSString *finderBefore=[FIDesign(@"finderDesign") copy];
            NSColor *contentBefore=fileTable.backgroundColor;
            CFPreferencesSetAppValue(CFSTR("tabDesign"), CFSTR("pearl"), (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences();
            Check([FIDesign(@"finderDesign") isEqual:finderBefore] && [fileTable.backgroundColor isEqual:contentBefore],@"Tab override changed Finder design/content");
            Check([host.appearance.name isEqualToString:FIDesignDark(finderBefore) ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua],@"Tab override changed window appearance");
            NSString *toolbarFinder=[FIDesign(@"finderDesign") copy];
            CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("candy"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            SetFlag(@"toolbarTintEnabled",YES);
            FIApplyPreferences(); Settle();
            NSColor *toolbarFileColor=fileTable.backgroundColor;
            CGFloat previousDifference=-1;
            NSColor *zeroTint=nil;
            for (NSNumber *percent in @[@0,@50,@100]) {
                CFPreferencesSetAppValue(CFSTR("toolbarTintPercent"),(__bridge CFNumberRef)percent,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences(); Settle();
                NSString *shot=[NSString stringWithFormat:@"toolbar-tint-%@.png",percent];
                Snapshot(host,shot,output);
                NSColor *left=SampleBackground(host,[output stringByAppendingPathComponent:shot],ToolbarBackgroundPoint(host,30));
                NSColor *right=SampleBackground(host,[output stringByAppendingPathComponent:shot],ToolbarBackgroundPoint(host,970));
                CGFloat difference=ColorDifference(left,right);
                if (percent.intValue==0) { zeroTint=left; Check(difference<.03,@"0% toolbar tint is not flat"); }
                else Check(difference>previousDifference+.04,@"Toolbar color intensity did not change the rendered gradient");
                previousDifference=difference;
                Check([fileTable.backgroundColor isEqual:toolbarFileColor],@"Toolbar tint changed the file-area background");
            }
            SetFlag(@"toolbarTintEnabled",NO); FIApplyPreferences(); Settle();
            Snapshot(host,@"toolbar-tint-disabled.png",output);
            Check(ColorDifference(zeroTint,SampleBackground(host,[output stringByAppendingPathComponent:@"toolbar-tint-disabled.png"],ToolbarBackgroundPoint(host,30)))<.03,@"Toolbar tint did not restore its original color");
            CFPreferencesSetAppValue(CFSTR("finderDesign"),(__bridge CFStringRef)toolbarFinder,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences(); Settle();
            // reloadData above cleared the fixture selection; start this scenario with a real selection.
            [fileTable selectRowIndexes:originalSelection byExtendingSelection:NO];
            SetFlag(@"liquidGlassEnabled",YES);
            // The historical renderer is reversible and does not overwrite modern preferences.
            NSString *alternativeFinder=[FIDesign(@"finderDesign") copy];
            NSString *alternativeTab=[FIDesign(@"tabDesign") copy];
            NSString *alternativeShape=[FITabShape() copy];
            NSRect alternativeFrame=host.frame;
            NSView *alternativeContentRoot=host.contentView;
            for (NSString *design in @[@"chromium",@"glacier",@"pearl",@"obsidian",@"candy",@"mist",@"aurora",@"twilight",@"spectrum"]) {
                if (FIPaletteIsFlat(design)) continue; // Flat themes deliberately bypass the historical renderer.
                for (NSString *key in @[@"finderDesign",@"tabDesign"])
                    CFPreferencesSetAppValue((__bridge CFStringRef)key,(__bridge CFStringRef)design,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                SetFlag(@"alternativeAppearanceEnabled",YES);
                FIApplyPreferences(); Settle(); FIAttachTabStrip(host); Settle();
                NSRect rail=[Strip(host) convertRect:Strip(host).bounds toView:nil];
                NSView *sidebar=((NSSplitViewController *)host.contentViewController).splitViewItems.firstObject.viewController.view;
                NSButton *zoom=[host standardWindowButton:NSWindowZoomButton];
                NSRect lights=[zoom convertRect:zoom.bounds toView:nil];
                NSRect column=[sidebar convertRect:sidebar.bounds toView:nil];
                Check(fabs(NSMinX(rail)-MAX(NSMaxX(lights)+FIGeometry().trafficTabGap,NSMaxX(column)-FIGeometry().tabBarHeight))<1,@"Alternative rail does not retain its native sidebar boundary");
                Check(Find(host.contentView.superview,@"FinderiumDesignSurface")==nil,@"Modern and alternative surfaces are active together");
                BOOL custom=![design isEqual:@"chromium"];
                Check((Find(host.contentView.superview,@"FinderiumAlternativeDesignSurface")!=nil)==custom,@"Historical tint was not installed");
                if (custom) {
                    Check(Find(host.contentView.superview,@"FinderiumAlternativeDesignRim")!=nil,@"Historical glow was not installed");
                    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast)
                        Check(Find(host.contentView.superview,@"FinderiumAlternativeWindowGlass")!=nil && !host.opaque && !fileScroll.drawsBackground,@"Historical glass is obscured");
                }
                NSView *tab=[[Strip(host) valueForKey:@"tabs"] firstObject];
                Check(((CALayer *)[tab valueForKey:@"fillLayer"]).hidden,@"Modern tab fill hides the alternative paint");
                Check([fileTable.selectedRowIndexes isEqual:originalSelection] && host.tabGroup.windows.count==4,[NSString stringWithFormat:@"Appearance %@ changed selection %@ -> %@ or tab count %lu",design,originalSelection,fileTable.selectedRowIndexes,(unsigned long)host.tabGroup.windows.count]);
                Check(NSEqualRects(host.frame,alternativeFrame) && host.contentView==alternativeContentRoot,@"Appearance switch rebuilt/resized the native window");
                Check(sidebar.additionalSafeAreaInsets.top==FIGeometry().sidebarTopSpacing,@"Alternative appearance changed native sidebar spacing");
                if (custom) VerifyAlternativeSidebarPainting(host);
                NSView *firstItem=nil;
                for (NSView *child in sidebar.subviews) if ([child.identifier isEqualToString:@"sidebarFirstItem"]) firstItem=child;
                if (firstItem) {
                    NSRect item=[firstItem convertRect:firstItem.bounds toView:nil];
                    NSButton *close=[host standardWindowButton:NSWindowCloseButton];
                    NSRect buttons=[close convertRect:close.bounds toView:nil];
                    Check(NSMaxY(item)<=NSMinY(buttons)-4,@"First sidebar row overlaps window controls");
                }
                Snapshot(host,[@"alternative-" stringByAppendingFormat:@"%@.png",design],output);
                SetFlag(@"alternativeAppearanceEnabled",NO);
                FIApplyPreferences(); Settle(); VerifyGeometry(host);
                Check(Find(host.contentView.superview,@"FinderiumAlternativeDesignSurface")==nil &&
                    Find(host.contentView.superview,@"FinderiumAlternativeWindowGlass")==nil &&
                    Find(host.contentView.superview,@"FinderiumAlternativeDesignRim")==nil && Find(host.contentView.superview,@"FinderiumSidebarTint")==nil,@"Alternative renderer was not removed");
                Check(sidebar.additionalSafeAreaInsets.top==FIGeometry().sidebarTopSpacing,@"Alternative sidebar inset leaked into modern mode");
                Check(((CALayer *)[tab valueForKey:@"fillLayer"]).hidden==[[tab valueForKey:@"selected"] boolValue],@"Modern tab surface mode was not restored");
                Check([FITabShape() isEqual:alternativeShape],@"Alternative appearance overwrote the chosen tab shape");
            }
            // Glass and the opacity control remain independent in the alternative renderer.
            SetFlag(@"alternativeAppearanceEnabled",YES);
            SetFlag(@"clearGlassEnabled",YES);
            for (NSString *shape in @[@"chromium",@"compact",@"capsule",@"slanted",@"rounded"]) {
                CFPreferencesSetAppValue(CFSTR("tabShape"),(__bridge CFStringRef)shape,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences(); Settle();
                Check([FITabShape() isEqual:shape],@"Alternative mode ignored the selected tab shape");
                Snapshot(host,[@"alternative-shape-" stringByAppendingFormat:@"%@.png",shape],output);
            }
            CFPreferencesSetAppValue(CFSTR("tabShape"),(__bridge CFStringRef)alternativeShape,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            for (NSNumber *glass in @[@NO,@YES]) {
                SetFlag(@"liquidGlassEnabled",glass.boolValue);
                CGFloat previousAlpha=2;
                for (NSNumber *percent in @[@0,@25,@60,@100]) {
                    CFPreferencesSetAppValue(CFSTR("transparencyPercent"),(__bridge CFNumberRef)percent,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                    FIApplyPreferences(); Settle();
                    NSView *effect=Find(host.contentView.superview,@"FinderiumAlternativeWindowGlass");
                    BOOL allowed=!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
                    Check((effect!=nil)==(glass.boolValue && allowed),@"Liquid Glass switch is ignored in alternative mode");
                    NSString *shot=[NSString stringWithFormat:@"alternative-glass-%d-transparency-%@.png",glass.boolValue,percent];
                    Snapshot(host,shot,output);
                    CGFloat alpha=SampleBackground(host,[output stringByAppendingPathComponent:shot],NSMakePoint(900,200)).alphaComponent;
                    if (allowed) {
                        Check(alpha<=previousAlpha+.02,@"Alternative transparency is not monotonic");
                        if (percent.intValue==0) Check(alpha>.95,@"Alternative 0% transparency is not opaque");
                        if (percent.intValue==100) Check(alpha>=.45 && alpha<.9,@"Alternative transparency exceeded its 50% cap or remained opaque");
                    }
                    previousAlpha=alpha;
                }
            }
            SetFlag(@"clearGlassEnabled",NO); SetFlag(@"liquidGlassEnabled",NO);
            for (NSString *key in @[@"finderDesign",@"tabDesign"])
                CFPreferencesSetAppValue((__bridge CFStringRef)key,(__bridge CFStringRef)([key isEqual:@"finderDesign"] ? alternativeFinder : alternativeTab),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
            SetFlag(@"alternativeAppearanceEnabled",YES);
            FIApplyPreferences(); Settle();
            SetFlag(@"serviceEnabled",NO);
            FIApplyPreferences(); Settle();
            Check(Find(host.contentView.superview,@"FinderiumAlternativeDesignSurface")==nil && Find(host.contentView.superview,@"FinderiumAlternativeDesignRim")==nil,@"Stopping service left alternative surfaces behind");
            SetFlag(@"serviceEnabled",YES); SetFlag(@"alternativeAppearanceEnabled",NO);
            FIApplyPreferences(); Settle();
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
            Method refreshMethod=class_getInstanceMethod(FinderiumTabStrip.class,@selector(refresh));
            Method refreshProbe=class_getInstanceMethod(FinderiumTabStrip.class,@selector(fi_countedRefresh));
            FIIdleProbe=Strip(windows[1]); FIIdleRefreshCount=0;
            method_exchangeImplementations(refreshMethod,refreshProbe);
            @try {
                Check([tabs[1] accessibilityPerformPress],@"Pressing the selected tab was rejected");
                Check(FIIdleRefreshCount==0,@"Pressing the selected tab rebuilt its chrome");
            } @finally {
                method_exchangeImplementations(refreshMethod,refreshProbe); FIIdleProbe=nil;
            }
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
            SetFlag(@"alternativeAppearanceEnabled",YES);
            CFPreferencesSetAppValue(CFSTR("finderDesign"), CFSTR("obsidian"), (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIAttachTabStrip(host);
            [(NSButton *)plus performClick:nil];
            Check(commands.calls == 1, @"Plus did not invoke the native New Tab menu action");
            Check(commands.styledBeforePresentation,@"Initial styling was postponed until after native presentation");
            Check(commands.intermediateRefreshes==0,@"Native creation notifications rebuilt the same window repeatedly");
            Check(commands.nativeResetRepaired,@"Batching left a native titlebar reset visible before presentation");
            Check(controller.factoryCalls == 0, @"Plus called the generic window factory");
            Check(Strip(commands.createdWindow)!=nil && commands.createdWindow.toolbarStyle==NSWindowToolbarStyleExpanded,
                @"New tab exposed native chrome before Finderium styling completed");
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
            FIIdleProbe=Strip(host); FIIdleRefreshCount=0;
            Method recoveryRefresh=class_getInstanceMethod(FinderiumTabStrip.class,@selector(refresh));
            Method recoveryProbe=class_getInstanceMethod(FinderiumTabStrip.class,@selector(fi_countedRefresh));
            method_exchangeImplementations(recoveryRefresh,recoveryProbe);
            @try {
                FIHandleChromeWindowEventForTesting(host);
                Check(FIIdleRefreshCount==1,@"Failed native command left normal window notifications batched");
            } @finally {
                method_exchangeImplementations(recoveryRefresh,recoveryProbe); FIIdleProbe=nil;
            }
            SetFlag(@"alternativeAppearanceEnabled",NO);
            FIApplyPreferences(); Settle();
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
            // Managed toolbar layout must not change unrelated preference windows.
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
            NSLog(@"PASS: seamless traffic rail, theme shapes, optional glass/tint, opaque palettes, New Tab, animations, reorder, resize and restore");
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
