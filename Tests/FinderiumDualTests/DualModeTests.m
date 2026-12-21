#import "FinderiumTweak.h"
#import <objc/runtime.h>

@interface FinderiumChromeBar (NavigationTesting)
- (void)goBack:(id)sender;
- (void)goForward:(id)sender;
@end

@interface FITestLayoutManager : NSObject
@property NSEdgeInsets browserViewContentInsets;
@end
@implementation FITestLayoutManager
@end

@interface FITestBrowserContainer : NSViewController
@property (nonatomic, strong) FITestLayoutManager *containerLayoutManager;
@property (nonatomic, strong) NSViewController *browserViewController;
@property (nonatomic, strong) NSSplitViewController *sidebarSplitViewController;
@property (nonatomic, copy) NSURL *folderURL;
@end
@implementation FITestBrowserContainer
- (instancetype)init {
    if ((self = [super init])) {
        self.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,1100,600)];
        _containerLayoutManager = [FITestLayoutManager new];
        _containerLayoutManager.browserViewContentInsets = NSEdgeInsetsMake(68,0,4,0);
        _browserViewController = [NSViewController new];
        NSTableView *table = [[NSTableView alloc] initWithFrame:self.view.bounds];
        [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"Name"]];
        table.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _browserViewController.view = table;
        _sidebarSplitViewController = [NSSplitViewController new];
        NSViewController *sidebar = [NSViewController new];
        sidebar.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,180,600)];
        NSSplitViewItem *sidebarItem = [NSSplitViewItem sidebarWithViewController:sidebar];
        sidebarItem.allowsFullHeightLayout = YES;
        sidebarItem.minimumThickness = 118;
        sidebarItem.maximumThickness = 600;
        [_sidebarSplitViewController addSplitViewItem:sidebarItem];
        NSSplitViewItem *browserItem = [NSSplitViewItem splitViewItemWithViewController:_browserViewController];
        browserItem.automaticallyAdjustsSafeAreaInsets = YES;
        [_sidebarSplitViewController addSplitViewItem:browserItem];
        NSView *split = _sidebarSplitViewController.view;
        split.frame = self.view.bounds;
        split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.view addSubview:split];
        [self.view.heightAnchor constraintGreaterThanOrEqualToConstant:300].active = YES;
    }
    return self;
}
@end

@interface FITestBrowserContent : NSViewController
@property (nonatomic, strong) FITestBrowserContainer *browserContainerController;
@end
@implementation FITestBrowserContent
- (instancetype)init {
    if ((self = [super init])) self.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,1100,600)];
    return self;
}
- (void)setBrowserContainerController:(FITestBrowserContainer *)controller {
    [self removeBrowserContainerView];
    _browserContainerController = controller;
    [self addBrowserContainerView];
}
- (void)removeBrowserContainerView { [_browserContainerController.view removeFromSuperview]; }
- (void)addBrowserContainerView {
    NSView *view = _browserContainerController.view;
    if (!view) return;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
}
@end

@interface FITestBrowserWindow : NSWindow
@end
@implementation FITestBrowserWindow
@end
@interface FITestBrowserWindowController : NSWindowController <NSToolbarDelegate>
@property (nonatomic, strong) FITestBrowserContainer *activeContainer;
@property (nonatomic) NSInteger backCount;
@property (nonatomic) NSInteger forwardCount;
@property (nonatomic, weak) FITestBrowserContainer *lastNavigationContainer;
@end
@implementation FITestBrowserWindowController
- (NSURL *)restorableStateRepresentedURL { return self.activeContainer.folderURL; }
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"com.apple.finder.BACK",NSToolbarFlexibleSpaceItemIdentifier,@"views",@"com.apple.finder.ACTN",@"test.emptyExtension"]; }
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarAllowedItemIdentifiers:toolbar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)inserted {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    if ([identifier isEqualToString:@"com.apple.finder.BACK"]) {
        item.view=[NSSegmentedControl segmentedControlWithImages:@[
            [NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:nil],
            [NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:nil]]
            trackingMode:NSSegmentSwitchTrackingMomentary target:self action:@selector(navigate:)];
    } else if ([identifier isEqual:@"com.apple.finder.ACTN"] || [identifier isEqual:@"test.emptyExtension"]) {
        NSPopUpButton *popup=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,32,32) pullsDown:YES];
        popup.menu=[NSMenu new];
        if ([identifier isEqual:@"com.apple.finder.ACTN"]) {
            item.label=@"Action";
            NSMenuItem *command=[[NSMenuItem alloc] initWithTitle:@"Native action" action:@selector(settings:) keyEquivalent:@""];
            command.target=self; [popup.menu addItem:command];
        } else item.label=@"";
        item.view=popup;
    } else item.view=[NSButton buttonWithTitle:@"Views" target:nil action:nil];
    item.navigational = [identifier isEqualToString:@"com.apple.finder.BACK"];
    return item;
}
- (void)navigate:(NSSegmentedControl *)sender {
    @throw [NSException exceptionWithName:@"HiddenToolbarNavigation" reason:@"Navigation replayed a hidden toolbar action" userInfo:nil];
}
- (void)cmdBack:(id)sender { self.backCount++; self.lastNavigationContainer=self.activeContainer; }
- (void)cmdForward:(id)sender { self.forwardCount++; self.lastNavigationContainer=self.activeContainer; }
- (void)settings:(id)sender { @throw [NSException exceptionWithName:@"WrongNavigation" reason:@"Navigation opened Finder settings" userInfo:nil]; }
- (void)setActiveContainer:(FITestBrowserContainer *)container {
    _activeContainer = container;
    // Finder binds its active container into the content controller. While
    // paired, this must not let Finder replace our two embedded browsers.
    ((FITestBrowserContent *)self.window.contentViewController).browserContainerController = container;
}
@end

