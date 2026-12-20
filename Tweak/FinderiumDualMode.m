#import "FinderiumTweak.h"
#import <objc/message.h>
#import <objc/runtime.h>

// Borrow only the browser container. The window's content controller, native
// titlebar, toolbar and layout guides remain owned by their original windows.
static const void *FIPairOwnerKey = &FIPairOwnerKey;
static const void *FIInsetOverrideKey = &FIInsetOverrideKey;

static id FIObject(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 2 || signature.methodReturnType[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}
static BOOL FISetObject(id object, NSString *name, id value) {
    SEL selector = NSSelectorFromString(name);
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 3 || signature.methodReturnType[0] != 'v' ||
        [signature getArgumentTypeAtIndex:2][0] != '@') return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(object, selector, value);
    return YES;
}

static NSMutableDictionary<NSString *, NSValue *> *FIHooks(void) {
    static NSMutableDictionary *hooks;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ hooks = [NSMutableDictionary dictionary]; });
    return hooks;
}
static NSString *FIHookKey(Class cls, SEL selector) {
    return [NSString stringWithFormat:@"%@/%@", NSStringFromClass(cls), NSStringFromSelector(selector)];
}
static IMP FIOriginal(id object, SEL selector) {
    for (Class cls = object_getClass(object); cls; cls = class_getSuperclass(cls)) {
        NSValue *value = FIHooks()[FIHookKey(cls, selector)];
        if (value) return value.pointerValue;
    }
    return NULL;
}
static BOOL FIHook(id object, NSString *name, IMP replacement) {
    SEL selector = NSSelectorFromString(name);
    Class cls = object_getClass(object);
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NO;
    NSString *key = FIHookKey(cls, selector);
    if (FIHooks()[key]) return YES;
    IMP original = method_getImplementation(method);
    // Do not install our replacement twice on a KVO subclass inheriting it.
    if (original == replacement) return YES;
    FIHooks()[key] = [NSValue valueWithPointer:original];
    class_replaceMethod(cls, selector, replacement, method_getTypeEncoding(method));
    return YES;
}
static void FIBrowserViewChange(id object, SEL selector) {
    if (objc_getAssociatedObject(object, FIPairOwnerKey)) return;
    IMP original = FIOriginal(object, selector);
    if (original) ((void (*)(id, SEL))original)(object, selector);
}
static void FIBrowserContainerChange(id object, SEL selector, id container) {
    if (objc_getAssociatedObject(object, FIPairOwnerKey)) return;
    IMP original = FIOriginal(object, selector);
    if (original) ((void (*)(id, SEL, id))original)(object, selector, container);
}
static void FIBrowserInsets(id object, SEL selector, NSEdgeInsets insets) {
    // The pane is already below the common toolbar and its own control row.
    // Finder must not insert the old window header a second time into its list.
    if (objc_getAssociatedObject(object, FIInsetOverrideKey)) insets.top = 0;
    IMP original = FIOriginal(object, selector);
    if (original) ((void (*)(id, SEL, NSEdgeInsets))original)(object, selector, insets);
}

@interface FinderiumDualSplitView : NSSplitView
@end
@implementation FinderiumDualSplitView
- (NSView *)hitTest:(NSPoint)point { return self.alphaValue==0 ? nil : [super hitTest:point]; }
- (NSArray *)accessibilityChildren { return self.alphaValue==0 ? @[] : [super accessibilityChildren]; }
@end

@interface FinderiumPaneView : NSView
@property (nonatomic, weak) NSView *body;
@end
@implementation FinderiumPaneView
- (void)layout {
    [super layout];
    // NSSplitView sizes arranged views directly. Invalidate the borrowed
    // subtree as well, even when its old window has not requested a layout.
    self.body.needsLayout = YES;
    [self.body layoutSubtreeIfNeeded];
}
@end

