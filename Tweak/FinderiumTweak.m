#import "FinderiumTweak.h"
#import "FinderiumAlternativeDesign.h"
#import <ApplicationServices/ApplicationServices.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

#ifdef FINDERIUM_CHROME_TESTING
NSString *const FIFinderiumPreferencesSuite = @"com.finderium.chrome-tests";
NSString *const FIStatusPath = @"/tmp/finderium-chrome-tests.status";
#else
NSString *const FIFinderiumPreferencesSuite = @"com.finderium.shared";
NSString *const FIStatusPath = @"/tmp/finderium.status";
#endif

#pragma mark - Toolbar icon size

@interface FinderiumToolbarImageState : NSObject
@property (nonatomic, strong) NSImage *original;
@property (nonatomic, strong) NSImage *applied;
@property (nonatomic) NSSize appliedSize;
@end
@implementation FinderiumToolbarImageState
@end

static const void *FIToolbarImagesKey = &FIToolbarImagesKey;
static NSHashTable<NSControl *> *FIToolbarIconControls(void) {
    static NSHashTable *controls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ controls = [NSHashTable weakObjectsHashTable]; });
    return controls;
}
CGFloat FIToolbarIconScale(void) {
    if (!FIFlag(@"serviceEnabled", YES)) return 1;
    id value = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("toolbarIconScalePercent"),
        (__bridge CFStringRef)FIFinderiumPreferencesSuite));
    double percent = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 100;
    return isfinite(percent) ? MIN(125, MAX(80, percent)) / 100 : 1;
}

static NSImage *FIImageForToolbarSlot(NSControl *control, NSInteger slot) {
    if ([control isKindOfClass:NSSegmentedControl.class])
        return [(NSSegmentedControl *)control imageForSegment:slot];
    return slot == 0 ? ((NSButton *)control).image : ((NSButton *)control).alternateImage;
}
static void FISetToolbarSlotImage(NSControl *control, NSInteger slot, NSImage *image) {
    if ([control isKindOfClass:NSSegmentedControl.class])
        [(NSSegmentedControl *)control setImage:image forSegment:slot];
    else if (slot == 0) ((NSButton *)control).image = image;
    else ((NSButton *)control).alternateImage = image;
}
static void FIRestoreToolbarControlImages(NSControl *control) {
    NSDictionary<NSNumber *, FinderiumToolbarImageState *> *states = objc_getAssociatedObject(control, FIToolbarImagesKey);
    for (NSNumber *key in states) {
        if ([control isKindOfClass:NSSegmentedControl.class] && key.integerValue >= ((NSSegmentedControl *)control).segmentCount) continue;
        FinderiumToolbarImageState *state = states[key];
        // Finder can replace an icon during validation. Never restore over that update.
        if (FIImageForToolbarSlot(control, key.integerValue) == state.applied)
            FISetToolbarSlotImage(control, key.integerValue, state.original);
    }
    objc_setAssociatedObject(control, FIToolbarImagesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void FIRestoreAllToolbarIcons(void) {
    for (NSControl *control in FIToolbarIconControls().allObjects) FIRestoreToolbarControlImages(control);
    [FIToolbarIconControls() removeAllObjects];
}
static void FIScaleToolbarSlot(NSControl *control, NSInteger slot, CGFloat scale, NSSize available, CGFloat minimumGlyphSize) {
    NSImage *current = FIImageForToolbarSlot(control, slot);
    NSMutableDictionary<NSNumber *, FinderiumToolbarImageState *> *states = objc_getAssociatedObject(control, FIToolbarImagesKey);
    if (!current) { [states removeObjectForKey:@(slot)]; return; }
    if (!states) {
        states = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(control, FIToolbarImagesKey, states, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [FIToolbarIconControls() addObject:control];
    }
    FinderiumToolbarImageState *state = states[@(slot)];
    if (!state || (current != state.applied && current != state.original)) {
        state = [FinderiumToolbarImageState new];
        state.original = current;
        states[@(slot)] = state;
    }
    NSSize base = state.original.size;
    if (!isfinite(base.width) || !isfinite(base.height) || base.width <= 0 || base.height <= 0 ||
        available.width <= 0 || available.height <= 0) return;
    // Bound the glyph within the existing native cell; never resize controls,
    // constraints, toolbar items, search fields or the toolbar itself.
    CGFloat baseline = minimumGlyphSize > 0 ? minimumGlyphSize / MAX(base.width, base.height) : 1;
    CGFloat factor = MIN(scale * baseline, MIN(available.width / base.width, available.height / base.height));
    factor = MIN(factor, 28 / MAX(base.width, base.height));
    NSSize size = NSMakeSize(base.width * factor, base.height * factor);
    if (current == state.applied && NSEqualSizes(size, state.appliedSize)) return;
    NSImageSymbolConfiguration *configuration = [NSImageSymbolConfiguration
        configurationWithPointSize:MAX(1, size.height) weight:NSFontWeightRegular];
    NSImage *symbol = [state.original imageWithSymbolConfiguration:configuration];
    NSImage *image = [(symbol ?: state.original) copy];
    image.size = size;
    state.applied = image;
    state.appliedSize = size;
    FISetToolbarSlotImage(control, slot, image);
    control.needsDisplay = YES;
}
static void FIApplyToolbarIconSizing(NSView *root, CGFloat scale, CGFloat minimumGlyphSize) {
    if (!root || !isfinite(scale)) return;
    scale = MIN(1.25, MAX(.8, scale));
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:root];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view isKindOfClass:NSButton.class] || [view isKindOfClass:NSSegmentedControl.class]) {
            NSControl *control = (NSControl *)view;
            if (minimumGlyphSize == 0 && fabs(scale - 1) < .001) FIRestoreToolbarControlImages(control);
            else if ([control isKindOfClass:NSButton.class]) {
                NSButton *button = (NSButton *)control;
                if (button.imagePosition != NSImageOnly && button.title.length) { FIRestoreToolbarControlImages(button); continue; }
                NSSize available = NSMakeSize(MAX(0, NSWidth(button.bounds) - 8), MAX(0, NSHeight(button.bounds) - 6));
                FIScaleToolbarSlot(button, 0, scale, available, minimumGlyphSize);
                FIScaleToolbarSlot(button, 1, scale, available, minimumGlyphSize);
            } else {
                NSSegmentedControl *segments = (NSSegmentedControl *)control;
                for (NSInteger index = 0; index < segments.segmentCount; index++) {
                    if ([segments labelForSegment:index].length) {
                        NSMutableDictionary *states = objc_getAssociatedObject(segments, FIToolbarImagesKey);
                        FinderiumToolbarImageState *state = states[@(index)];
                        if (state && [segments imageForSegment:index] == state.applied)
                            [segments setImage:state.original forSegment:index];
                        [states removeObjectForKey:@(index)];
                        continue;
                    }
                    CGFloat width = [segments widthForSegment:index];
                    if (width <= 0 && segments.segmentCount > 0) width = NSWidth(segments.bounds) / segments.segmentCount;
                    CGFloat menu = [segments menuForSegment:index] ? 10 : 0;
                    NSSize available = NSMakeSize(MAX(0, width - 12 - menu), MAX(0, NSHeight(segments.bounds) - 6));
                    FIScaleToolbarSlot(segments, index, scale, available, minimumGlyphSize);
                }
            }
            // Native controls own their internal drawing views. Do not visit those.
            continue;
        }
        if ([view isKindOfClass:NSTextField.class]) continue;
        [views addObjectsFromArray:view.subviews];
    }
}
void FIApplyToolbarIconScale(NSView *root, CGFloat scale) {
    FIApplyToolbarIconSizing(root, scale, 0);
}
static void FIApplyNativeToolbarIconScale(NSWindow *window) {
    if (!window.toolbar || !window.contentView.superview) return;
    CGFloat scale = FIToolbarIconScale();
    BOOL customToolbar=FIFlag(@"tabsEnabled", YES);
    if (!customToolbar && fabs(scale - 1) < .001 && FIToolbarIconControls().count == 0) return;
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:window.contentView.superview];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if (view == window.contentView) continue;
        if ([NSStringFromClass(view.class) containsString:@"NSToolbarView"]) {
            FIApplyToolbarIconSizing(view, scale, customToolbar ? 18 : 0);
            // Only the toolbar, never the tab strip, sidebar or file contents.
            continue;
        }
        [views addObjectsFromArray:view.subviews];
    }
}