static void Check(BOOL value, NSString *message) {
    if (!value) @throw [NSException exceptionWithName:@"DualModeTest" reason:message userInfo:nil];
}
static void Settle(void) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:.2];
    while (end.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
}
static NSView *FindJoinedTab(NSView *view) {
    if ([NSStringFromClass(view.class) isEqualToString:@"FinderiumTabView"] &&
        [[view accessibilityLabel] isEqualToString:[@[@"A",@"B"] componentsJoinedByString:FIText(@" and ",@" и ")]]) return view;
    for (NSView *child in view.subviews) {
        NSView *found = FindJoinedTab(child);
        if (found) return found;
    }
    return nil;
}
static void TestKeyboardLayouts(void) {
    NSArray<NSString *> *keys = @[@"г", @"е", @"ч", @"с", @"м"];
    NSArray<NSString *> *expected = @[@"u", @"t", @"x", @"c", @"v"];
    NSArray<NSNumber *> *codes = @[@32, @17, @7, @8, @9];
    for (NSUInteger i = 0; i < keys.count; i++) {
        NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0 context:nil
            characters:keys[i] charactersIgnoringModifiers:keys[i] isARepeat:NO keyCode:codes[i].unsignedShortValue];
        Check([FIShortcutKeyForEvent(event) isEqualToString:expected[i]], @"Russian command shortcut was not recognized");
        NSEvent *text = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:0 timestamp:0 windowNumber:0 context:nil
            characters:keys[i] charactersIgnoringModifiers:keys[i] isARepeat:NO keyCode:codes[i].unsignedShortValue];
        Check([FIShortcutKeyForEvent(text) isEqualToString:keys[i]], @"Plain text was remapped");
    }
    NSEvent *latin = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0 context:nil
        characters:@"g" charactersIgnoringModifiers:@"g" isARepeat:NO keyCode:32];
    Check([FIShortcutKeyForEvent(latin) isEqualToString:@"g"], @"Latin keyboard layout semantics changed");
}
static FITestBrowserWindowController *MakeWindow(NSString *title) {
    NSWindow *window = [[FITestBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,1100,600)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = title;
    FITestBrowserContent *content = [FITestBrowserContent new];
    content.browserContainerController = [FITestBrowserContainer new];
    content.browserContainerController.folderURL = [NSURL fileURLWithPath:[@"/tmp" stringByAppendingPathComponent:title]];
    window.contentViewController = content;
    FITestBrowserWindowController *controller = [[FITestBrowserWindowController alloc] initWithWindow:window];
    NSToolbar *toolbar=[[NSToolbar alloc] initWithIdentifier:@"dual-test.SharedBrowser"];
    toolbar.delegate=controller;
    window.toolbar=toolbar;
    controller.activeContainer = content.browserContainerController;
    return controller;
}
static NSSplitView *PairSplit(NSWindow *window) {
    NSView *root=[FinderiumDualMode browserRootForWindow:window];
    return [root isKindOfClass:NSSplitView.class] ? (NSSplitView *)root : nil;
}

static FinderiumAddressBar *AddressIn(NSView *view) {
    if ([view isKindOfClass:FinderiumAddressBar.class]) return (FinderiumAddressBar *)view;
    for (NSView *child in view.subviews) {
        FinderiumAddressBar *bar = AddressIn(child);
        if (bar) return bar;
    }
    return nil;
}

static void TestPairAddresses(NSWindow *host, NSWindow *second, FITestBrowserContainer *left, FITestBrowserContainer *right) {
    NSURL *oldLeft = left.folderURL, *oldRight = right.folderURL;
    CFPreferencesSetAppValue(CFSTR("addressBarEnabled"),kCFBooleanTrue,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
    FIApplyPreferences(); Settle(); FIAttachTabStrip(host); Settle();
    NSSplitView *split = PairSplit(host);
    FinderiumAddressBar *a = AddressIn(split.arrangedSubviews[0]);
    FinderiumAddressBar *b = AddressIn(split.arrangedSubviews[1]);
    Check(a && b && a.sourceWindow==host && b.sourceWindow==second,@"Dual addresses are not bound to their own source windows");
    for (FinderiumAddressBar *bar in @[a,b]) {
        Check(NSHeight(bar.frame)==40 && NSMinX(bar.frame)==0 && NSWidth(bar.frame)==NSWidth(bar.superview.bounds),@"Dual address does not fill its pane");
        NSView *surface = [bar valueForKey:@"surface"];
        Check(NSHeight(surface.frame)==30 && NSMinX(surface.frame)==8 && NSMaxX(surface.frame)==NSWidth(bar.bounds)-8,@"Dual address field geometry is wrong");
    }
    NSRect address = [a convertRect:a.bounds toView:nil];
    NSRect browser = [left.view convertRect:left.view.bounds toView:nil];
    Check(NSMaxY(browser)<=NSMinY(address)+1,@"Address bar overlaps native file content");
    NSTextField *leftField = [a valueForKey:@"field"], *rightField = [b valueForKey:@"field"];
    Check([leftField.stringValue isEqual:oldLeft.path] && [rightField.stringValue isEqual:oldRight.path],@"Dual addresses display the same folder");
    for (FinderiumAddressBar *bar in @[a,b]) {
        NSTextField *field = [bar valueForKey:@"field"];
        NSButton *button = [bar valueForKey:@"pathButton"];
        Check(NSWidth(field.frame)>80 && NSMaxX(field.frame)<NSMinX(button.frame),@"Deferred glass layout overlaps address controls");
        NSView *root = host.contentView.superview;
        [bar mouseDown:[NSEvent new]];
        for (NSView *control in @[field,button]) {
            NSPoint point = [control convertPoint:NSMakePoint(NSMidX(control.bounds),NSMidY(control.bounds)) toView:root.superview];
            NSView *hit = [root hitTest:point];
            Check(hit==control || [hit isDescendantOf:control],@"Dual address input/copy is blocked by the hit hierarchy");
        }
    }
    [host makeFirstResponder:nil];
    NSRect savedFrame = host.frame;
    __block NSWindow *target = nil;
    FISetAddressNavigationHandlerForTesting(^(NSWindow *source, NSURL *url, void (^done)(BOOL)) {
        target = source;
        FITestBrowserContainer *active = ((FITestBrowserWindowController *)host.windowController).activeContainer;
        Check(active==(source==host ? left : right),@"Address navigation activated the other pane");
        active.folderURL = url;
        done(YES);
    });
    @try {
        for (FinderiumAddressBar *bar in @[a,b]) {
            NSURL *other = bar==a ? right.folderURL : left.folderURL;
            NSArray<NSButton *> *crumbs=[bar valueForKey:@"crumbs"];
            [crumbs.firstObject performClick:nil];
            Check(target==bar.sourceWindow,@"Breadcrumb navigation targeted another pane");
            Check([(bar==a ? right.folderURL : left.folderURL) isEqual:other],@"Breadcrumb changed the other pane");
        }
        [FinderiumDualMode activatePaneForSourceWindow:host];
        left.folderURL=oldLeft; right.folderURL=oldRight;
        [a refresh]; [b refresh];
        left.folderURL = [NSURL fileURLWithPath:[@"/tmp/" stringByAppendingString:[@"long-folder-name/" stringByPaddingToLength:1400 withString:@"long-folder-name/" startingAtIndex:0]]];
        [a refresh];
        FIAttachTabStrip(host); Settle();
        for (NSNumber *width in @[@1200,@960,@1600]) {
            NSRect frame = host.frame; frame.size.width = width.doubleValue;
            [host setFrame:frame display:YES]; Settle();
            [split setPosition:NSWidth(split.bounds)/2 ofDividerAtIndex:0];
            [host.contentView.superview layoutSubtreeIfNeeded];
            NSButton *overflow=[a valueForKey:@"overflowButton"];
            Check(!overflow.hidden,@"Long breadcrumb path has no ancestor overflow menu");
            for (NSButton *crumb in [a valueForKey:@"crumbs"]) {
                if (crumb.hidden) continue;
                Check(NSMinX(crumb.frame)>=42 && NSMaxX(crumb.frame)<=NSWidth(a.bounds)-42+.5,@"Breadcrumb escaped its pane or covered copy");
            }
            // Simulate Finder trying to reuse its old full-window browser frame.
            left.view.frame = NSMakeRect(-80,0,NSWidth(host.frame)*2,NSHeight(left.view.bounds));
            [host.contentView.superview layoutSubtreeIfNeeded];
            NSView *body = left.view.superview;
            Check(fabs(NSMinX(left.view.frame))<1 && fabs(NSWidth(left.view.frame)-NSWidth(body.bounds))<1,@"Native left browser escaped its pane");
            NSView *sidebar = left.sidebarSplitViewController.splitViewItems.firstObject.viewController.view;
            NSRect side = [sidebar convertRect:sidebar.bounds toView:body];
            Check(NSMinX(side)>=-1 && NSMaxX(side)<=NSWidth(body.bounds)+1,@"Left sidebar escaped its pane");
            Check(NSMinX(split.arrangedSubviews.firstObject.frame)>=-1 && NSMaxX(split.arrangedSubviews.firstObject.frame)<=NSMinX(split.arrangedSubviews.lastObject.frame)+1,@"Long address pushed the left pane beyond the divider");
        }
        [host setFrame:savedFrame display:YES];
        left.folderURL = oldLeft;
        FIAttachTabStrip(host); Settle();
        rightField.stringValue = @"/tmp/Right folder's $data";
        [rightField sendAction:rightField.action to:rightField.target];
        Check(target==second && [right.folderURL.path isEqual:@"/tmp/Right folder's $data"] && [left.folderURL isEqual:oldLeft],@"Right navigation changed the left folder");
        [a refresh]; [b refresh];
        Check([leftField.stringValue isEqual:oldLeft.path] && [rightField.stringValue isEqual:right.folderURL.path],@"Focused right container leaked into the left address");
        leftField.stringValue = @"/tmp/Left folder";
        [leftField sendAction:leftField.action to:leftField.target];
        Check(target==host && [left.folderURL.path isEqual:@"/tmp/Left folder"] && [right.folderURL.path isEqual:@"/tmp/Right folder's $data"],@"Left navigation changed the right folder");
        right.folderURL = [NSURL fileURLWithPath:@"/tmp/Same title different path"];
        [[FIWindowTabStrip(host) valueForKey:@"timer"] fire];
        Check([rightField.stringValue isEqual:right.folderURL.path],@"Polling missed a right-pane URL change with unchanged title");
        for (FinderiumAddressBar *bar in @[a,b]) {
            [[bar valueForKey:@"pathButton"] performClick:nil];
            NSString *copied = [[NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.address"] stringForType:NSPasteboardTypeString];
            Check([copied isEqual:[FinderiumDualMode folderURLForSourceWindow:bar.sourceWindow].path],@"Dual copy path used the other pane");
        }
    } @finally {
        FISetAddressNavigationHandlerForTesting(nil);
        [FinderiumDualMode activatePaneForSourceWindow:host];
        left.folderURL = oldLeft; right.folderURL = oldRight;
        [host setFrame:savedFrame display:YES];
        CFPreferencesSetAppValue(CFSTR("addressBarEnabled"),kCFBooleanFalse,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        FIApplyPreferences(); Settle();
        Check(a.hidden && b.hidden && NSHeight(a.frame)==0 && NSHeight(b.frame)==0,@"Disabled dual addresses reserve empty space");
        [[NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.address"] releaseGlobally];
    }
}
@interface FITestTabFactory : NSObject
@property (nonatomic, weak) NSWindow *source;
@property (nonatomic, strong) NSMutableArray<FITestBrowserWindowController *> *created;
@end
@implementation FITestTabFactory
- (instancetype)init { if ((self=[super init])) _created=[NSMutableArray array]; return self; }
- (void)newTab:(id)sender {
    // Finder inherits these settings from the source window at construction.
    Check(self.source.toolbar!=nil,@"New tab inherited Dual Mode's detached toolbar");
    FITestBrowserWindowController *controller=MakeWindow([NSString stringWithFormat:@"New%lu",(unsigned long)self.created.count]);
    [self.created addObject:controller];
    [controller.window makeKeyAndOrderFront:nil];
}
@end

static void Geometry(NSWindow *host, NSView *left, NSView *right) {
    [host.contentView.superview layoutSubtreeIfNeeded];
    Settle();
    [host.contentView.superview layoutSubtreeIfNeeded];
    NSSplitView *split = PairSplit(host);
    Check(split != nil, @"Pair split missing");
    Check(split.subviews.count==2,@"A decorative surface became an extra split pane");
    NSRect rect = [split convertRect:split.bounds toView:nil];
    Check(host.toolbar!=nil && host.toolbar.visible,@"Dual Mode detached Finder's native toolbar");
    Check(FINativeToolbarView(host).alphaValue==0,@"Dual Mode exposes a duplicate common toolbar");
    FinderiumTabStrip *tabs=FIWindowTabStrip(host);
    NSRect rail=[tabs convertRect:tabs.bounds toView:nil];
    Check(fabs(NSMaxY(rect)-NSMinY(rail))<1,[NSString stringWithFormat:@"Dual Mode leaves an empty common toolbar row: split=%@ rail=%@ root=%@ rootBounds=%@",NSStringFromRect(rect),NSStringFromRect(rail),NSStringFromRect(host.contentView.frame),NSStringFromRect(host.contentView.bounds)]);
    Check(fabs(NSWidth(rect) - NSWidth(host.contentLayoutRect)) <= 1, @"Pair does not fill the content area");
    for (NSView *view in @[left, right]) {
        NSView *body = view.superview;
        NSView *bar=nil;
        for (NSView *child in body.superview.subviews)
            if ([child isKindOfClass:FinderiumChromeBar.class]) { bar=child; break; }
        Check(bar!=nil,@"Pane toolbar missing");
        NSMapTable<NSButton *, NSToolbarItem *> *actions=[bar valueForKey:@"nativeActions"];
        Check(actions.count==1,@"Pane includes an anonymous extension ellipsis or lost Finder's Action menu");
        Check([actions.objectEnumerator.nextObject.itemIdentifier isEqual:@"com.apple.finder.ACTN"],@"The working native Action menu was filtered out");
        NSMutableArray<NSView *> *controls=[NSMutableArray arrayWithArray:bar.subviews];
        NSUInteger buttons=0;
        while (controls.count) {
            NSView *control=controls.lastObject; [controls removeLastObject];
            if (control.isHiddenOrHasHiddenAncestor) continue;
            if ([control isKindOfClass:NSSearchField.class]) continue;
            if ([control isKindOfClass:NSButton.class]) {
                NSRect button=[control convertRect:control.bounds toView:bar];
                Check(NSContainsRect(NSInsetRect(bar.bounds,-.5,-.5),button),[NSString stringWithFormat:@"Pane toolbar button overflows its row: %@ button=%@ bar=%@",control.accessibilityLabel,NSStringFromRect(button),NSStringFromRect(bar.bounds)]);
                Check(NSWidth(button)>=24 && NSHeight(button)>=32,[NSString stringWithFormat:@"Pane toolbar uses undersized hit targets: %@ %@ %@",NSStringFromClass(control.class),NSStringFromRect(button),control.accessibilityLabel]);
                buttons++;
            } else [controls addObjectsFromArray:control.subviews];
        }
        Check(buttons>=6,@"Pane toolbar lost a navigation or view-mode button");
        Check(NSContainsRect(NSInsetRect(body.bounds, -1, -1), view.frame), [NSString stringWithFormat:@"Browser exceeds its pane: %@ / %@",NSStringFromRect(view.frame),NSStringFromRect(body.bounds)]);
        Check(fabs(NSWidth(body.bounds) - NSWidth(view.bounds)) < 1, @"Browser retains its old full window width");
        Check(view.window == host, @"Both browsers must belong to the same visible window");
        NSView *nativeRoot = view.subviews.firstObject;
        NSSplitView *native = [nativeRoot isKindOfClass:NSSplitView.class] ? (NSSplitView *)nativeRoot : (NSSplitView *)nativeRoot.subviews.firstObject;
        Check(NSContainsRect(NSInsetRect(view.bounds,-1,-1),native.frame), @"Native sidebar split exceeds pane");
        NSSplitViewController *controller = (NSSplitViewController *)native.delegate;
        for (NSSplitViewItem *item in controller.splitViewItems) {
            Check(!item.allowsFullHeightLayout && !item.automaticallyAdjustsSafeAreaInsets, @"Window sidebar overlay remains enabled");
            if (item.behavior == NSSplitViewItemBehaviorSidebar) Check(item.maximumThickness <= 240, @"Sidebar has no pane-local maximum");
        }
    }
    NSRect a = [left convertRect:left.bounds toView:nil];
    NSRect b = [right convertRect:right.bounds toView:nil];
    Check(NSMaxX(a) <= NSMinX(b) + 1, @"Browser panes overlap");
}

int main(void) {
    @autoreleasepool {
        // Exercise the same presentation hooks installed in Finder. Folder
        // navigation calls these even when its source window is borrowed.
        for (NSString *name in @[@"orderFront:", @"makeKeyAndOrderFront:"]) {
            Method native = class_getInstanceMethod(NSWindow.class, NSSelectorFromString(name));
            Method hook = class_getInstanceMethod(NSWindow.class, NSSelectorFromString([@"fi_" stringByAppendingString:name]));
            method_exchangeImplementations(native, hook);
        }
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app finishLaunching];
        BOOL alternative=NSProcessInfo.processInfo.environment[@"FINDERIUM_TEST_ALTERNATIVE"].boolValue;
        CFPreferencesSetAppValue(CFSTR("alternativeAppearanceEnabled"),alternative ? kCFBooleanTrue : kCFBooleanFalse,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        CFPreferencesSetAppValue(CFSTR("serviceEnabled"),kCFBooleanTrue,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("obsidian"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
        CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
        NSArray<FITestBrowserWindowController *> *controllers = @[MakeWindow(@"A"), MakeWindow(@"B"), MakeWindow(@"C")];
        NSWindow *host = controllers[0].window, *second = controllers[1].window, *third = controllers[2].window;
        // Finder can retain an opaque base color resolved under a previous dark theme.
        if (alternative) host.backgroundColor=[NSColor colorWithSRGBRed:.04 green:.04 blue:.12 alpha:1];
        FITestBrowserContent *a = (FITestBrowserContent *)host.contentViewController;
        FITestBrowserContent *b = (FITestBrowserContent *)second.contentViewController;
        FITestBrowserContainer *left = a.browserContainerController, *right = b.browserContainerController;
        NSLayoutConstraint *fullWindowWidth = [left.view.widthAnchor constraintEqualToConstant:NSWidth(left.view.frame)];
        fullWindowWidth.active = YES;
        NSView *hostRoot = host.contentView, *secondRoot = second.contentView;
        NSArray<NSLayoutConstraint *> *oldConstraints = [hostRoot.constraints copy];
        @try {
            TestKeyboardLayouts();
            [host makeKeyAndOrderFront:nil];
            [host.tabGroup addWindow:second];
            [host.tabGroup addWindow:third];
            host.tabGroup.selectedWindow = host;
            FIAttachTabStrip(host);
            FIAttachTabStrip(second);
            NSToolbar *originalToolbar=host.toolbar;
            BOOL oldFullHeight = left.sidebarSplitViewController.splitViewItems.firstObject.allowsFullHeightLayout;
            BOOL oldSafeArea = left.sidebarSplitViewController.splitViewItems.lastObject.automaticallyAdjustsSafeAreaInsets;
            Check([FinderiumDualMode toggleForWindow:host], @"Could not pair adjacent tabs");
            Check(host.contentView == hostRoot && second.contentView == secondRoot, @"Dual mode replaced a window contentView");
            Check(host.tabGroup.windows.count == 2, @"Pairing changed unrelated tabs");
            Check(host.toolbar==originalToolbar,@"Pairing replaced Finder's native toolbar object");
            Check([FinderiumDualMode isBorrowedWindow:second], @"Guest window not marked as borrowed");
            Settle(); FIAttachTabStrip(host); Settle();
            TestPairAddresses(host,second,left,right);
            Check(!fullWindowWidth.active,@"Native full-window sizing survived borrowing the left browser");
            Check([FinderiumDualMode toggleForWindow:host] && fullWindowWidth.active,@"Unpair did not restore native browser sizing");
            fullWindowWidth.active = NO;
            Check([FinderiumDualMode toggleForWindow:host],@"Could not re-pair after restoring native browser sizing");
            Settle(); FIAttachTabStrip(host); Settle();
            for (FITestBrowserContainer *pane in @[left,right])
                Check(fabs(pane.sidebarSplitViewController.splitViewItems.firstObject.viewController.view.additionalSafeAreaInsets.top-FIGeometry().sidebarTopSpacing)<.01,@"Dual Mode accumulated sidebar top spacing");
            if (alternative) {
                Settle();
                CFPreferencesSetAppValue(CFSTR("finderDesign"),CFSTR("candy"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                CFPreferencesSetAppValue(CFSTR("tabDesign"),CFSTR("candy"),(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                CFPreferencesSetAppValue(CFSTR("liquidGlassEnabled"),kCFBooleanFalse,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                CFPreferencesSetAppValue(CFSTR("clearGlassEnabled"),kCFBooleanFalse,(__bridge CFStringRef)FIFinderiumPreferencesSuite);
                FIApplyPreferences(); Settle(); FIAttachTabStrip(host); Settle();
                NSColor *background=[host.backgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                Check(background.redComponent>.6 && background.greenComponent>.6 && background.blueComponent>.8,@"Candy Dual Mode retains a dark base behind the left header");
                Check(left.sidebarSplitViewController.splitViewItems.firstObject.viewController.view.additionalSafeAreaInsets.top>=0,@"Candy Dual Mode introduced a negative sidebar inset");
                NSView *nativeLeft=left.sidebarSplitViewController.splitViewItems.firstObject.viewController.view;
                NSView *nativeRight=right.sidebarSplitViewController.splitViewItems.firstObject.viewController.view;
                NSRect leftColumn=[nativeLeft convertRect:nativeLeft.bounds toView:nil];
                NSRect rightColumn=[nativeRight convertRect:nativeRight.bounds toView:nil];
                NSMutableArray<NSView *> *paintViews=[NSMutableArray arrayWithObject:host.contentView.superview];
                while (paintViews.count) {
                    NSView *view=paintViews.lastObject; [paintViews removeLastObject];
                    NSString *name=NSStringFromClass(view.class);
                    if ([name isEqual:@"FinderiumToolbarBackdrop"] && !view.isHiddenOrHasHiddenAncestor && !NSIsEmptyRect(view.bounds)) {
                        NSRect paint=[view convertRect:view.bounds toView:nil];
                        Check(NSMinY(paint)>=NSMaxY(host.contentLayoutRect)-.5,@"Shared toolbar background overlaps native file content");
                    }
                    if (([name isEqual:@"FinderiumAlternativeDesignSurface"] || [name isEqual:@"FinderiumAlternativeWindowGlass"] ) && !view.isHiddenOrHasHiddenAncestor && !NSIsEmptyRect(view.bounds)) {
                        NSRect paint=[view convertRect:view.bounds toView:nil];
                        if (view.superview==host.contentView || [view.superview isDescendantOf:host.contentView])
                            Check(NSMinX(paint)>=NSMaxX(leftColumn)-.5 && NSMaxX(paint)<=NSMinX(rightColumn)+.5,@"Dual Mode file-area paint overlaps a native sidebar column");
                    }
                    [paintViews addObjectsFromArray:view.subviews];
                }
                NSString *path=NSProcessInfo.processInfo.environment[@"FINDERIUM_DUAL_SNAPSHOT"];
                if (path.length) {
                    NSTask *capture=[NSTask new];
                    capture.executableURL=[NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
                    capture.arguments=@[@"-x",@"-o",@"-l",[NSString stringWithFormat:@"%ld",(long)host.windowNumber],path];
                    [capture launchAndReturnError:NULL]; [capture waitUntilExit];
                }
            }
            Geometry(host, left.view, right.view);
            for (NSUInteger attempt=0; attempt<4; attempt++) {
                host.tabGroup.selectedWindow=third;
                [third makeKeyAndOrderFront:nil];
                second.title=@"Nested folder";
                if (attempt%2) [second orderFront:nil];
                else [second makeKeyAndOrderFront:nil];
                Settle();
                Check(host.tabGroup.selectedWindow==host && app.keyWindow!=second,[NSString stringWithFormat:@"Opening a borrowed folder presented its empty source window (selected=%@ key=%@ host=%@)",host.tabGroup.selectedWindow.title,app.keyWindow.title,host.title]);
                Check(!second.isVisible,@"Navigation exposed the borrowed window's empty native header");
                Check(controllers[0].activeContainer==right,@"Folder navigation activated the wrong pane");
                Geometry(host,left.view,right.view);
            }
            second.title=@"B";
            [FinderiumDualMode activatePaneForSourceWindow:host];
            NSMenu *menu=[NSMenu new];
            NSMenuItem *settings=[[NSMenuItem alloc] initWithTitle:@"Settings" action:@selector(settings:) keyEquivalent:@","];
            settings.target=controllers[0]; [menu addItem:settings]; app.mainMenu=menu;
            NSMenuItem *back=[[NSMenuItem alloc] initWithTitle:@"Back" action:@selector(cmdBack:) keyEquivalent:@"["];
            back.target=controllers[0]; [menu addItem:back];
            NSMenuItem *forward=[[NSMenuItem alloc] initWithTitle:@"Forward" action:@selector(cmdForward:) keyEquivalent:@"]"];
            forward.target=controllers[0]; [menu addItem:forward];
            for (NSUInteger index=0; index<2; index++) {
                NSView *body=(index==0 ? left : right).view.superview;
                FinderiumChromeBar *bar=nil;
                for (NSView *child in body.superview.subviews) if ([child isKindOfClass:FinderiumChromeBar.class]) bar=(id)child;
                [bar goBack:nil];
                [bar goForward:nil];
                Check(controllers[0].backCount==(NSInteger)index+1 && controllers[0].forwardCount==(NSInteger)index+1,@"Pane did not dispatch Finder history commands");
                Check(controllers[0].lastNavigationContainer==(index==0 ? left : right),@"Navigation reached the other pane");
                Check(controllers[0].activeContainer==(index==0 ? left : right),@"Navigation did not activate its own pane");
            }
            app.mainMenu=nil;
            [FinderiumDualMode activatePaneForSourceWindow:host];
            for (NSTitlebarAccessoryViewController *accessory in host.titlebarAccessoryViewControllers) {
                if (![NSStringFromClass(accessory.view.class) isEqual:@"FinderiumToolbarSpace"]) continue;
                [accessory.view setFrameSize:NSMakeSize(NSWidth(host.frame),10000)];
                accessory.fullScreenMinHeight=10000;
            }
            for (NSUInteger pass=0;pass<6;pass++) {
                FINativeToolbarView(host).alphaValue=1;
                FIAttachTabStrip(host); Settle();
                Check(second.toolbar.visible && third.toolbar.visible,@"Dual Mode changed another window's toolbar visibility");
                for (NSTitlebarAccessoryViewController *accessory in host.titlebarAccessoryViewControllers)
                    if ([NSStringFromClass(accessory.view.class) isEqual:@"FinderiumToolbarSpace"])
                        Check(NSHeight(accessory.view.frame)<=FIGeometry().tabBarHeight+FIGeometry().toolbarHeight,@"Dual header reservation grows beyond the two native rows");
                Check(NSHeight(host.contentLayoutRect)>100,@"Navigation collapsed the file area");
            }
            Geometry(host,left.view,right.view);
            FITestTabFactory *factory=[FITestTabFactory new]; factory.source=host;
            NSMenu *tabMenu=[NSMenu new];
            NSMenuItem *newTab=[[NSMenuItem alloc] initWithTitle:@"New tab" action:@selector(newTab:) keyEquivalent:@"t"];
            newTab.target=factory; [tabMenu addItem:newTab]; app.mainMenu=tabMenu;
            Check(FIOpenNewTab(host),@"Cannot create a third tab from Dual Mode"); Settle();
            Check(factory.created.count==1 && host.toolbar!=nil,@"New tab transaction did not restore Dual Mode's header");
            factory.source=factory.created[0].window;
            Check(FIOpenNewTab(factory.source),@"Cannot create a fourth ordinary tab"); Settle();
            Check(factory.created.count==2,@"Fourth tab was not created");
            for (FITestBrowserWindowController *controller in factory.created) {
                NSWindow *tab=controller.window;
                host.tabGroup.selectedWindow=tab; [tab makeKeyAndOrderFront:nil];
                FIAttachTabStrip(tab); Settle();
                Check(tab.toolbar!=nil && !FINativeToolbarView(tab).isHiddenOrHasHiddenAncestor && FINativeToolbarView(tab).alphaValue==1,@"New tab lost its native toolbar");
                FITestBrowserContent *content=(id)tab.contentViewController;
                Check(!content.browserContainerController.sidebarSplitViewController.splitViewItems.firstObject.isCollapsed,@"New tab lost its sidebar");
                FinderiumTabStrip *strip=FIWindowTabStrip(tab);
                NSRect rail=[strip convertRect:strip.bounds toView:nil];
                CGFloat gap=NSMinY(rail)-NSMaxY(tab.contentLayoutRect);
                Check(gap>=FIGeometry().toolbarHeight-1 && gap<=FIGeometry().toolbarHeight+1,[NSString stringWithFormat:@"New tab has an empty toolbar gap: %.1f",gap]);
            }
            for (NSUInteger pass=0;pass<4;pass++) {
                for (NSWindow *tab in @[host,factory.created[0].window,factory.created[1].window]) {
                    host.tabGroup.selectedWindow=tab; [tab makeKeyAndOrderFront:nil];
                    FIAttachTabStrip(tab); Settle();
                    Check(tab.toolbar!=nil,@"Switching tabs removed a native toolbar");
                    Check([FinderiumDualMode browserRootForWindow:host].alphaValue==(tab==host ? 1 : 0),@"The dual overlay covers an ordinary tab");
                    Check(FINativeToolbarView(tab).alphaValue==([FinderiumDualMode isDualForWindow:tab] ? 0 : 1),@"Toolbar suppression leaked to an ordinary tab");
                }
            }
            for (FITestBrowserWindowController *controller in factory.created) {
                [host.tabGroup removeWindow:controller.window]; [controller.window close];
            }
            app.mainMenu=nil; [host makeKeyAndOrderFront:nil]; host.tabGroup.selectedWindow=host;
            FIAttachTabStrip(host); Geometry(host,left.view,right.view);
            Check(!FIOpenNewTab(host) && host.toolbar!=nil,@"Failed new-tab command left the shared toolbar attached");
            Check([[FinderiumDualMode pairedTabTitlesForWindow:host] isEqualToArray:@[@"A",@"B"]], @"Paired tab loses one folder title");
            NSView *renamed = FindJoinedTab(host.contentView.superview);
            second.title = @"Renamed right folder";
            NSTimer *poller = [FIWindowTabStrip(host) valueForKey:@"timer"];
            [poller fire];
            Check([[[renamed valueForKey:@"secondLabel"] stringValue] isEqualToString:second.title],
                @"Polling missed navigation in the hidden right source window");
            second.title = @"B";
            [poller fire];
            FIAttachTabStrip(host);
            NSView *joinedTab = FindJoinedTab(host.contentView.superview);
            Check(joinedTab != nil, @"Joined tab is missing its second folder label");
            Check(NSWidth(joinedTab.bounds) >= 224, @"Joined tab has only one folder slot");
            NSSplitViewController *mirrored = right.sidebarSplitViewController;
            NSView *sidebarView = mirrored.splitViewItems.firstObject.viewController.view;
            NSView *filesView = mirrored.splitViewItems.lastObject.viewController.view;
            NSRect sidebarRect = [sidebarView convertRect:sidebarView.bounds toView:right.view];
            NSRect filesRect = [filesView convertRect:filesView.bounds toView:right.view];
            Check(NSMinX(sidebarRect) >= NSMaxX(filesRect) - 1, [NSString stringWithFormat:@"Right sidebar is not at the right edge: %@ / %@",NSStringFromRect(sidebarRect),NSStringFromRect(filesRect)]);
            Check(left.containerLayoutManager.browserViewContentInsets.top == 0, @"Old header inset remains in left pane");
            Check(right.containerLayoutManager.browserViewContentInsets.top == 0, @"Old header inset remains in right pane");
            right.containerLayoutManager.browserViewContentInsets = NSEdgeInsetsMake(100,0,4,0);
            Check(right.containerLayoutManager.browserViewContentInsets.top == 0, @"Finder recalculation restored an obsolete inset");

            Check([FinderiumDualMode switchActivePaneInWindow:host], @"Cannot switch to right pane");
            Check(controllers[0].activeContainer == right, @"Right pane is not the active native container");
            Check(a.browserContainerController == left, @"Active-container binding replaced the host browser");
            Check([(NSView *)host.firstResponder isDescendantOf:right.view], @"Focus did not reach the right browser");
            Geometry(host, left.view, right.view);
            Check([FinderiumDualMode switchActivePaneInWindow:host], @"Cannot switch back");
            Check(controllers[0].activeContainer == left, @"Left container was not restored");

            NSRect frame = host.frame; frame.size.width = 1400;
            [host setFrame:frame display:YES];
            Geometry(host, left.view, right.view);
            [PairSplit(host) setPosition:450 ofDividerAtIndex:0];
            Geometry(host, left.view, right.view);
            host.tabGroup.selectedWindow = third;
            host.tabGroup.selectedWindow = host;
            Check([FinderiumDualMode isDualForWindow:host], @"Switching tabs destroyed the pair");
            [FinderiumDualMode restoreForClosingWindow:third];
            Check([FinderiumDualMode isDualForWindow:host], @"Closing an unrelated tab restored all pairs");

            Check([FinderiumDualMode toggleForWindow:host], @"Cannot unpair");
            Check(right.sidebarSplitViewController.splitView.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionLeftToRight, @"Right sidebar direction not restored");
            Check([FinderiumDualMode pairedTabTitlesForWindow:host].count == 0, @"Joined tab survived unpair");
            Check(left.sidebarSplitViewController.splitViewItems.firstObject.allowsFullHeightLayout == oldFullHeight, @"Sidebar full-height setting not restored");
            Check(left.sidebarSplitViewController.splitViewItems.lastObject.automaticallyAdjustsSafeAreaInsets == oldSafeArea, @"Safe-area setting not restored");
            Check(left.sidebarSplitViewController.splitViewItems.firstObject.maximumThickness == 600, @"Sidebar width setting not restored");
            Check(left.view.superview == hostRoot && right.view.superview == secondRoot, @"Browsers did not return to their roots");
            Check(host.contentView == hostRoot && second.contentView == secondRoot, @"Unpair changed root identities");
            Check(left.containerLayoutManager.browserViewContentInsets.top == 68 &&
                  right.containerLayoutManager.browserViewContentInsets.top == 68, @"Original insets were not restored");
            for (NSLayoutConstraint *constraint in oldConstraints) Check(constraint.active, @"Original constraints were not restored");
            Check([host.tabGroup.windows isEqualToArray:@[host,second,third]], @"Original tab order was not restored");
            Check(![FinderiumDualMode isDualForWindow:host], @"Pair state survived unpair");
            Check(host.toolbar==originalToolbar && host.toolbar.visible && FINativeToolbarView(host).alphaValue==1,@"Unpair did not restore the common native toolbar");

            // Cmd-U must also work in ordinary, non-maximized Finder windows.
            for (NSNumber *width in @[@640, @800, @959]) {
                NSRect frame=host.frame; frame.size.width=width.doubleValue;
                [host setFrame:frame display:YES]; Settle();
                [host makeFirstResponder:left.view];
                NSEvent *shortcut=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                    modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:host.windowNumber context:nil
                    characters:@"u" charactersIgnoringModifiers:@"u" isARepeat:NO keyCode:32];
                Check(FIHandleKeyEvent(shortcut,host)==nil && [FinderiumDualMode isDualForWindow:host],
                    [NSString stringWithFormat:@"Cmd-U ignored an ordinary %@-point window",width]);
                Settle(); Geometry(host,left.view,right.view);
                Check(!(host.styleMask & NSWindowStyleMaskFullScreen),@"Dual Mode entered fullscreen");
                Check(NSWidth(host.contentLayoutRect)>=MIN(960,NSWidth(host.screen.visibleFrame))-.5,
                    @"Dual Mode did not make room for both panes");
                Check(FIHandleKeyEvent(shortcut,host)==nil && ![FinderiumDualMode isDualForWindow:host],
                    @"Cmd-U did not restore ordinary tabs");
                Settle();
            }
            // A second round verifies that method hooks and state are reusable.
            Check([FinderiumDualMode toggleForWindow:host], @"Second pairing failed");
            Geometry(host, left.view, right.view);
            CFPreferencesSetAppValue(CFSTR("serviceEnabled"), kCFBooleanFalse, (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences();
            Check(!FIFlag(@"tabsEnabled", YES) && !FIFlag(@"cutPasteEnabled", YES), @"Stopped service still enables features");
            Check(![FinderiumDualMode isDualForWindow:host], @"Stop service left a live pair");
            Check(left.view.superview == hostRoot && right.view.superview == secondRoot, @"Stop service did not restore browser roots");
            Check(FindJoinedTab(host.contentView.superview) == nil, @"Stop service left custom titlebar tabs");
            NSString *stoppedStatus = [NSString stringWithContentsOfFile:FIStatusPath encoding:NSUTF8StringEncoding error:NULL];
            Check([stoppedStatus containsString:@"service=0"], @"Stop service was not acknowledged");
            CFPreferencesSetAppValue(CFSTR("serviceEnabled"), kCFBooleanTrue, (__bridge CFStringRef)FIFinderiumPreferencesSuite);
            FIApplyPreferences();
            Check(FIFlag(@"tabsEnabled", YES), @"Start service did not restore feature settings");
            Check([FinderiumDualMode toggleForWindow:host], @"Cannot enter Dual Mode after service restart");
            Geometry(host,left.view,right.view);
            [FinderiumDualMode restoreAll];
            Check(![FinderiumDualMode isDualForWindow:host], @"restoreAll left a live pair");
            [host.tabGroup removeWindow:second];
            [host.tabGroup removeWindow:third];
            Check(![FinderiumDualMode toggleForWindow:host], @"Dual mode grabbed an unrelated window");
            NSLog(@"PASS: two constrained panes, unchanged window roots, native active container, resize, divider, tab switch, round-trip and scoped restore");
        } @catch (NSException *exception) {
            NSLog(@"FAIL: %@", exception.reason);
            return 1;
        } @finally {
            [FinderiumDualMode restoreAll];
            for (NSWindowController *controller in controllers) [controller.window orderOut:nil];
            [NSUserDefaults.standardUserDefaults removePersistentDomainForName:FIFinderiumPreferencesSuite];
            [[NSFileManager defaultManager] removeItemAtPath:FIStatusPath error:NULL];
        }
    }
    return 0;
}