@interface FinderiumPaneBody : NSView
@property (nonatomic, weak) NSView *browser;
@end
@implementation FinderiumPaneBody
- (void)layout {
    [super layout];
    self.browser.needsLayout = YES;
    [self.browser layoutSubtreeIfNeeded];
}
@end

@interface FinderiumBorrowedPane : NSObject
@property (nonatomic, weak) NSWindow *source;
@property (nonatomic, strong) NSViewController *contentController;
@property (nonatomic, strong) NSViewController *container;
@property (nonatomic, strong) NSView *browserView;
@property (nonatomic, strong) NSView *originalParent;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *originalConstraints;
@property (nonatomic) NSRect originalFrame;
@property (nonatomic) BOOL originalTranslates;
@property (nonatomic) NSAutoresizingMaskOptions originalAutoresizing;
@property (nonatomic, strong) id layoutManager;
@property (nonatomic, strong) NSSplitViewController *sidebarController;
@property (nonatomic, strong) NSArray<NSDictionary *> *splitItemSettings;
@property (nonatomic) CGFloat originalInlineThickness;
@property (nonatomic) NSUserInterfaceLayoutDirection originalSplitDirection;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSURL *folderURL;
@property (nonatomic) NSEdgeInsets originalInsets;
@property (nonatomic) BOOL overridesInsets;
@property (nonatomic, strong) NSView *view;
@property (nonatomic, strong) NSView *body;
@property (nonatomic, strong) FinderiumChromeBar *bar;
@property (nonatomic, strong) NSLayoutConstraint *barHeight;
@property (nonatomic, strong) FinderiumAddressBar *addressBar;
@property (nonatomic, strong) NSLayoutConstraint *addressHeight;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *embeddingConstraints;
@end
@implementation FinderiumBorrowedPane
@end

@interface FinderiumDualPair : NSObject <NSSplitViewDelegate>
@property (nonatomic, weak) NSWindow *host;
@property (nonatomic, strong) NSWindow *second;
@property (nonatomic, strong) FinderiumBorrowedPane *left;
@property (nonatomic, strong) FinderiumBorrowedPane *right;
@property (nonatomic, strong) NSSplitView *split;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *constraints;
@property (nonatomic, strong) id mouseMonitor;
@property (nonatomic) NSUInteger secondIndex;
@property (nonatomic) BOOL activeRight;
@property (nonatomic) BOOL restoring;
@property (nonatomic, strong) NSLayoutConstraint *topConstraint;
@end
@implementation FinderiumDualPair
- (CGFloat)splitView:(NSSplitView *)split constrainMinCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index {
    return MIN(300, NSWidth(split.bounds) / 2);
}
- (CGFloat)splitView:(NSSplitView *)split constrainMaxCoordinate:(CGFloat)proposed ofSubviewAt:(NSInteger)index {
    return NSWidth(split.bounds) - MIN(300, NSWidth(split.bounds) / 2);
}
- (BOOL)splitView:(NSSplitView *)split canCollapseSubview:(NSView *)view { return NO; }
@end

static NSMapTable<NSWindow *, FinderiumDualPair *> *FIPairs(void) {
    static NSMapTable *pairs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ pairs = [NSMapTable weakToStrongObjectsMapTable]; });
    return pairs;
}
static FinderiumDualPair *FIPairForSource(NSWindow *window) {
    FinderiumDualPair *pair = [FIPairs() objectForKey:window];
    if (pair) return pair;
    for (NSWindow *host in FIPairs()) {
        pair = [FIPairs() objectForKey:host];
        if (pair.second == window) return pair;
    }
    return nil;
}

@implementation FinderiumDualMode