#pragma mark - Preferences

BOOL FIFlag(NSString *key, BOOL fallback) {
    if (![key isEqualToString:@"serviceEnabled"] && !FIFlag(@"serviceEnabled", YES)) return NO;
    if (FIPaletteIsFlat(FIDesign(@"finderDesign")) &&
        [@[@"liquidGlassEnabled",@"clearGlassEnabled",@"contentTintEnabled",@"toolbarTintEnabled",@"alternativeAppearanceEnabled"] containsObject:key]) return NO;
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

// Paint materials under native controls, never tint text with a window overlay.
@interface FinderiumDesignTint : NSView
@property (nonatomic, copy) NSString *theme;
@property (nonatomic, copy) NSString *role;
@property (nonatomic) BOOL sidebar;
@end
@implementation FinderiumDesignTint
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    if ([self.role isEqual:@"Toolbar"] && FIFlag(@"toolbarTintEnabled",NO)) {
        FIDrawModernToolbarTint(self.window,self.bounds); return;
    }
    NSColor *color = FIWindowPalette(self.window, self.theme, self.role ?: @"Content");
    if ([self.role isEqual:@"Content"] && FIFlag(@"contentTintEnabled",NO)) {
        NSColor *rgb=[color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        BOOL dark=rgb.redComponent*.2126+rgb.greenComponent*.7152+rgb.blueComponent*.0722<.5;
        NSColor *pink=[NSColor colorWithSRGBRed:dark ? .42 : .95 green:dark ? .26 : .78 blue:dark ? .55 : .90 alpha:1];
        NSColor *blue=[NSColor colorWithSRGBRed:dark ? .15 : .65 green:dark ? .32 : .85 blue:dark ? .48 : .91 alpha:1];
        CGFloat alpha=FIBackgroundOpacity();
        NSGradient *gradient=[[NSGradient alloc] initWithStartingColor:[[color blendedColorWithFraction:.45 ofColor:pink] colorWithAlphaComponent:alpha]
            endingColor:[[color blendedColorWithFraction:.45 ofColor:blue] colorWithAlphaComponent:alpha]];
        [gradient drawInRect:self.bounds angle:0];
        return;
    }
    if ([self.role isEqual:@"Content"]) color=[color colorWithAlphaComponent:FIBackgroundOpacity()];
    if (self.sidebar && FIPaletteHasRole(self.theme,@"Sidebar bottom")) {
        NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[color colorWithAlphaComponent:.16]
            endingColor:[FIPaletteColor(self.theme,@"Sidebar bottom") colorWithAlphaComponent:.16]];
        [gradient drawInRect:self.bounds angle:self.isFlipped ? 90 : -90]; return;
    }
    if (self.sidebar && !FIPaletteIsFlat(self.theme)) color = [color colorWithAlphaComponent:.16];
    [color setFill];
    NSRectFill(self.bounds);
}

@end

// Flat palette surfaces preserve the native glass controls above them.
@interface FinderiumDesignSurface : NSView
@property (nonatomic, strong) FinderiumDesignTint *tint;
@property (nonatomic, strong) NSVisualEffectView *glass;
@property (nonatomic, copy) NSString *theme;
@property (nonatomic, copy) NSString *role;
@property (nonatomic) BOOL sidebar;
@end
@implementation FinderiumDesignSurface
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        _glass=[[NSVisualEffectView alloc] initWithFrame:self.bounds];
        _glass.material=NSVisualEffectMaterialUnderWindowBackground;
        _glass.blendingMode=NSVisualEffectBlendingModeBehindWindow;
        _glass.state=NSVisualEffectStateActive;
        _glass.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        _glass.hidden=YES;
        [self addSubview:_glass];
        _tint = [[FinderiumDesignTint alloc] initWithFrame:self.bounds];
        _tint.wantsLayer = YES;
        _tint.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_tint];
    }
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)setTheme:(NSString *)theme {
    _theme = [theme copy];
    self.tint.theme = theme;
    self.tint.needsDisplay = YES;
}
- (void)setRole:(NSString *)role { _role = [role copy]; self.tint.role = role; self.tint.needsDisplay = YES; }
- (void)setSidebar:(BOOL)sidebar { _sidebar = sidebar; self.tint.sidebar = sidebar; self.tint.needsDisplay = YES; }
@end

@interface FinderiumFileSeparator : NSView
@end
@implementation FinderiumFileSeparator
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
    NSString *theme = FIDesign(@"finderDesign");
    if (FIPaletteHasRole(theme,@"Separator") && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
        [FIPaletteColor(theme,@"Separator") setFill]; NSRectFill(self.bounds); return;
    }
    CGFloat opacity = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast ? .40 : dark ? .16 : .13;
    [[(dark ? NSColor.whiteColor : NSColor.blackColor) colorWithAlphaComponent:opacity] setFill];
    NSRectFill(self.bounds);
}
@end

@interface FinderiumDesignState : NSObject
@property (nonatomic, strong) NSAppearance *appearance;
@property (nonatomic) BOOL opaque;
@property (nonatomic, strong) NSMapTable<NSTableRowView *, FinderiumFileSeparator *> *separators;
@property (nonatomic, strong) NSColor *windowBackground;
@property (nonatomic, strong) NSMapTable<NSView *, FinderiumDesignSurface *> *surfaces;
@property (nonatomic, strong) NSMapTable<NSView *, NSDictionary *> *backgrounds;
@end
@implementation FinderiumDesignState
@end

static NSSet<NSView *> *FISidebarRoots(NSWindow *window) {
    NSMutableSet<NSView *> *roots = [NSMutableSet set];
    NSMutableArray<NSViewController *> *controllers = [NSMutableArray array];
    if (window.contentViewController) [controllers addObject:window.contentViewController];
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    if (window.contentView) [views addObject:window.contentView];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view.nextResponder isKindOfClass:NSViewController.class])
            [controllers addObject:(NSViewController *)view.nextResponder];
        if ([view isKindOfClass:NSSplitView.class] &&
            [((NSSplitView *)view).delegate isKindOfClass:NSViewController.class])
            [controllers addObject:(NSViewController *)((NSSplitView *)view).delegate];
        [views addObjectsFromArray:view.subviews];
    }
    NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    while (controllers.count) {
        NSViewController *controller = controllers.lastObject;
        [controllers removeLastObject];
        if ([visited containsObject:controller]) continue;
        [visited addObject:controller];
        if ([controller isKindOfClass:NSSplitViewController.class])
            for (NSSplitViewItem *item in ((NSSplitViewController *)controller).splitViewItems)
                if (item.behavior == NSSplitViewItemBehaviorSidebar) [roots addObject:item.viewController.view];
        [controllers addObjectsFromArray:controller.childViewControllers];
    }
    return roots;
}

