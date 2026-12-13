#import "FinderiumTweak.h"

@interface FITestLayoutManager : NSObject
@property NSEdgeInsets browserViewContentInsets;
@end
@implementation FITestLayoutManager
@end

@interface FITestBrowserContainer : NSViewController
@property (nonatomic, strong) FITestLayoutManager *containerLayoutManager;
@property (nonatomic, strong) NSViewController *browserViewController;
@property (nonatomic, strong) NSSplitViewController *sidebarSplitViewController;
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
@end
@implementation FITestBrowserWindowController
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar { return @[@"com.apple.finder.BACK",NSToolbarFlexibleSpaceItemIdentifier,@"views"]; }
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar { return [self toolbarAllowedItemIdentifiers:toolbar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)inserted {
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.view = [NSButton buttonWithTitle:[identifier isEqualToString:@"com.apple.finder.BACK"] ? @"Back" : @"Views" target:nil action:nil];
    item.navigational = [identifier isEqualToString:@"com.apple.finder.BACK"];
    return item;
}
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
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:[@"dual-test." stringByAppendingString:title]];
    FITestBrowserContent *content = [FITestBrowserContent new];
    content.browserContainerController = [FITestBrowserContainer new];
    window.contentViewController = content;
    FITestBrowserWindowController *controller = [[FITestBrowserWindowController alloc] initWithWindow:window];
    window.toolbar.delegate = controller;
    controller.activeContainer = content.browserContainerController;
    return controller;
}
static NSSplitView *PairSplit(NSWindow *window) {
    for (NSView *view in window.contentView.subviews) if ([view isKindOfClass:NSSplitView.class]) return (NSSplitView *)view;
    return nil;
}
static void Geometry(NSWindow *host, NSView *left, NSView *right) {
    [host.contentView layoutSubtreeIfNeeded];
    Settle();
    [host.contentView layoutSubtreeIfNeeded];
    NSSplitView *split = PairSplit(host);
    Check(split != nil, @"Pair split missing");
    NSRect rect = [split convertRect:split.bounds toView:nil];
    Check(NSMaxY(rect) <= NSMaxY(host.contentLayoutRect) + 1, @"Pair overlaps window chrome");
    Check(fabs(NSWidth(rect) - NSWidth(host.contentLayoutRect)) <= 1, @"Pair does not fill the content area");
    for (NSView *view in @[left, right]) {
        NSView *body = view.superview;
        NSView *bar=nil;
        for (NSView *child in body.superview.subviews)
            if ([child isKindOfClass:FinderiumChromeBar.class]) { bar=child; break; }
        Check(bar!=nil,@"Pane toolbar missing");
        NSMutableArray<NSView *> *controls=[NSMutableArray arrayWithArray:bar.subviews];
        NSUInteger buttons=0;
        while (controls.count) {
            NSView *control=controls.lastObject; [controls removeLastObject];
            if ([control isKindOfClass:NSButton.class]) {
                NSRect button=[control convertRect:control.bounds toView:bar];
                Check(NSContainsRect(NSInsetRect(bar.bounds,-.5,-.5),button),@"Pane toolbar button overflows its row");
                Check(NSWidth(button)>=24 && NSHeight(button)>=32,@"Pane toolbar uses undersized hit targets");
                buttons++;
            } else [controls addObjectsFromArray:control.subviews];
        }
        Check(buttons==7,@"Pane toolbar lost a navigation or view-mode button");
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
            BOOL oldFullHeight = left.sidebarSplitViewController.splitViewItems.firstObject.allowsFullHeightLayout;
            BOOL oldSafeArea = left.sidebarSplitViewController.splitViewItems.lastObject.automaticallyAdjustsSafeAreaInsets;
            Check([FinderiumDualMode toggleForWindow:host], @"Could not pair adjacent tabs");
            Check(host.contentView == hostRoot && second.contentView == secondRoot, @"Dual mode replaced a window contentView");
            Check(host.tabGroup.windows.count == 2, @"Pairing changed unrelated tabs");
            Check([FinderiumDualMode isBorrowedWindow:second], @"Guest window not marked as borrowed");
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
            Check([[FinderiumDualMode pairedTabTitlesForWindow:host] isEqualToArray:@[@"A",@"B"]], @"Paired tab loses one folder title");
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