+ (NSWindow *)neighborForWindow:(NSWindow *)host {
    NSArray<NSWindow *> *windows = host.tabGroup.windows;
    NSUInteger index = [windows indexOfObjectIdenticalTo:host];
    if (index == NSNotFound || windows.count < 2) return nil;
    NSWindow *neighbor = index + 1 < windows.count ? windows[index + 1] : windows[index - 1];
    return FIIsFolderWindow(neighbor) && !FIPairForSource(neighbor) ? neighbor : nil;
}
+ (BOOL)isDualForWindow:(NSWindow *)window { return [FIPairs() objectForKey:window] != nil; }
+ (NSView *)browserRootForWindow:(NSWindow *)window {
    FinderiumDualPair *pair=[FIPairs() objectForKey:window];
    return pair.split ?: window.contentView;
}

+ (NSURL *)folderURLForSourceWindow:(NSWindow *)window {
    FinderiumDualPair *pair = FIPairForSource(window);
    if (!pair) return FIWindowFolderURL(window);
    if (window == pair.second) {
        pair.right.folderURL = FIWindowFolderURL(window);
        return pair.right.folderURL;
    }
    // Finder binds the focused right container into the host controller.
    // Preserve the left address while that controller represents the right pane.
    if (!pair.activeRight) pair.left.folderURL = FIWindowFolderURL(window);
    return pair.left.folderURL;
}
+ (NSArray<NSString *> *)pairedFolderPathsForWindow:(NSWindow *)window {
    FinderiumDualPair *pair = [FIPairs() objectForKey:window];
    if (!pair) return @[];
    return @[[self folderURLForSourceWindow:pair.host].absoluteString ?: @"",
             [self folderURLForSourceWindow:pair.second].absoluteString ?: @""];
}

+ (NSString *)layoutReportForWindow:(NSWindow *)window {
    FinderiumDualPair *pair = [FIPairs() objectForKey:window];
    if (!pair) return @"single";
    return [NSString stringWithFormat:@"active=%@ split=%@ left=%@ right=%@",
        pair.activeRight ? @"right" : @"left", NSStringFromRect(pair.split.frame),
        NSStringFromRect(pair.left.browserView.frame), NSStringFromRect(pair.right.browserView.frame)];
}
+ (NSArray<NSString *> *)pairedTabTitlesForWindow:(NSWindow *)window {
    FinderiumDualPair *pair = [FIPairs() objectForKey:window];
    if (!pair) return @[];
    // Read the source windows, not the last rendered pane titles: the tab
    // poller must detect navigation in the borrowed (hidden) right window.
    return @[pair.left.source.title.length ? pair.left.source.title : @"Finder",
             pair.right.source.title.length ? pair.right.source.title : @"Finder"];
}
+ (BOOL)isBorrowedWindow:(NSWindow *)window {
    FinderiumDualPair *pair = FIPairForSource(window);
    return pair && pair.second == window;
}
+ (BOOL)redirectPresentationForBorrowedWindow:(NSWindow *)window {
    FinderiumDualPair *pair = FIPairForSource(window);
    if (!pair || pair.restoring || pair.second != window || !pair.host) return NO;
    // Finder's folder-open path presents the container's original window.
    // Its browser lives in our right pane; presenting that empty window would
    // hide the real split and expose Finder's orphaned native header.
    pair.host.tabGroup.selectedWindow = pair.host;
    [pair.host makeKeyAndOrderFront:nil];
    [self activatePair:pair right:YES focus:YES];
    FIAttachTabStrip(pair.host);
    return YES;
}