// Finder may wrap its file view in an intermediate document container.
static BOOL FIContainsFileView(NSView *document) {
    if (!document) return NO;
    NSMutableArray<NSView *> *pending=[NSMutableArray arrayWithObject:document];
    while (pending.count) {
        NSView *view=pending.lastObject; [pending removeLastObject];
        if ([view isKindOfClass:NSTableView.class] || [view isKindOfClass:NSCollectionView.class]) return YES;
        if ([view isKindOfClass:NSTextView.class] || [NSStringFromClass(view.class) containsString:@"WebView"]) continue;
        [pending addObjectsFromArray:view.subviews];
    }
    return NO;
}

static void FIApplyCurrentWindowDesign(NSWindow *window, BOOL enabled) {
    static char stateKey;
    FinderiumDesignState *state = objc_getAssociatedObject(window, &stateKey);
    NSString *theme = FIDesign(@"finderDesign");
    if (!enabled || !FIFlag(@"serviceEnabled", YES)) {
        if (state) {
            window.appearance = state.appearance;
            window.backgroundColor = state.windowBackground;
            window.opaque=state.opaque;
            for (NSView *line in state.separators.objectEnumerator) [line removeFromSuperview];
            for (NSView *view in state.backgrounds) {
                NSDictionary *saved = [state.backgrounds objectForKey:view];
                id color = saved[@"color"];
                if (color == NSNull.null) color = nil;
                if ([view isKindOfClass:NSScrollView.class]) {
                    ((NSScrollView *)view).backgroundColor = color;
                    ((NSScrollView *)view).drawsBackground = [saved[@"draws"] boolValue];
                } else if ([view isKindOfClass:NSClipView.class]) {
                    ((NSClipView *)view).backgroundColor = color;
                    ((NSClipView *)view).drawsBackground = [saved[@"draws"] boolValue];
                } else if ([view isKindOfClass:NSTableView.class]) {
                    ((NSTableView *)view).backgroundColor = color;
                    ((NSTableView *)view).usesAlternatingRowBackgroundColors = [saved[@"alternating"] boolValue];
                } else if ([view isKindOfClass:NSCollectionView.class]) {
                    id colors = saved[@"colors"];
                    ((NSCollectionView *)view).backgroundColors = colors == NSNull.null ? nil : colors;
                }
            }
            for (NSTableRowView *row in state.backgrounds) {
                NSDictionary *saved = [state.backgrounds objectForKey:row];
                if ([row isKindOfClass:NSTableRowView.class] && saved[@"rowColor"])
                    row.backgroundColor = saved[@"rowColor"] == NSNull.null ? nil : saved[@"rowColor"];
            }
            for (NSView *surface in state.surfaces.objectEnumerator) [surface removeFromSuperview];
            objc_setAssociatedObject(window, &stateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!state) {
        state = [FinderiumDesignState new];
        state.appearance = window.appearance;
        state.opaque=window.opaque;
        state.windowBackground = window.backgroundColor;
        state.surfaces = [NSMapTable weakToStrongObjectsMapTable];
        state.backgrounds = [NSMapTable weakToStrongObjectsMapTable];
        state.separators = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(window, &stateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSAppearance *appearance = [NSAppearance appearanceNamed:FIDesignDark(theme) ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    if (window.appearance != appearance) window.appearance = appearance;
    NSColor *content = FIWindowPalette(window,theme, @"Content");
    BOOL glass=FIFlag(@"liquidGlassEnabled",NO) && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    BOOL translucent=glass || FITransparentBackground();
    BOOL decorated=translucent || FIFlag(@"contentTintEnabled",NO);
    window.opaque=FIPaletteIsFlat(theme) ? YES : translucent ? NO : state.opaque;
    window.backgroundColor=translucent ? NSColor.clearColor : content;
    NSColor *fileBackground=decorated ? NSColor.clearColor : content;
    NSView *root = window.contentView.superview;
    if (!root) return;
    NSSet *sidebarRoots = FISidebarRoots(window);
    NSMapTable<NSView *, NSString *> *targets = [NSMapTable strongToStrongObjectsMapTable];
    [targets setObject:@"Content" forKey:window.contentView];
    NSMutableArray *views = [NSMutableArray arrayWithObject:root];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view isKindOfClass:FinderiumDesignSurface.class] || [view isKindOfClass:FinderiumFileSeparator.class]) continue;
        NSString *name = NSStringFromClass(view.class);
        if ([name containsString:@"QuickLook"] || [name hasPrefix:@"QL"] || [name containsString:@"WebView"] || [view isKindOfClass:NSTextView.class]) continue;
        if ([sidebarRoots containsObject:view] || ([view isKindOfClass:NSVisualEffectView.class] && ((NSVisualEffectView *)view).material == NSVisualEffectMaterialSidebar)) {
            [targets setObject:@"Sidebar" forKey:view];
            continue;
        }
        // Native materials, native glass controls, focus and selection are preserved.
        if ([name containsString:@"NSTitlebarView"]) [targets setObject:@"Tab strip" forKey:view];
        if ([name containsString:@"NSToolbarView"]) [targets setObject:@"Toolbar" forKey:view];
        if ([view isDescendantOf:window.contentView]) {
            NSDictionary *saved = [state.backgrounds objectForKey:view];
            if ([view isKindOfClass:NSTableView.class]) {
                NSTableView *table = (NSTableView *)view;
                [table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *row, NSInteger index) {
                    if (!row) return;
                    if (![state.backgrounds objectForKey:row]) [state.backgrounds setObject:@{@"rowColor":row.backgroundColor ?: NSNull.null} forKey:row];
                    row.backgroundColor = fileBackground;
                    FinderiumFileSeparator *line = [state.separators objectForKey:row];
                    BOOL visible = index >= 0 && index < table.numberOfRows-1 && !row.isGroupRowStyle && table.style != NSTableViewStyleSourceList;
                    if (!line && visible) {
                        line = [[FinderiumFileSeparator alloc] initWithFrame:NSZeroRect];
                        [row addSubview:line];
                        [state.separators setObject:line forKey:row];
                    }
                    if (line) {
                        CGFloat pixel = 1/MAX(1,window.backingScaleFactor);
                        line.frame = NSMakeRect(8,row.isFlipped ? NSHeight(row.bounds)-pixel : 0,MAX(0,NSWidth(row.bounds)-16),pixel);
                        line.autoresizingMask = NSViewWidthSizable;
                        line.hidden = !visible || row.isSelected;
                        line.needsDisplay = YES;
                    }
                }];
                if (!saved) [state.backgrounds setObject:@{@"color":table.backgroundColor ?: NSNull.null,@"alternating":@(table.usesAlternatingRowBackgroundColors)} forKey:view];
                table.backgroundColor = fileBackground;
                table.usesAlternatingRowBackgroundColors = NO;
            } else if ([view isKindOfClass:NSTableRowView.class]) {
                NSTableRowView *row = (NSTableRowView *)view;
                if (!saved) [state.backgrounds setObject:@{@"rowColor":row.backgroundColor ?: NSNull.null} forKey:row];
                row.backgroundColor = fileBackground;
            } else if ([view isKindOfClass:NSCollectionView.class]) {
                NSCollectionView *collection = (NSCollectionView *)view;
                if (!saved) [state.backgrounds setObject:@{@"colors":collection.backgroundColors ?: NSNull.null} forKey:view];
                collection.backgroundColors = @[fileBackground];
            } else if ([view isKindOfClass:NSScrollView.class] || [view isKindOfClass:NSClipView.class]) {
                // Exclude editors and unknown scroll documents instead of making them transparent.
                NSScrollView *scroll = [view isKindOfClass:NSScrollView.class] ? (NSScrollView *)view : view.enclosingScrollView;
                if (FIContainsFileView(scroll.documentView)) {
                    // NSScrollView forwards background changes to its clip view.
                    // Capture both before changing either, including on first enable.
                    if (![state.backgrounds objectForKey:scroll])
                        [state.backgrounds setObject:@{@"color":scroll.backgroundColor ?: NSNull.null,@"draws":@(scroll.drawsBackground)} forKey:scroll];
                    NSClipView *clip=scroll.contentView;
                    if (![state.backgrounds objectForKey:clip])
                        [state.backgrounds setObject:@{@"color":clip.backgroundColor ?: NSNull.null,@"draws":@(clip.drawsBackground)} forKey:clip];
                    BOOL isScroll=[view isKindOfClass:NSScrollView.class];
                    if (isScroll) { ((NSScrollView *)view).backgroundColor=fileBackground; ((NSScrollView *)view).drawsBackground=!decorated; }
                    else { ((NSClipView *)view).backgroundColor=fileBackground; ((NSClipView *)view).drawsBackground=!decorated; }
                }
            }
        }
        [views addObjectsFromArray:view.subviews];
    }
    for (NSView *owner in state.surfaces.keyEnumerator.allObjects) {
        if (![targets objectForKey:owner]) { [[state.surfaces objectForKey:owner] removeFromSuperview]; [state.surfaces removeObjectForKey:owner]; }
    }
    CGFloat toolbarBottom = NSMaxY(window.contentLayoutRect);
    for (NSView *owner in targets) if ([[targets objectForKey:owner] isEqual:@"Toolbar"])
        toolbarBottom = MIN(toolbarBottom, NSMinY([owner convertRect:owner.bounds toView:nil]));
    CGFloat tabBottom = NSMaxY(root.bounds);
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers)
        if ([accessory.view isKindOfClass:FinderiumTabStrip.class]) tabBottom = NSMinY([accessory.view convertRect:accessory.view.bounds toView:nil]);
    for (NSView *owner in targets) {
        NSString *role = [targets objectForKey:owner];
        FinderiumDesignSurface *surface = [state.surfaces objectForKey:owner];
        if (!surface) {
            surface = [[FinderiumDesignSurface alloc] initWithFrame:owner.bounds];
            [owner addSubview:surface positioned:NSWindowBelow relativeTo:nil];
            [state.surfaces setObject:surface forKey:owner];
        }
        NSRect panel = owner.bounds;
        if ([role isEqual:@"Tab strip"] || [role isEqual:@"Content"]) {
            NSRect world = [owner convertRect:owner.bounds toView:nil];
            CGFloat boundary = [role isEqual:@"Tab strip"] ? tabBottom : toolbarBottom;
            if ([role isEqual:@"Tab strip"]) { CGFloat top=NSMaxY(world); world.origin.y=MIN(top,boundary); world.size.height=MAX(0,top-NSMinY(world)); }
            else world.size.height=MAX(0,MIN(NSMaxY(world),boundary)-NSMinY(world));
            panel = [owner convertRect:world fromView:nil];
        }
        surface.frame = panel;
        surface.autoresizingMask = NSViewNotSizable;
        surface.hidden = NSIsEmptyRect(panel);
        surface.glass.hidden=!(glass && [role isEqual:@"Content"]);
        surface.role = role;
        surface.sidebar = [role isEqual:@"Sidebar"];
        surface.theme = [role isEqual:@"Tab strip"] ? FIDesign(@"tabDesign") : theme;
    }
}