+ (FinderiumBorrowedPane *)preparePane:(NSWindow *)window {
    NSViewController *content = window.contentViewController;
    NSViewController *container = FIObject(content, @"browserContainerController");
    if (![container isKindOfClass:NSViewController.class]) return nil;
    NSView *browser = container.view;
    if (!browser || !browser.superview || browser == window.contentView || browser.window != window) return nil;
    if (![content respondsToSelector:NSSelectorFromString(@"addBrowserContainerView")] ||
        ![content respondsToSelector:NSSelectorFromString(@"removeBrowserContainerView")]) return nil;
    id manager = FIObject(container, @"containerLayoutManager");
    NSMethodSignature *getter = [manager methodSignatureForSelector:NSSelectorFromString(@"browserViewContentInsets")];
    NSMethodSignature *setter = [manager methodSignatureForSelector:NSSelectorFromString(@"setBrowserViewContentInsets:")];
    if (!getter || !setter || getter.methodReturnLength != sizeof(NSEdgeInsets) ||
        setter.numberOfArguments != 3 || strcmp(getter.methodReturnType, [setter getArgumentTypeAtIndex:2]) != 0) return nil;

    FinderiumBorrowedPane *pane = [FinderiumBorrowedPane new];
    pane.source = window;
    pane.title = window.title.length ? window.title : @"Finder";
    pane.folderURL = FIWindowFolderURL(window);
    pane.contentController = content;
    pane.container = container;
    pane.browserView = browser;
    pane.originalParent = browser.superview;
    pane.originalFrame = browser.frame;
    pane.originalTranslates = browser.translatesAutoresizingMaskIntoConstraints;
    pane.originalAutoresizing = browser.autoresizingMask;
    pane.layoutManager = manager;
    id sidebar = FIObject(container, @"sidebarSplitViewController");
    if ([sidebar isKindOfClass:NSSplitViewController.class]) {
        pane.sidebarController = sidebar;
        pane.originalSplitDirection = pane.sidebarController.splitView.userInterfaceLayoutDirection;
        pane.originalInlineThickness = pane.sidebarController.minimumThicknessForInlineSidebars;
        NSMutableArray *settings = [NSMutableArray array];
        for (NSSplitViewItem *item in pane.sidebarController.splitViewItems) {
            [settings addObject:@{@"item":item, @"fullHeight":@(item.allowsFullHeightLayout),
                @"safeArea":@(item.automaticallyAdjustsSafeAreaInsets),
                @"maximum":@(item.maximumThickness), @"automaticMaximum":@(item.automaticMaximumThickness),
                @"fraction":@(item.preferredThicknessFraction), @"resizeCollapse":@(item.canCollapseFromWindowResize)}];
        }
        pane.splitItemSettings = settings;
    }
    pane.originalInsets = ((NSEdgeInsets (*)(id, SEL))objc_msgSend)(manager, NSSelectorFromString(@"browserViewContentInsets"));
    NSMutableArray *constraints = [NSMutableArray array];
    for (NSView *owner = pane.originalParent; owner; owner = owner.superview) {
        for (NSLayoutConstraint *constraint in owner.constraints) {
            if (constraint.firstItem == browser || constraint.secondItem == browser) [constraints addObject:constraint];
        }
    }
    // Finder can keep a full-window width on the browser itself. Retain its
    // internal child layout, but suspend absolute outer sizing while borrowed.
    for (NSLayoutConstraint *constraint in browser.constraints) {
        if (constraint.firstItem == browser && !constraint.secondItem &&
            (constraint.firstAttribute == NSLayoutAttributeWidth || constraint.firstAttribute == NSLayoutAttributeHeight)) {
            [constraints addObject:constraint];
        }
    }
    pane.originalConstraints = constraints;
    return pane;
}

+ (BOOL)installPane:(FinderiumBorrowedPane *)pane {
    if (!FIHook(pane.contentController, @"addBrowserContainerView", (IMP)FIBrowserViewChange) ||
        !FIHook(pane.contentController, @"removeBrowserContainerView", (IMP)FIBrowserViewChange) ||
        !FIHook(pane.contentController, @"setBrowserContainerController:", (IMP)FIBrowserContainerChange) ||
        !FIHook(pane.layoutManager, @"setBrowserViewContentInsets:", (IMP)FIBrowserInsets)) return NO;
    objc_setAssociatedObject(pane.contentController, FIPairOwnerKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(pane.layoutManager, FIInsetOverrideKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    pane.overridesInsets = YES;
    // These are embedded browsers, not window-wide sidebar/titlebar sections.
    // Disable the full-height overlay and its window-relative safe-area tracking.
    pane.sidebarController.minimumThicknessForInlineSidebars = 0;
    for (NSDictionary *settings in pane.splitItemSettings) {
        NSSplitViewItem *item = settings[@"item"];
        item.allowsFullHeightLayout = NO;
        item.automaticallyAdjustsSafeAreaInsets = NO;
        if (item.behavior == NSSplitViewItemBehaviorSidebar) {
            item.preferredThicknessFraction = NSSplitViewItemUnspecifiedDimension;
            item.maximumThickness = MAX(item.minimumThickness, 240);
            item.automaticMaximumThickness = item.maximumThickness;
            item.canCollapseFromWindowResize = NO;
        }
    }

    pane.view = [[FinderiumPaneView alloc] initWithFrame:NSZeroRect];
    pane.view.clipsToBounds = YES;
    pane.body = [[FinderiumPaneBody alloc] initWithFrame:NSZeroRect];
    pane.body.clipsToBounds = YES;
    pane.body.translatesAutoresizingMaskIntoConstraints = NO;
    ((FinderiumPaneView *)pane.view).body = pane.body;
    pane.bar = [[FinderiumChromeBar alloc] initWithHostWindow:pane.source];
    pane.bar.translatesAutoresizingMaskIntoConstraints = NO;
    pane.addressBar = [[FinderiumAddressBar alloc] initWithHostWindow:pane.source];
    pane.addressBar.translatesAutoresizingMaskIntoConstraints = NO;
    pane.addressBar.hidden = FIAddressBarHeight() == 0;
    [pane.view addSubview:pane.body];
    [pane.view addSubview:pane.bar];
    [pane.view addSubview:pane.addressBar];
    pane.barHeight=[pane.bar.heightAnchor constraintEqualToConstant:FIGeometry().toolbarHeight];
    pane.addressHeight=[pane.addressBar.heightAnchor constraintEqualToConstant:FIAddressBarHeight()];
    [NSLayoutConstraint activateConstraints:@[
        [pane.bar.leadingAnchor constraintEqualToAnchor:pane.view.leadingAnchor],
        [pane.bar.trailingAnchor constraintEqualToAnchor:pane.view.trailingAnchor],
        [pane.bar.topAnchor constraintEqualToAnchor:pane.view.topAnchor],
        pane.barHeight,
        [pane.addressBar.leadingAnchor constraintEqualToAnchor:pane.view.leadingAnchor],
        [pane.addressBar.trailingAnchor constraintEqualToAnchor:pane.view.trailingAnchor],
        [pane.addressBar.topAnchor constraintEqualToAnchor:pane.bar.bottomAnchor],
        pane.addressHeight,
        [pane.body.leadingAnchor constraintEqualToAnchor:pane.view.leadingAnchor],
        [pane.body.trailingAnchor constraintEqualToAnchor:pane.view.trailingAnchor],
        [pane.body.topAnchor constraintEqualToAnchor:pane.addressBar.bottomAnchor],
        [pane.body.bottomAnchor constraintEqualToAnchor:pane.view.bottomAnchor]
    ]];
    [NSLayoutConstraint deactivateConstraints:pane.originalConstraints];
    [pane.browserView removeFromSuperview];
    pane.browserView.translatesAutoresizingMaskIntoConstraints = NO;
    pane.browserView.autoresizingMask = NSViewNotSizable;
    [pane.body addSubview:pane.browserView];
    ((FinderiumPaneBody *)pane.body).browser = pane.browserView;
    // Finder may lay out a borrowed browser using its old full window size.
    // Keep an actual constraint boundary, rather than correcting its frame only
    // when the parent happens to receive another layout pass.
    pane.embeddingConstraints = @[
        [pane.browserView.leadingAnchor constraintEqualToAnchor:pane.body.leadingAnchor],
        [pane.browserView.trailingAnchor constraintEqualToAnchor:pane.body.trailingAnchor],
        [pane.browserView.topAnchor constraintEqualToAnchor:pane.body.topAnchor],
        [pane.browserView.bottomAnchor constraintEqualToAnchor:pane.body.bottomAnchor]
    ];
    [NSLayoutConstraint activateConstraints:pane.embeddingConstraints];
    ((void (*)(id, SEL, NSEdgeInsets))objc_msgSend)(pane.layoutManager,
        NSSelectorFromString(@"setBrowserViewContentInsets:"), pane.originalInsets);
    return YES;
}

+ (void)restorePane:(FinderiumBorrowedPane *)pane {
    if (!pane) return;
    [NSLayoutConstraint deactivateConstraints:pane.embeddingConstraints ?: @[]];
    if (pane.browserView.superview != pane.originalParent) {
        [pane.browserView removeFromSuperview];
        [pane.originalParent addSubview:pane.browserView];
    }
    pane.sidebarController.splitView.userInterfaceLayoutDirection = pane.originalSplitDirection;
    pane.sidebarController.minimumThicknessForInlineSidebars = pane.originalInlineThickness;
    for (NSDictionary *settings in pane.splitItemSettings) {
        NSSplitViewItem *item = settings[@"item"];
        item.maximumThickness = [settings[@"maximum"] doubleValue];
        item.automaticMaximumThickness = [settings[@"automaticMaximum"] doubleValue];
        item.preferredThicknessFraction = [settings[@"fraction"] doubleValue];
        item.canCollapseFromWindowResize = [settings[@"resizeCollapse"] boolValue];
        item.allowsFullHeightLayout = [settings[@"fullHeight"] boolValue];
        item.automaticallyAdjustsSafeAreaInsets = [settings[@"safeArea"] boolValue];
    }
    pane.browserView.translatesAutoresizingMaskIntoConstraints = pane.originalTranslates;
    pane.browserView.autoresizingMask = pane.originalAutoresizing;
    pane.browserView.frame = pane.originalFrame;
    [NSLayoutConstraint activateConstraints:pane.originalConstraints];
    objc_setAssociatedObject(pane.contentController, FIPairOwnerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(pane.layoutManager, FIInsetOverrideKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (pane.overridesInsets) {
        ((void (*)(id, SEL, NSEdgeInsets))objc_msgSend)(pane.layoutManager,
            NSSelectorFromString(@"setBrowserViewContentInsets:"), pane.originalInsets);
    }
    [pane.originalParent setNeedsLayout:YES];
}

+ (BOOL)toggleForWindow:(NSWindow *)host {
    if (!FIIsFolderWindow(host)) return NO;
    FinderiumDualPair *pair = [FIPairs() objectForKey:host];
    if (pair) return [self restorePair:pair closing:nil activate:YES];
    if (!FIFlag(@"dualModeEnabled", YES)) return NO;
    NSWindow *second = [self neighborForWindow:host];
    // Do not take a separate window when the group has no adjacent tab.
    if (!second || host.attachedSheet || second.attachedSheet) return NO;
    FinderiumBorrowedPane *left = [self preparePane:host];
    FinderiumBorrowedPane *right = [self preparePane:second];
    if (!left || !right || ![host.windowController respondsToSelector:NSSelectorFromString(@"setActiveContainer:")]) return NO;

    pair = [FinderiumDualPair new];
    pair.host = host;
    pair.second = second;
    pair.left = left;
    pair.right = right;
    pair.secondIndex = [host.tabGroup.windows indexOfObjectIdenticalTo:second];
    NSView *root = host.contentView;
    NSSplitView *split = [[FinderiumDualSplitView alloc] initWithFrame:host.contentLayoutRect];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    split.translatesAutoresizingMaskIntoConstraints = NO;
    split.clipsToBounds = YES;
    split.delegate = pair;
    pair.split = split;
    [FIPairs() setObject:pair forKey:host];
    @try {
        // A normal Finder window is often narrower than two comfortable panes.
        // Make room instead of silently ignoring the Dual Mode shortcut.
        NSRect visible = (host.screen ?: NSScreen.mainScreen).visibleFrame;
        NSRect frame = host.frame;
        CGFloat extraWidth = MAX(0, 960 - NSWidth(host.contentLayoutRect));
        if (extraWidth > 0 && NSWidth(visible) > 0) {
            frame.size.width = MIN(NSWidth(visible), NSWidth(frame) + extraWidth);
            frame.origin.x = MAX(NSMinX(visible), MIN(NSMinX(frame), NSMaxX(visible) - NSWidth(frame)));
            [host setFrame:frame display:YES];
        }
        if (![self installPane:left] || ![self installPane:right]) {
            [self restorePair:pair closing:nil activate:NO];
            return NO;
        }
        // Mirror only the native split geometry. Folder names, lists and
        // sidebar contents retain their normal text and control direction.
        right.sidebarController.splitView.userInterfaceLayoutDirection = NSUserInterfaceLayoutDirectionRightToLeft;
        // Keep Finder's toolbar attached. Removing it changes the template
        // used for later tabs and AppKit's shared tab-group header layout.
        // Only our owned split is placed above the native header surface.
        [root.superview addSubview:split positioned:NSWindowAbove relativeTo:nil];
        [split addArrangedSubview:left.view];
        [split addArrangedSubview:right.view];
        NSLayoutGuide *guide = host.contentLayoutGuide;
        pair.topConstraint=[split.topAnchor constraintEqualToAnchor:root.topAnchor constant:FIGeometry().tabBarHeight];
        pair.constraints = @[
            [split.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
            [split.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
            pair.topConstraint,
            [split.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor]
        ];
        [NSLayoutConstraint activateConstraints:pair.constraints];
        [host.tabGroup removeWindow:second];
        [second orderOut:nil];
        [root.superview layoutSubtreeIfNeeded];
        [split setPosition:NSWidth(split.bounds) / 2 ofDividerAtIndex:0];
        __weak FinderiumDualPair *weakPair = pair;
        pair.mouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
            handler:^NSEvent *(NSEvent *event) {
                FinderiumDualPair *current = weakPair;
                if (current && !current.restoring && event.window == current.host) {
                    NSPoint point = [current.split convertPoint:event.locationInWindow fromView:nil];
                    if (NSPointInRect(point, current.right.view.frame)) [self activatePair:current right:YES focus:NO];
                    else if (NSPointInRect(point, current.left.view.frame)) [self activatePair:current right:NO focus:NO];
                }
                return event;
            }];
        [self activatePair:pair right:NO focus:YES];
        FIAttachTabStrip(host);
        [root.superview layoutSubtreeIfNeeded];
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"[Finderium] Dual Mode cancelled: %@", exception.reason);
        [self restorePair:pair closing:nil activate:NO];
        return NO;
    }
}

+ (NSView *)focusable:(NSView *)view {
    if ([view isKindOfClass:NSTableView.class] || [view isKindOfClass:NSCollectionView.class]) return view;
    for (NSView *child in view.subviews) {
        NSView *found = [self focusable:child];
        if (found) return found;
    }
    return view.acceptsFirstResponder ? view : nil;
}
+ (void)activatePair:(FinderiumDualPair *)pair right:(BOOL)right focus:(BOOL)focus {
    if (pair.restoring) return;
    if (!pair.activeRight) pair.left.folderURL = FIWindowFolderURL(pair.host);
    FinderiumBorrowedPane *pane = right ? pair.right : pair.left;
    if (!FISetObject(pair.host.windowController, @"setActiveContainer:", pane.container)) return;
    pair.activeRight = right;
    if (focus) {
        NSViewController *browser = FIObject(pane.container, @"browserViewController");
        NSView *target = [self focusable:browser.view ?: pane.browserView];
        if (target) [pair.host makeFirstResponder:target];
    }
}
+ (void)activatePaneForSourceWindow:(NSWindow *)window {
    FinderiumDualPair *pair = FIPairForSource(window);
    if (pair) {
        [pair.host makeKeyAndOrderFront:nil];
        [self activatePair:pair right:window == pair.second focus:YES];
    } else {
        [window makeKeyAndOrderFront:nil];
    }
}
+ (BOOL)switchActivePaneInWindow:(NSWindow *)window {
    FinderiumDualPair *pair = [FIPairs() objectForKey:window];
    if (!pair) return NO;
    [self activatePair:pair right:!pair.activeRight focus:YES];
    return YES;
}

+ (BOOL)restorePair:(FinderiumDualPair *)pair closing:(NSWindow *)closing activate:(BOOL)activate {
    if (pair.restoring) return NO;
    pair.restoring = YES;
    NSWindow *host = pair.host;
    if (pair.mouseMonitor) { [NSEvent removeMonitor:pair.mouseMonitor]; pair.mouseMonitor = nil; }
    FISetObject(host.windowController, @"setActiveContainer:", pair.left.container);
    [NSLayoutConstraint deactivateConstraints:pair.constraints ?: @[]];
    [self restorePane:pair.left];
    [self restorePane:pair.right];
    [pair.split removeFromSuperview];
    [FIPairs() removeObjectForKey:host];
    if (closing != pair.second && host && closing != host) {
        NSWindowTabGroup *group = host.tabGroup;
        if (![group.windows containsObject:pair.second]) {
            [group insertWindow:pair.second atIndex:MIN(pair.secondIndex, group.windows.count)];
        }
        if (activate) { group.selectedWindow = host; [host makeKeyAndOrderFront:nil]; }
    } else if (closing == host) {
        [pair.second makeKeyAndOrderFront:nil];
    }
    FIAttachTabStrip(host);
    FIAttachTabStrip(pair.second);
    return YES;
}
+ (void)restoreForClosingWindow:(NSWindow *)window {
    FinderiumDualPair *pair = FIPairForSource(window);
    if (pair) [self restorePair:pair closing:window activate:NO];
}
+ (void)refreshAll {
    for (NSWindow *host in FIPairs()) {
        FinderiumDualPair *pair = [FIPairs() objectForKey:host];
        pair.left.title = pair.left.source.title.length ? pair.left.source.title : @"Finder";
        pair.right.title = pair.right.source.title.length ? pair.right.source.title : @"Finder";
        FinderiumTabStrip *strip=FIWindowTabStrip(host);
        if (strip) {
            NSRect rail=[strip convertRect:strip.bounds toView:nil];
            if (strip.window!=host) rail=[host convertRectFromScreen:[strip.window convertRectToScreen:rail]];
            NSRect content=[host.contentView convertRect:host.contentView.bounds toView:nil];
            pair.topConstraint.constant=NSMaxY(content)-NSMinY(rail);
        }
        pair.left.barHeight.constant=FIGeometry().toolbarHeight;
        pair.right.barHeight.constant=FIGeometry().toolbarHeight;
        for (FinderiumBorrowedPane *pane in @[pair.left,pair.right]) {
            pane.addressHeight.constant = FIAddressBarHeight();
            pane.addressBar.hidden = FIAddressBarHeight() == 0;
            if (!pane.addressBar.hidden) [pane.addressBar refresh];
        }
        [pair.left.bar refresh];
        [pair.right.bar refresh];
        [pair.split setNeedsLayout:YES];
        [host.contentView.superview layoutSubtreeIfNeeded];
    }
}
+ (void)restoreAll {
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSWindow *host in FIPairs()) {
        FinderiumDualPair *pair = [FIPairs() objectForKey:host];
        if (pair) [pairs addObject:pair];
    }
    for (FinderiumDualPair *pair in pairs) [self restorePair:pair closing:nil activate:NO];
}
@end