@interface FinderiumPaletteDecoration : NSView
@property (nonatomic, strong) NSColor *stroke;
@property (nonatomic) CGFloat radius;
@end
@implementation FinderiumPaletteDecoration
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    CGFloat pixel = 1 / MAX(1,self.window.backingScaleFactor);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,pixel/2,pixel/2)
        xRadius:self.radius yRadius:self.radius];
    if (self.stroke) { [self.stroke setStroke]; path.lineWidth=pixel; [path stroke]; }
}
@end
// Additional palette roles are opt-in. Keep exact native properties so switching
// themes, renderers or stopping the service restores the previous behavior.
static const void *FIDetailedPaletteKey = &FIDetailedPaletteKey;
static void FIRestoreDetailedPalette(NSWindow *window) {
    NSMapTable<NSView *, NSDictionary *> *saved = objc_getAssociatedObject(window, FIDetailedPaletteKey);
    for (NSView *view in saved) {
        NSDictionary *values = [saved objectForKey:view];
        if (values[@"owned"]) { [view removeFromSuperview]; continue; }
        if ([view isKindOfClass:NSTextField.class]) {
            id color = values[@"text"];
            ((NSTextField *)view).textColor = color == NSNull.null ? nil : color;
        } else if ([view isKindOfClass:NSTableRowView.class]) {
            NSTableRowView *row = (NSTableRowView *)view;
            row.backgroundColor = values[@"background"] == NSNull.null ? nil : values[@"background"];
            row.selectionHighlightStyle = [values[@"selectionStyle"] integerValue];
        }
    }
    objc_setAssociatedObject(window, FIDetailedPaletteKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void FIApplyDetailedPalette(NSWindow *window) {
    NSString *theme = FIDesign(@"finderDesign");
    if (!FIFlag(@"serviceEnabled",YES) || !FIPaletteHasRole(theme,@"Primary text") || !window.contentView) return;
    BOOL contrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    NSMapTable<NSView *, NSDictionary *> *saved = [NSMapTable weakToStrongObjectsMapTable];
    objc_setAssociatedObject(window, FIDetailedPaletteKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSSet *sidebars = FISidebarRoots(window);
    BOOL flat=FIPaletteIsFlat(theme);
    NSView *frame=window.contentView.superview;
    if (flat && frame && FIPaletteHasRole(theme,@"Window border")) {
        FinderiumPaletteDecoration *border=[[FinderiumPaletteDecoration alloc] initWithFrame:frame.bounds];
        border.stroke=FIPaletteColor(theme,@"Window border"); border.radius=18;
        border.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [frame addSubview:border positioned:NSWindowAbove relativeTo:nil];
        [saved setObject:@{@"owned":@YES} forKey:border];
    }
    NSMapTable<NSTableRowView *, NSTableView *> *rowTables = [NSMapTable strongToStrongObjectsMapTable];
    NSHashTable<NSView *> *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:frame ?: window.contentView];
    while (views.count) {
        NSView *view = views.lastObject; [views removeLastObject];
        if ([visited containsObject:view]) continue;
        [visited addObject:view];
        NSString *name = NSStringFromClass(view.class);
        if ([view isKindOfClass:FinderiumPaletteDecoration.class] || [view isKindOfClass:FinderiumTabStrip.class]) continue;
        // A toolbar is managed as a unit by Finder/AppKit. Changing the native
        // segment style or search bezel rebuilds its cells during validation.
        // Sibling backgrounds also interfere with native group layout and can
        // cover individual symbols. Theme the toolbar surface, not its controls.
        if ([name containsString:@"NSToolbarView"] || [name isEqual:@"FinderiumChromeBar"]) continue;
        if ([view isKindOfClass:NSControl.class] && ![view isDescendantOf:window.contentView]) continue;
        if ([name containsString:@"QuickLook"] || [name hasPrefix:@"QL"] || [name containsString:@"WebView"] ||
            [view isKindOfClass:NSTextView.class] || [view isKindOfClass:NSSearchField.class]) continue;
        if ([view isKindOfClass:NSTableView.class]) {
            NSTableView *table = (NSTableView *)view;
            [table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *row, NSInteger index) {
                [rowTables setObject:table forKey:row];
                [views addObject:row];
            }];
        }
        if ([view isKindOfClass:NSTableRowView.class]) {
            NSTableRowView *row = (NSTableRowView *)view;
            NSTableView *table = [rowTables objectForKey:row];
            for (NSView *parent = row.superview; !table && parent; parent = parent.superview)
                if ([parent isKindOfClass:NSTableView.class]) { table = (NSTableView *)parent; break; }
            NSInteger index = table ? [table rowForView:row] : -1;
            BOOL sidebar = table.style == NSTableViewStyleSourceList;
            for (NSView *root in sidebars) if (row == root || [row isDescendantOf:root]) { sidebar = YES; break; }
            if (index >= 0 && !row.isGroupRowStyle && !(contrast && row.isSelected)) {
                [saved setObject:@{@"background":row.backgroundColor ?: NSNull.null,
                    @"selectionStyle":@(row.selectionHighlightStyle)} forKey:row];
                if (row.isSelected) {
                    row.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
                    row.backgroundColor = FIPaletteColor(theme,sidebar && FIPaletteHasRole(theme,@"Sidebar selection") ? @"Sidebar selection" : @"Selection");
                } else if (!sidebar) {
                    NSString *role = index % 2 ? @"Alternating row" : @"Content";
                    row.backgroundColor = [FIPaletteColor(theme,role) colorWithAlphaComponent:FIBackgroundOpacity()];
                }
            }
        } else if ([view isKindOfClass:NSTextField.class]) {
            NSTextField *text = (NSTextField *)view;
            if (!text.isEditable && (text.isEnabled || FIPaletteHasRole(theme,@"Disabled text")) && !contrast) {
                [saved setObject:@{@"text":text.textColor ?: NSNull.null} forKey:text];
                BOOL secondary = [text.textColor isEqual:NSColor.secondaryLabelColor] || [text.textColor isEqual:NSColor.tertiaryLabelColor];
                text.textColor = FIPaletteColor(theme,!text.isEnabled ? @"Disabled text" : secondary ? @"Secondary text" : @"Primary text");
            }
        }
        [views addObjectsFromArray:view.subviews];
    }
}

// Restore the outgoing renderer before the other captures the native state.
static void FIApplyWindowDesign(NSWindow *window) {
    FIRestoreDetailedPalette(window);
    if (FIAlternativeAppearance()) {
        FIApplyCurrentWindowDesign(window,NO);
        FIApplyAlternativeWindowDesign(window,YES);
    } else {
        FIApplyAlternativeWindowDesign(window,NO);
        FIApplyCurrentWindowDesign(window,YES);
    }
    FIApplyDetailedPalette(window);
}

#pragma mark - Tab strip

@interface FinderiumToolbarBackdrop : NSView
@end
@implementation FinderiumToolbarBackdrop
- (void)drawRect:(NSRect)dirtyRect {
    NSString *theme=FIDesign(@"finderDesign");
    if (FIPaletteHasRole(theme,@"Primary text") && FIAlternativeAppearance()) {
        [FIPaletteColor(theme,@"Toolbar") setFill]; NSRectFill(self.bounds); return;
    }
    if (FIAlternativeAppearance()) {

    NSGradient *sheen = [[NSGradient alloc] initWithStartingColor:[NSColor.blackColor colorWithAlphaComponent:0.03]
        endingColor:[NSColor.whiteColor colorWithAlphaComponent:0.08]];
    [sheen drawInRect:self.bounds angle:90];
    [[NSColor.separatorColor colorWithAlphaComponent:0.65] setStroke];
    NSBezierPath *line = [NSBezierPath bezierPath];
    [line moveToPoint:NSMakePoint(0,0.5)];
    [line lineToPoint:NSMakePoint(NSWidth(self.bounds),0.5)];
    line.lineWidth = 0.5;
    [line stroke];
        return;
    }
    if (FIFlag(@"toolbarTintEnabled",NO)) { FIDrawModernToolbarTint(self.window,self.bounds); return; }
    [FIChromeColor(self.window) setFill];
    NSRectFill(self.bounds);
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
@end

@interface FinderiumTrafficBackdrop : NSView
@end
@implementation FinderiumTrafficBackdrop
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    [FIWindowPalette(self.window,FIDesign(@"tabDesign"),@"Tab strip") setFill];
    NSRectFill(self.bounds);
}
@end

@interface FinderiumFolderTitle : NSTextField
@end
@implementation FinderiumFolderTitle
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

/// Keep the original window configuration so disabling tabs restores Finder.
@interface FinderiumWindowChrome : NSObject
@property (nonatomic, strong) FinderiumTabStrip *strip;
@property (nonatomic, strong) NSTitlebarAccessoryViewController *accessory;
@property (nonatomic, strong) FinderiumToolbarBackdrop *toolbarBackdrop;
@property (nonatomic, strong) FinderiumTrafficBackdrop *trafficBackdrop;
@property (nonatomic, strong) FinderiumFolderTitle *folderTitle;
@property (nonatomic, weak) NSView *insetToolbar;
@property (nonatomic) NSPoint originalToolbarOrigin;
@property (nonatomic) NSPoint insetToolbarOrigin;
@property (nonatomic) NSWindowToolbarStyle originalToolbarStyle;
@property (nonatomic) NSWindowTitleVisibility originalTitleVisibility;
@property (nonatomic) NSTitlebarSeparatorStyle originalSeparatorStyle;
@property (nonatomic, strong) NSMapTable<NSSplitViewItem *, NSNumber *> *sidebarLayouts;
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

// Offset the toolbar contents as one coordinate space, including native bezels
// and hit testing. Keep every control's frame, size and parent unchanged.
static void FIRestoreToolbarTopInset(FinderiumWindowChrome *chrome) {
    NSView *toolbar=chrome.insetToolbar;
    if (toolbar && NSEqualPoints(toolbar.bounds.origin,chrome.insetToolbarOrigin))
        toolbar.boundsOrigin=chrome.originalToolbarOrigin;
    chrome.insetToolbar=nil;
}
static void FIApplyToolbarTopInset(NSWindow *window) {
    FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
    NSView *toolbar=chrome.toolbarBackdrop.superview;
    if (!chrome.attached || !toolbar) return;
    if (chrome.insetToolbar!=toolbar) {
        FIRestoreToolbarTopInset(chrome);
        chrome.insetToolbar=toolbar;
        chrome.originalToolbarOrigin=toolbar.bounds.origin;
        NSPoint origin=toolbar.bounds.origin;
        origin.y+=toolbar.isFlipped ? -2 : 2;
        chrome.insetToolbarOrigin=origin;
    }
    NSPoint previous=toolbar.bounds.origin;
    if (!NSEqualPoints(previous,chrome.insetToolbarOrigin)) {
        toolbar.boundsOrigin=chrome.insetToolbarOrigin;
        NSRect backdrop=chrome.toolbarBackdrop.frame;
        backdrop.origin.x+=chrome.insetToolbarOrigin.x-previous.x;
        backdrop.origin.y+=chrome.insetToolbarOrigin.y-previous.y;
        chrome.toolbarBackdrop.frame=backdrop;
    }
}

static void FIPositionFolderTitle(NSWindow *window) {
    FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
    if (chrome.folderTitle) chrome.folderTitle.hidden=YES;
    if (!chrome.attached || !window.toolbar || !window.title.length) return;
    NSToolbarItem *back=nil;
    for (NSToolbarItem *item in window.toolbar.items) {
        if ([item.itemIdentifier isEqual:@"com.apple.finder.BACK"]) back=item;
        // Some toolbar delegates already provide the native folder title.
        if ([item.itemIdentifier isEqual:@"folder"] || [item.itemIdentifier isEqual:@"com.apple.finder.TITLE"] ||
            ([item.view isKindOfClass:NSTextField.class] && [((NSTextField *)item.view).stringValue isEqual:window.title])) return;
    }
    NSView *backView=back.view;
    if (!backView || backView.isHiddenOrHasHiddenAncestor || backView.window!=window) return;
    NSView *toolbarView=backView.superview;
    while (toolbarView && ![NSStringFromClass(toolbarView.class) containsString:@"NSToolbarView"]) toolbarView=toolbarView.superview;
    if (!toolbarView) return;
    NSRect navigation=[backView convertRect:backView.bounds toView:toolbarView];
    CGFloat left=NSMaxX(navigation)+14;
    CGFloat right=NSWidth(toolbarView.bounds)-12;
    NSMutableArray<NSView *> *views=[NSMutableArray arrayWithArray:toolbarView.subviews];
    while (views.count) {
        NSView *view=views.lastObject; [views removeLastObject];
        if (view==chrome.folderTitle || view.isHiddenOrHasHiddenAncestor || view==backView || [view isDescendantOf:backView]) continue;
        if ([view isKindOfClass:NSControl.class]) {
            NSRect rect=[view convertRect:view.bounds toView:toolbarView];
            if (NSWidth(rect)>0 && NSMaxX(rect)>left) right=MIN(right,NSMinX(rect)-18);
            continue;
        }
        [views addObjectsFromArray:view.subviews];
    }
    CGFloat width=MIN(320,MAX(0,right-left));
    if (width<48) return; // Give native controls priority in narrow windows.
    if (!chrome.folderTitle) {
        chrome.folderTitle=[FinderiumFolderTitle labelWithString:window.title];
        chrome.folderTitle.font=[NSFont systemFontOfSize:16 weight:NSFontWeightSemibold];
        chrome.folderTitle.lineBreakMode=NSLineBreakByTruncatingMiddle;
        chrome.folderTitle.maximumNumberOfLines=1;
        chrome.folderTitle.clipsToBounds=YES;
    }
    if (chrome.folderTitle.superview!=toolbarView) [toolbarView addSubview:chrome.folderTitle];
    chrome.folderTitle.stringValue=window.title;
    NSString *theme=FIDesign(@"finderDesign");
    chrome.folderTitle.textColor=FIPaletteHasRole(theme,@"Primary text") ? FIPaletteColor(theme,@"Primary text") : NSColor.labelColor;
    CGFloat height=MIN(NSHeight(navigation),MAX(18,ceil(chrome.folderTitle.intrinsicContentSize.height)));
    chrome.folderTitle.frame=NSMakeRect(left,NSMidY(navigation)-height/2,width,height);
    chrome.folderTitle.toolTip=window.title;
    chrome.folderTitle.hidden=NO;
}

// Use only AppKit built-in spacing items. Both can be mirrored to every
// Finder toolbar in the family without an extension-specific delegate.
static NSMapTable<NSToolbar *, NSToolbarItem *> *FIOwnedToolbarSpaces(void) {
    static NSMapTable *spaces;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ spaces = [NSMapTable weakToStrongObjectsMapTable]; });
    return spaces;
}
static NSMutableSet<NSString *> *FISpacedToolbarFamilies(void) {
    static NSMutableSet *families;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ families = [NSMutableSet set]; });
    return families;
}
static NSToolbarItem *FIFlexibleSpace(NSToolbar *toolbar) {
    for (NSToolbarItem *item in toolbar.items)
        if ([item.itemIdentifier isEqualToString:NSToolbarFlexibleSpaceItemIdentifier]) return item;
    return nil;
}
static NSMapTable<NSToolbar *, NSToolbarItem *> *FIOwnedLeadingSpaces(void) {
    static NSMapTable *spaces;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ spaces = [NSMapTable weakToStrongObjectsMapTable]; });
    return spaces;
}
static NSMapTable<NSToolbarItem *, NSNumber *> *FINativeNavigationFlags(void) {
    static NSMapTable *flags;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ flags = [NSMapTable weakToStrongObjectsMapTable]; });
    return flags;
}
static NSMutableSet<NSString *> *FILeadingSpaceFamilies(void) {
    static NSMutableSet *families;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ families = [NSMutableSet set]; });
    return families;
}
#define FIInsetIdentifier NSToolbarSidebarTrackingSeparatorItemIdentifier
static void FIPositionNavigation(NSWindow *window, NSSplitView *sidebarSplit) {
    NSToolbar *toolbar = window.toolbar;
    NSUInteger backIndex = [toolbar.itemIdentifiers indexOfObject:@"com.apple.finder.BACK"];
    if (!toolbar || backIndex == NSNotFound) return;
    NSToolbarItem *back = toolbar.items[backIndex];
    if (![FINativeNavigationFlags() objectForKey:back])
        [FINativeNavigationFlags() setObject:@(back.isNavigational) forKey:back];
    if (back.isNavigational) back.navigational = NO;
    NSToolbarItem *space = [FIOwnedLeadingSpaces() objectForKey:toolbar];
    if (![toolbar.items containsObject:space]) space = nil;
    NSUInteger separatorIndex = [toolbar.itemIdentifiers indexOfObject:FIInsetIdentifier];
    if (!space && separatorIndex != NSNotFound) {
        space = toolbar.items[separatorIndex];
        if ([FILeadingSpaceFamilies() containsObject:toolbar.identifier])
            [FIOwnedLeadingSpaces() setObject:space forKey:toolbar];
    }
    if (!space) {
        __weak NSWindow *weakWindow = window;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSWindow *liveWindow = weakWindow;
            if (!FIFlag(@"tabsEnabled", YES) || !liveWindow.isVisible || liveWindow.toolbar != toolbar ||
                [FIOwnedLeadingSpaces() objectForKey:toolbar]) return;
            NSUInteger index = [toolbar.itemIdentifiers indexOfObject:@"com.apple.finder.BACK"];
            if (index == NSNotFound) return;
            NSUInteger separator = [toolbar.itemIdentifiers indexOfObject:FIInsetIdentifier];
            if (![FILeadingSpaceFamilies() containsObject:toolbar.identifier] || separator == NSNotFound) {
                [toolbar insertItemWithItemIdentifier:FIInsetIdentifier atIndex:index];
            } else index = separator;
            [FILeadingSpaceFamilies() addObject:toolbar.identifier];
            [FIOwnedLeadingSpaces() setObject:toolbar.items[index] forKey:toolbar];
            FIPositionNavigation(liveWindow, sidebarSplit);
            dispatch_async(dispatch_get_main_queue(), ^{ FIAttachTabStrip(liveWindow); });
        });
        return;
    }
    if ([FILeadingSpaceFamilies() containsObject:toolbar.identifier] && [space isKindOfClass:NSTrackingSeparatorToolbarItem.class] && sidebarSplit) {
        NSTrackingSeparatorToolbarItem *tracking = (NSTrackingSeparatorToolbarItem *)space;
        if (tracking.splitView != sidebarSplit) tracking.splitView = sidebarSplit;
        if (tracking.dividerIndex != 0) tracking.dividerIndex = 0;
    }

}
static void FIRestoreToolbarSpacing(void) {
    NSSet *leadingFamilies = [FILeadingSpaceFamilies() copy];
    NSSet *flexibleFamilies = [FISpacedToolbarFamilies() copy];
    NSMutableSet<NSToolbar *> *toolbars = [NSMutableSet set];
    for (NSWindow *window in NSApp.windows) if (window.toolbar) [toolbars addObject:window.toolbar];
    [toolbars addObjectsFromArray:FIOwnedLeadingSpaces().keyEnumerator.allObjects];
    [toolbars addObjectsFromArray:FIOwnedToolbarSpaces().keyEnumerator.allObjects];
    // Clear ownership before family notifications can reenter this function.
    [FIOwnedLeadingSpaces() removeAllObjects];
    [FIOwnedToolbarSpaces() removeAllObjects];
    [FILeadingSpaceFamilies() removeAllObjects];
    [FISpacedToolbarFamilies() removeAllObjects];
    for (NSToolbar *toolbar in toolbars) {
        if ([leadingFamilies containsObject:toolbar.identifier]) {
            NSUInteger index = [toolbar.itemIdentifiers indexOfObject:FIInsetIdentifier];
            if (index != NSNotFound) {
                [toolbar removeItemAtIndex:index];
            }
        }
        if ([flexibleFamilies containsObject:toolbar.identifier]) {
            NSUInteger index = [toolbar.itemIdentifiers indexOfObject:NSToolbarFlexibleSpaceItemIdentifier];
            if (index != NSNotFound) [toolbar removeItemAtIndex:index];
        }
    }
    for (NSToolbarItem *item in FINativeNavigationFlags())
        item.navigational = [[FINativeNavigationFlags() objectForKey:item] boolValue];
    [FINativeNavigationFlags() removeAllObjects];
}
static void FIAlignToolbar(NSWindow *window) {
    NSToolbar *toolbar = window.toolbar;
    if (!toolbar) return;
    NSToolbarItem *existing = FIFlexibleSpace(toolbar);
    if (existing) {
        if ([FISpacedToolbarFamilies() containsObject:toolbar.identifier])
            [FIOwnedToolbarSpaces() setObject:existing forKey:toolbar];
        return;
    }
    // Wait until the current show/new-tab/layout event has returned. Never
    // change persistence settings on an initialized member of a toolbar family.
    __weak NSWindow *weakWindow = window;
    __weak NSToolbar *weakToolbar = toolbar;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *liveWindow = weakWindow;
        NSToolbar *liveToolbar = weakToolbar;
        if (!FIFlag(@"tabsEnabled", YES) || !liveWindow.isVisible ||
            liveWindow.toolbar != liveToolbar || !liveToolbar || FIFlexibleSpace(liveToolbar)) return;
        NSUInteger tools = [liveToolbar.itemIdentifiers indexOfObject:@"com.apple.finder.SWCH"];
        if (tools == NSNotFound) tools = [liveToolbar.itemIdentifiers indexOfObject:@"views"];
        if (tools == NSNotFound) {
            NSUInteger back=[liveToolbar.itemIdentifiers indexOfObject:@"com.apple.finder.BACK"];
            if (back!=NSNotFound) for (NSUInteger index=back+1; index<liveToolbar.items.count; index++) {
                NSString *identifier=liveToolbar.items[index].itemIdentifier;
                if (![identifier isEqual:NSToolbarSpaceItemIdentifier] && ![identifier isEqual:FIInsetIdentifier]) { tools=index; break; }
            }
        }
        if (tools == NSNotFound) return;
        // Leave navigation and the folder title at the start of the content area.
        [liveToolbar insertItemWithItemIdentifier:NSToolbarFlexibleSpaceItemIdentifier atIndex:tools];
        [FISpacedToolbarFamilies() addObject:liveToolbar.identifier];
        [FIOwnedToolbarSpaces() setObject:liveToolbar.items[tools] forKey:liveToolbar];
        dispatch_async(dispatch_get_main_queue(), ^{ FIAttachTabStrip(liveWindow); });
    });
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
    FinderiumWindowChrome *chrome = [FIWindowChromes() objectForKey:window];
    if (chrome.updating || chrome.strip.reordering) return;
    FIApplyNativeToolbarIconScale(window);
    if ([FinderiumDualMode isBorrowedWindow:window]) { FIApplyWindowDesign(window); return; }
    NSRect originalFrame = window.frame;
    if (!FIFlag(@"tabsEnabled", YES)) {
        FIRestoreToolbarTopInset(chrome);
        [chrome.folderTitle removeFromSuperview];
        chrome.folderTitle=nil;
        FIApplyWindowDesign(window);
        FIRestoreToolbarSpacing();
        if (!chrome.attached) return;
        chrome.updating = YES;
        NSUInteger index = [window.titlebarAccessoryViewControllers indexOfObjectIdenticalTo:chrome.accessory];
        if (index != NSNotFound) [window removeTitlebarAccessoryViewControllerAtIndex:index];
        window.toolbarStyle = chrome.originalToolbarStyle;
        window.titleVisibility = chrome.originalTitleVisibility;
        window.titlebarSeparatorStyle = chrome.originalSeparatorStyle;
        [chrome.sidebarLayouts removeAllObjects];
        chrome.attached = NO;
        [chrome.toolbarBackdrop removeFromSuperview];
        chrome.toolbarBackdrop = nil;
        [chrome.trafficBackdrop removeFromSuperview];
        chrome.trafficBackdrop=nil;
        FIRestoreNativeAccessories(chrome);
        if (!NSEqualRects(window.frame, originalFrame)) [window setFrame:originalFrame display:NO];
        chrome.updating = NO;
        return;
    }
    if (!chrome) {
        chrome = [FinderiumWindowChrome new];
        chrome.nativeAccessories = [NSMapTable weakToStrongObjectsMapTable];
        chrome.sidebarLayouts = [NSMapTable weakToStrongObjectsMapTable];
        [FIWindowChromes() setObject:chrome forKey:window];
        chrome.strip = [[FinderiumTabStrip alloc] initWithHostWindow:window];
        chrome.accessory = [NSTitlebarAccessoryViewController new];
        chrome.accessory.view = chrome.strip;
        chrome.accessory.layoutAttribute = NSLayoutAttributeRight;
    }
    chrome.updating = YES;
    if (!chrome.attached) {
        [window.contentView.superview layoutSubtreeIfNeeded];
        chrome.originalToolbarStyle = window.toolbarStyle;
        chrome.originalTitleVisibility = window.titleVisibility;
        chrome.originalSeparatorStyle = window.titlebarSeparatorStyle;
        window.toolbarStyle = NSWindowToolbarStyleExpanded;
        window.titleVisibility = NSWindowTitleHidden;
        [window addTitlebarAccessoryViewController:chrome.accessory];
        chrome.attached = YES;
    }
    window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    // Finder may reset its window configuration after tab changes.
    if (window.toolbarStyle != NSWindowToolbarStyleExpanded) window.toolbarStyle = NSWindowToolbarStyleExpanded;
    if (window.titleVisibility != NSWindowTitleHidden) window.titleVisibility = NSWindowTitleHidden;
    // Keep the existing separate tab and toolbar rows; let AppKit size its controls.
    FIApplyWindowDesign(window);
    [window.contentView.superview layoutSubtreeIfNeeded];
    if (!NSEqualRects(window.frame,originalFrame)) [window setFrame:originalFrame display:NO];
    [window.contentView.superview layoutSubtreeIfNeeded];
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

            }
        }
        [controllers addObjectsFromArray:controller.childViewControllers];
    }
    NSSplitView *sidebarSplit = nil;
    CGFloat sidebarEdge=0;
    CGFloat sidebarRight=NSWidth(window.frame);
    CGFloat leading = 12.0;
    for (NSNumber *type in @[@(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton)]) {
        NSButton *button = [window standardWindowButton:type.integerValue];
        if (!button || button.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [button convertRect:button.bounds toView:nil];
        leading = MAX(leading, NSMaxX(rect) + 14.0);
    }
    // Track the native divider for toolbar navigation. The tab rail has its
    // own fixed leading edge after the traffic lights.
    for (NSSplitViewItem *item in chrome.sidebarLayouts) {
        NSView *sidebar = item.viewController.view;
        if (item.isCollapsed || sidebar.window != window || sidebar.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [sidebar convertRect:sidebar.bounds toView:nil];
        if (NSWidth(rect) <= 0 || NSHeight(rect) <= 0) continue;
        // A sidebar in the right half of Dual Mode must not shift the whole row.
        if (FIAlternativeAppearance() && NSMinX(rect)>NSWidth(window.frame)/2) sidebarRight=MIN(sidebarRight,NSMinX(rect));
        if (NSMinX(rect) > NSMinX(window.contentLayoutRect) + 1.0) continue;
        if (FIAlternativeAppearance()) { leading=MAX(leading,NSMaxX(rect)); sidebarEdge=MAX(sidebarEdge,NSMaxX(rect)); }
        for (NSView *ancestor = sidebar.superview; ancestor; ancestor = ancestor.superview) {
            if ([ancestor isKindOfClass:NSSplitView.class]) { sidebarSplit = (NSSplitView *)ancestor; break; }
        }
    }
    FIPositionNavigation(window, sidebarSplit);
    FIAlignToolbar(window);
    // AppKit observes accessory width and lays it out; no private frame changes.
    CGFloat width = MAX(0.0, NSWidth(window.frame) - leading);
    [chrome.accessory.view setFrameSize:NSMakeSize(width, 32)];
    if (!FIFlag(@"hideNativeTabBar", YES)) FIRestoreNativeAccessories(chrome);
    FIHideNativeTabBar(window);
    // Changing toolbar style can resize an AppKit window
    // to preserve its old content size. Keep the user's outer window unchanged.
    if (!NSEqualRects(window.frame, originalFrame)) [window setFrame:originalFrame display:NO];
    [window.contentView.superview layoutSubtreeIfNeeded];
    NSRect tabFrame = [chrome.strip convertRect:chrome.strip.bounds toView:nil];
    NSButton *close=[window standardWindowButton:NSWindowCloseButton];
    NSView *buttonParent=close.superview;
    if (chrome.trafficBackdrop) chrome.trafficBackdrop.hidden=FIAlternativeAppearance();
    if (buttonParent && !FIAlternativeAppearance()) {
        if (!chrome.trafficBackdrop) chrome.trafficBackdrop=[[FinderiumTrafficBackdrop alloc] initWithFrame:NSZeroRect];
        NSView *firstButton=close;
        for (NSView *child in buttonParent.subviews)
            if (child==close || child==[window standardWindowButton:NSWindowMiniaturizeButton] ||
                child==[window standardWindowButton:NSWindowZoomButton]) { firstButton=child; break; }
        if (chrome.trafficBackdrop.superview!=buttonParent)
            [buttonParent addSubview:chrome.trafficBackdrop positioned:NSWindowBelow relativeTo:firstButton];
        NSRect traffic=NSMakeRect(0,NSMinY(tabFrame),NSMinX(tabFrame),NSHeight(tabFrame)+2);
        chrome.trafficBackdrop.frame=[buttonParent convertRect:traffic fromView:nil];
        chrome.trafficBackdrop.needsDisplay=YES;
    }
    NSMutableArray<NSView *> *headerViews = [NSMutableArray arrayWithObject:window.contentView.superview];
    while (headerViews.count) {
        NSView *view = headerViews.lastObject;
        [headerViews removeLastObject];
        if ([NSStringFromClass(view.class) containsString:@"NSToolbarView"]) {
            if (!chrome.toolbarBackdrop) {
                chrome.toolbarBackdrop = [[FinderiumToolbarBackdrop alloc] initWithFrame:view.bounds];
                chrome.toolbarBackdrop.wantsLayer = YES;
                chrome.toolbarBackdrop.layer.cornerRadius = 0;
                chrome.toolbarBackdrop.layer.masksToBounds = YES;
                chrome.toolbarBackdrop.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            }
            // Decorative glass only: native controls keep their parents, layout,
            // validation and input handling. Remove only this owned view on stop.
            if (chrome.toolbarBackdrop.superview != view)
                [view addSubview:chrome.toolbarBackdrop positioned:NSWindowBelow relativeTo:nil];
            NSRect panel = view.bounds;
            CGFloat right = FIAlternativeAppearance() ? MIN(NSMaxX(panel),[view convertPoint:NSMakePoint(sidebarRight,0) fromView:nil].x) : NSMaxX(panel);
            CGFloat left = FIAlternativeAppearance() ? [view convertPoint:NSMakePoint(sidebarEdge,0) fromView:nil].x : NSMinX(panel);
            panel.origin.x = MAX(NSMinX(panel), MIN(right,left));
            panel.size.width = MAX(0,right - NSMinX(panel));
            chrome.toolbarBackdrop.frame = panel;
            chrome.toolbarBackdrop.hidden = NSIsEmptyRect(panel);
            break;
        }
        [headerViews addObjectsFromArray:view.subviews];
    }
    [window.contentView.superview layoutSubtreeIfNeeded];
    chrome.toolbarBackdrop.needsDisplay=YES;
    FIApplyWindowDesign(window);
    if (!NSEqualRects(window.frame,originalFrame)) [window setFrame:originalFrame display:NO];
    [window.contentView.superview layoutSubtreeIfNeeded];
    FIApplyToolbarTopInset(window);
    FIPositionFolderTitle(window);
    FIApplyNativeToolbarIconScale(window);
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

NSEvent *FIHandleKeyEvent(NSEvent *event, NSWindow *window) {
    if (!FIFlag(@"serviceEnabled", YES)) return event;
    NSString *key = FIShortcutKeyForEvent(event);
    if (key.length == 0) return event;

    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSInteger index = -1;
    FIAction action = FIActionForKey(key, flags, &index);
    if (!FIIsFolderWindow(window) || FIIsEditing(window)) return event;
    if (action == FIActionNone) {
        NSEventModifierFlags moveFlags = NSEventModifierFlagCommand | NSEventModifierFlagOption;
        NSEventModifierFlags commandFlags = NSEventModifierFlagCommand | NSEventModifierFlagOption |
            NSEventModifierFlagControl | NSEventModifierFlagShift;
        if (([key isEqualToString:@"v"] && (flags & commandFlags) == moveFlags) || [key isEqualToString:@"\x1b"]) {
            FIClearCutIntent();
        }
        return event;
    }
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
            FIClearCutIntent();
            return event;
        case FIActionPaste:
            return FIPasteCutSelection(window) ? nil : event;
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
    NSString *status = [NSString stringWithFormat:@"pid=%d version=%s build=%s service=%d cut=%lu tabs=%lu dual=%d\nlayout: %@\ndualLayout: %@\n",
        getpid(), FINDERIUM_RELEASE_VERSION, FINDERIUM_RELEASE_BUILD, FIFlag(@"serviceEnabled", YES), (unsigned long)FICutItemCount(),
        (unsigned long)(window ? FITabWindows(window).count : 0),
        window ? [FinderiumDualMode isDualForWindow:window] : NO,
        window ? FIWindowLayoutReport(window) : @"no folder window",
        window ? [FinderiumDualMode layoutReportForWindow:window] : @"single"];
    [status writeToFile:FIStatusPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

void FIApplyPreferences(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
    if (!FIFlag(@"serviceEnabled", YES)) FIRestoreAllToolbarIcons();
    if (!FIFlag(@"dualModeEnabled", YES) || !FIFlag(@"tabsEnabled", YES)) [FinderiumDualMode restoreAll];
    if (!FIFlag(@"cutPasteEnabled", YES)) FIClearCutIntent();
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
        return FIHandleKeyEvent(event, event.window ?: FIActiveFolderWindow());
    }];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:NSTableViewSelectionDidChangeNotification object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:NSView.class]) FIAttachTabStrip(((NSView *)note.object).window);
        }];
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
