#import "FinderiumTweak.h"
#import "FinderiumDiskImages.h"
#import <objc/message.h>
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

// Scoped to a synchronous native New Tab operation, never an event-loop delay.
static NSUInteger FINativeTabCreationDepth;
static NSHashTable<NSWindow *> *FIPendingTabChromeWindows(void) {
    static NSHashTable *windows;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ windows=[NSHashTable weakObjectsHashTable]; });
    return windows;
}

#pragma mark - Finder application icon

void FIUpdateFinderApplicationIcon(NSImage *replacement, BOOL enabled) {
    static NSImage *original;
    static BOOL applied;
    if (enabled && replacement && !applied) {
        original=[NSApp.applicationIconImage copy];
        NSApp.applicationIconImage=replacement;
        [NSApp.dockTile display];
        applied=YES;
    } else if (!enabled && applied) {
        NSApp.applicationIconImage=original;
        [NSApp.dockTile display];
        original=nil;
        applied=NO;
    }
}
static void FIApplyFinderIconPreference(void) {
    BOOL enabled=FIFlag(@"replaceFinderIcon",NO);
    static NSImage *replacement;
    if (enabled && !replacement) {
        NSBundle *bundle=[NSBundle bundleForClass:FinderiumTabStrip.class];
        NSURL *url=[bundle URLForResource:@"Finderium" withExtension:@"png"];
        if (url) replacement=[[NSImage alloc] initWithContentsOfURL:url];
    }
    FIUpdateFinderApplicationIcon(replacement,enabled);
}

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
    // AppKit's SwiftUI-backed toolbar picker measures a symbol differently
    // when its point configuration is replaced. Preserve that configuration;
    // scale the copied image within the native segment instead.
    NSImage *symbol = [control isKindOfClass:NSSegmentedControl.class] ? nil :
        [state.original imageWithSymbolConfiguration:configuration];
    NSImage *image = [(symbol ?: state.original) copy];
    image.size = size;
    state.applied = image;
    state.appliedSize = size;
    FISetToolbarSlotImage(control, slot, image);
    [control invalidateIntrinsicContentSize];
    [control.superview invalidateIntrinsicContentSize];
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
NSView *FINativeToolbarView(NSWindow *window) {
    // AppKit moves this same native toolbar into a separate window in fullscreen.
    for (NSToolbarItem *item in window.toolbar.items)
        for (NSView *view=item.view; view; view=view.superview)
            if ([NSStringFromClass(view.class) containsString:@"NSToolbarView"]) return view;
    NSMutableArray<NSView *> *views=[NSMutableArray array];
    if (window.contentView.superview) [views addObject:window.contentView.superview];
    while (views.count) {
        NSView *view=views.lastObject; [views removeLastObject];
        if ([NSStringFromClass(view.class) containsString:@"NSToolbarView"]) return view;
        if (view!=window.contentView) [views addObjectsFromArray:view.subviews];
    }
    return nil;
}
static void FIApplyNativeToolbarIconScale(NSWindow *window) {
    NSView *toolbar=FINativeToolbarView(window);
    if (toolbar) FIApplyToolbarIconSizing(toolbar,FIToolbarIconScale(),FIFlag(@"tabsEnabled",YES) ? FIGeometry().toolbarIconSize : 0);
}

#pragma mark - Preferences

BOOL FIFlag(NSString *key, BOOL fallback) {
    if (![key isEqualToString:@"serviceEnabled"] && !FIFlag(@"serviceEnabled", YES)) return NO;
    if (FIPaletteIsFlat(FIDesign(@"finderDesign")) &&
        [@[@"liquidGlassEnabled",@"contentTintEnabled",@"toolbarTintEnabled"] containsObject:key] &&
        !FIFlag(@"alternativeAppearanceEnabled",NO)) return NO;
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
    if (FIIsDiskImageWindow(window)) return NO;
    return YES;
}

NSWindow *FIActiveFolderWindow(void) {
    NSWindow *window = NSApp.keyWindow ?: NSApp.mainWindow;
    return FIIsFolderWindow(window) ? window : nil;
}

#pragma mark - Elements

NSURL *FIWindowFolderURL(NSWindow *window) {
    // Closing a background tab must record that tab, never the focused window.
    // Modern Finder uses a non-file "FilesystemPlaceholder" representedURL.
    // Its controller exposes the actual folder URL used for state restoration.
    id controller=window.windowController;
    SEL selector=NSSelectorFromString(@"restorableStateRepresentedURL");
    if ([controller respondsToSelector:selector]) {
        NSMethodSignature *signature=[controller methodSignatureForSelector:selector];
        if (signature.numberOfArguments==2 && signature.methodReturnType[0]=='@') {
            @try {
                id url=((id (*)(id,SEL))objc_msgSend)(controller,selector);
                if ([url isKindOfClass:NSURL.class] && [url isFileURL]) return url;
            } @catch (__unused NSException *exception) {}
        }
    }
    return window.representedURL.isFileURL ? window.representedURL : nil;
}

#pragma mark - Closed tabs

static NSMutableArray<NSURL *> *FIClosedURLs(void) {
    static NSMutableArray *urls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ urls = [NSMutableArray array]; });
    return urls;
}

void FIRememberClosedTab(NSWindow *window) {
    if (!FIIsFolderWindow(window) || !FIFlag(@"tabsEnabled", YES)) return;
    static char recordedKey;
    if (objc_getAssociatedObject(window, &recordedKey)) return;
    NSURL *url = FIWindowFolderURL(window);
    if (!url || !url.isFileURL) return;
    objc_setAssociatedObject(window, &recordedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray<NSURL *> *stack = FIClosedURLs();
    [stack addObject:url];
    while (stack.count > 20) [stack removeObjectAtIndex:0];
}

static void FIGroupCreatedTab(NSWindow *host, NSSet<NSWindow *> *before, NSUInteger attempt);
static BOOL FIReopeningTab;
#ifdef FINDERIUM_CHROME_TESTING
static void (^FIReopenHandler)(NSURL *, void (^)(BOOL));
void FISetReopenHandlerForTesting(void (^handler)(NSURL *, void (^)(BOOL))) { FIReopenHandler=[handler copy]; }
#endif
static void FICreateFolderWindow(NSURL *url, void (^completion)(BOOL)) {
#ifdef FINDERIUM_CHROME_TESTING
    if (FIReopenHandler) { FIReopenHandler(url,completion); return; }
#endif
    // Run outside Finder's main thread/process to avoid synchronous self Apple
    // events. Pass the path as argv so quotes and other shell syntax stay data.
    NSTask *task=[NSTask new];
    task.executableURL=[NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments=@[@"-e", @"on run argv\n tell application \"Finder\"\n make new Finder window to (POSIX file (item 1 of argv))\n end tell\nend run", url.path];
    task.standardOutput=NSFileHandle.fileHandleWithNullDevice;
    task.standardError=NSFileHandle.fileHandleWithNullDevice;
    task.terminationHandler=^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(finished.terminationStatus==0); });
    };
    NSError *error=nil;
    if (![task launchAndReturnError:&error]) {
        task.terminationHandler=nil;
        NSLog(@"[Finderium] Cannot reopen tab: %@",error.localizedDescription);
        completion(NO);
    }
}
static void FIReopenClosedTab(NSWindow *host) {
    if (FIReopeningTab) return;
    NSURL *url=FIClosedURLs().lastObject;
    if (!url) return;
    FIReopeningTab=YES;
    NSSet *before=[NSSet setWithArray:NSApp.windows];
    FICreateFolderWindow(url, ^(BOOL success) {
        FIReopeningTab=NO;
        if (!success) { NSLog(@"[Finderium] Reopening folder failed; history retained"); return; }
        // Other tabs may close while Finder creates the window asynchronously.
        NSUInteger index=[FIClosedURLs() indexOfObjectIdenticalTo:url];
        if (index!=NSNotFound) [FIClosedURLs() removeObjectAtIndex:index];
        FIGroupCreatedTab(host,before,0);
    });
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
    if (window.tabGroup.selectedWindow!=windows[(NSUInteger)index])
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

void FIDrawSidebarSurface(NSView *view, NSString *theme) {
    NSColor *base=FIWindowPalette(view.window,theme,@"Sidebar");
    BOOL reduced=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    BOOL contrast=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    CGFloat alpha=reduced || contrast ? 1 : FIPaletteIsFlat(theme) ? 1 : .40;
    NSColor *top=[base blendedColorWithFraction:contrast ? 0 : .055 ofColor:NSColor.whiteColor];
    NSColor *bottom=FIPaletteHasRole(theme,@"Sidebar bottom") ? FIPaletteColor(theme,@"Sidebar bottom") :
        [base blendedColorWithFraction:contrast ? 0 : .055 ofColor:NSColor.blackColor];
    NSGradient *depth=[[NSGradient alloc] initWithStartingColor:[top colorWithAlphaComponent:alpha]
        endingColor:[bottom colorWithAlphaComponent:alpha]];
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(view.bounds);
    NSPoint topPoint=[view convertPoint:NSMakePoint(0,NSHeight(view.window.frame)) fromView:nil];
    NSPoint bottomPoint=[view convertPoint:NSZeroPoint fromView:nil];
    [depth drawFromPoint:topPoint toPoint:bottomPoint
        options:NSGradientDrawsBeforeStartingLocation|NSGradientDrawsAfterEndingLocation];
    if (!contrast) {
        NSGradient *sheen=[[NSGradient alloc] initWithColorsAndLocations:
            [NSColor.whiteColor colorWithAlphaComponent:.045],0.0,NSColor.clearColor,.65,
            [NSColor.blackColor colorWithAlphaComponent:.045],1.0,nil];
        FinderiumTabStrip *strip=FIWindowTabStrip(view.window);
        NSRect rail=strip ? [strip convertRect:strip.bounds toView:nil] : NSZeroRect;
        CGFloat width=strip ? NSMinX(rail)+FIGeometry().tabBarHeight : NSWidth(view.bounds);
        [sheen drawFromPoint:[view convertPoint:NSZeroPoint fromView:nil]
            toPoint:[view convertPoint:NSMakePoint(width,0) fromView:nil]
            options:NSGradientDrawsBeforeStartingLocation|NSGradientDrawsAfterEndingLocation];
    }
    [NSGraphicsContext restoreGraphicsState];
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
    if ([self.role isEqual:@"Toolbar"]) {
        FIDrawToolbarSurface(self); return;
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
    if (self.sidebar) { FIDrawSidebarSurface(self,self.theme); return; }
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
        _tint = [[FinderiumDesignTint alloc] initWithFrame:self.bounds];
        _tint.wantsLayer = YES;
        _tint.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_tint];
    }
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
// Allocate a compositor backdrop only for the content surface that uses it.
// Hidden blur views still create AppKit/material state in every tab/window.
- (void)setGlassEnabled:(BOOL)enabled {
    if (enabled && !self.glass) {
        NSVisualEffectView *glass=[[NSVisualEffectView alloc] initWithFrame:self.bounds];
        glass.material=NSVisualEffectMaterialUnderWindowBackground;
        glass.blendingMode=NSVisualEffectBlendingModeBehindWindow;
        glass.state=NSVisualEffectStateActive;
        glass.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [self addSubview:glass positioned:NSWindowBelow relativeTo:self.tint];
        self.glass=glass;
    } else if (!enabled && self.glass) {
        [self.glass removeFromSuperview];
        self.glass=nil;
    }
}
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
    if (window.contentView) [views addObject:[FinderiumDualMode browserRootForWindow:window]];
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

// Only the central header is ours. Full-height Finder sidebars retain their
// original safe area, scroll position, material and input region.
static NSRect FIHeaderContentBounds(NSWindow *window, NSView *owner, NSRect bounds) {
    CGFloat left=NSMinX(bounds), right=NSMaxX(bounds);
    for (NSView *sidebar in FISidebarRoots(window)) {
        if (sidebar.window!=window || sidebar.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(sidebar.visibleRect) || NSWidth(sidebar.bounds)<=0) continue;
        NSRect native=[sidebar convertRect:sidebar.bounds toView:nil];
        NSRect screen=[window convertRectToScreen:native];
        NSRect host=[owner.window convertRectFromScreen:screen];
        NSRect local=[owner convertRect:host fromView:nil];
        if (NSMinX(native)<=NSMinX(window.contentLayoutRect)+1) left=MAX(left,NSMaxX(local));
        else if (NSMinX(native)>NSWidth(window.frame)/2) right=MIN(right,NSMinX(local));
    }
    bounds.origin.x=MIN(NSMaxX(bounds),MAX(NSMinX(bounds),left));
    bounds.size.width=MAX(0,right-NSMinX(bounds));
    return bounds;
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
    window.opaque=translucent ? NO : state.opaque;
    window.backgroundColor=translucent ? NSColor.clearColor : content;
    NSColor *fileBackground=decorated ? NSColor.clearColor : content;
    NSView *root = window.contentView.superview;
    if (!root) return;
    NSSet *sidebarRoots = FISidebarRoots(window);
    NSMapTable<NSView *, NSString *> *targets = [NSMapTable strongToStrongObjectsMapTable];
    // Never insert a paint view into the owned NSSplitView: AppKit would
    // size it as a third pane. File descendants are themed separately below.
    [targets setObject:@"Content" forKey:window.contentView];
    NSMutableArray *views = [NSMutableArray arrayWithObject:root];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view isKindOfClass:FinderiumDesignSurface.class] || [view isKindOfClass:FinderiumFileSeparator.class]) continue;
        NSString *name = NSStringFromClass(view.class);
        if ([name isEqual:@"FinderiumTrafficBackdrop"] || [name isEqual:@"FinderiumSidebarContour"]) continue;
        if ([name containsString:@"QuickLook"] || [name hasPrefix:@"QL"] || [name containsString:@"WebView"] || [view isKindOfClass:NSTextView.class]) continue;
        if ([sidebarRoots containsObject:view] || ([view isKindOfClass:NSVisualEffectView.class] && ((NSVisualEffectView *)view).material == NSVisualEffectMaterialSidebar)) {
            [targets setObject:@"Sidebar" forKey:view];
            continue;
        }
        // Native materials, native glass controls, focus and selection are preserved.
        if ([name containsString:@"NSTitlebarView"]) [targets setObject:@"Tab strip" forKey:view];
        if ([name containsString:@"NSToolbarView"]) [targets setObject:@"Toolbar" forKey:view];
        if ([view isDescendantOf:[FinderiumDualMode browserRootForWindow:window]]) {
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
    FinderiumTabStrip *strip=FIWindowTabStrip(window);
    if (strip) tabBottom=NSMinY([strip convertRect:strip.bounds toView:nil]);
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
        if ([role isEqual:@"Toolbar"]) panel=FIHeaderContentBounds(window,owner,panel);
        surface.frame = panel;
        surface.autoresizingMask = NSViewNotSizable;
        surface.hidden = NSIsEmptyRect(panel);
        [surface setGlassEnabled:glass && [role isEqual:@"Content"]];
        // The tint and blur must fade together. Otherwise a 100% transparent
        // tint still leaves an almost opaque system material behind the files.
        surface.glass.alphaValue=FITransparentBackground() ? FIBackgroundOpacity() : 1;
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
// Hook the actual row class (Finder subclasses can override the AppKit method).
// The native selected state remains authoritative; no delayed background paint.
static const void *FISelectionRoleKey=&FISelectionRoleKey;
static void FIInstallRowSelectionRenderer(NSTableRowView *row) {
    static NSMutableSet<NSString *> *installed;
    if (!installed) installed=[NSMutableSet set];
    Class cls=row.class;
    NSString *name=NSStringFromClass(cls);
    if ([installed containsObject:name]) return;
    SEL selector=@selector(drawSelectionInRect:);
    Method method=class_getInstanceMethod(cls,selector);
    if (!method) return;
    IMP original=method_getImplementation(method);
    IMP replacement=imp_implementationWithBlock(^(NSTableRowView *live,NSRect dirty) {
        NSString *role=nil;
        for (NSView *parent=live.superview; parent; parent=parent.superview)
            if ([parent isKindOfClass:NSTableView.class]) {
                role=objc_getAssociatedObject(parent,FISelectionRoleKey); break;
            }
        NSString *theme=FIDesign(@"finderDesign");
        if (role && FIIsFolderWindow(live.window) && FIFlag(@"serviceEnabled",YES) &&
            !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast && FIPaletteHasRole(theme,role)) {
            if (!live.isSelected || live.isGroupRowStyle) return;
            [NSGraphicsContext saveGraphicsState];
            NSRectClip(dirty);
            [FIPaletteColor(theme,role) setFill];
            NSRect rect=NSInsetRect(live.bounds,2,0);
            [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:6 yRadius:6] fill];
            [NSGraphicsContext restoreGraphicsState];
            return;
        }
        ((void (*)(id,SEL,NSRect))original)(live,selector,dirty);
    });
    class_replaceMethod(cls,selector,replacement,method_getTypeEncoding(method));
    [installed addObject:name];
}

static const void *FIDetailedPaletteKey = &FIDetailedPaletteKey;
static void FIRestoreDetailedPalette(NSWindow *window) {
    NSMapTable<NSView *, NSDictionary *> *saved = objc_getAssociatedObject(window, FIDetailedPaletteKey);
    for (NSView *view in saved) {
        NSDictionary *values = [saved objectForKey:view];
        objc_setAssociatedObject(view,FISelectionRoleKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (values[@"owned"]) { [view removeFromSuperview]; continue; }
        if ([view isKindOfClass:NSTextField.class]) {
            id color = values[@"text"];
            ((NSTextField *)view).textColor = color == NSNull.null ? nil : color;
        } else if ([view isKindOfClass:NSTableRowView.class]) {
            NSTableRowView *row = (NSTableRowView *)view;
            objc_setAssociatedObject(row,FISelectionRoleKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            row.needsDisplay=YES;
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
        if ([view isKindOfClass:NSControl.class] && ![view isDescendantOf:[FinderiumDualMode browserRootForWindow:window]]) continue;
        if ([name containsString:@"QuickLook"] || [name hasPrefix:@"QL"] || [name containsString:@"WebView"] ||
            [view isKindOfClass:NSTextView.class] || [view isKindOfClass:NSSearchField.class]) continue;
        if ([view isKindOfClass:NSTableView.class]) {
            NSTableView *table = (NSTableView *)view;
            BOOL sidebar=table.style==NSTableViewStyleSourceList;
            for (NSView *root in sidebars) if ([table isDescendantOf:root]) { sidebar=YES; break; }
            [saved setObject:@{@"selectionTable":@YES} forKey:table];
            objc_setAssociatedObject(table,FISelectionRoleKey,
                sidebar && FIPaletteHasRole(theme,@"Sidebar selection") ? @"Sidebar selection" : @"Selection",
                OBJC_ASSOCIATION_COPY_NONATOMIC);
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
                FIInstallRowSelectionRenderer(row);
                row.needsDisplay=YES;
                // Selection belongs to AppKit's selection drawing pass. Never
                // bake it into a reusable row's persistent background color.
                if (!sidebar) {
                    NSString *role = index % 2 ? @"Alternating row" : @"Content";
                      row.backgroundColor = FITransparentBackground() ? NSColor.clearColor :
                          [FIPaletteColor(theme,role) colorWithAlphaComponent:FIBackgroundOpacity()];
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

void FIRefreshTableSelection(NSTableView *table) {
    if (!FIIsFolderWindow(table.window) || !FIFlag(@"serviceEnabled",YES)) return;
    [table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *row, NSInteger index) {
        row.needsDisplay=YES;
        for (NSView *child in row.subviews)
            if ([child isKindOfClass:FinderiumFileSeparator.class] ||
                [NSStringFromClass(child.class) isEqual:@"FinderiumAlternativeFileSeparator"])
                child.hidden=row.isSelected || index<0 || index>=table.numberOfRows-1 || row.isGroupRowStyle;
    }];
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

// Paint both surfaces in window coordinates, including spatial toolbar tint.
// Their shared edge therefore has identical colors even across a gradient.
void FIDrawToolbarSurface(NSView *view) {
    NSPoint start=[view convertPoint:NSMakePoint(0,0) fromView:nil];
    NSPoint end=[view convertPoint:NSMakePoint(NSWidth(view.window.frame),0) fromView:nil];
    NSGradient *gradient=[[NSGradient alloc] initWithColors:@[
        FIModernToolbarTintColor(view.window,0), FIModernToolbarTintColor(view.window,.5),
        FIModernToolbarTintColor(view.window,1)]];
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(view.bounds);
    [gradient drawFromPoint:start toPoint:end options:NSGradientDrawsBeforeStartingLocation|NSGradientDrawsAfterEndingLocation];
    [NSGraphicsContext restoreGraphicsState];
}

@interface FinderiumToolbarBackdrop : NSView
@end
@implementation FinderiumToolbarBackdrop
- (void)drawRect:(NSRect)dirtyRect { FIDrawToolbarSurface(self); }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
@end

@interface FinderiumToolbarSpace : NSView
@property (nonatomic, weak) NSView *nativeToolbar;
@property (nonatomic, weak) FinderiumAddressBar *addressBar;
@end
@implementation FinderiumToolbarSpace
- (NSView *)hitTest:(NSPoint)point {
    FinderiumAddressBar *address = self.addressBar;
    if (address.superview && !address.isHiddenOrHasHiddenAncestor) {
        NSPoint local = [address.superview convertPoint:point fromView:self.superview];
        NSView *hit = [address hitTest:local];
        if (hit) return hit;
    }
    NSMutableArray<NSView *> *views=[NSMutableArray arrayWithArray:self.nativeToolbar.subviews ?: @[]];
    while (views.count) {
        NSView *view=views.lastObject; [views removeLastObject];
        if (view.isHiddenOrHasHiddenAncestor) continue;
        if ([view isKindOfClass:NSControl.class]) {
            NSPoint local=[view.superview convertPoint:point fromView:self.superview];
            NSView *hit=[view hitTest:local];
            if (hit) return hit;
        } else [views addObjectsFromArray:view.subviews];
    }
    return nil;
}
@end

// A single flowing sidebar shoulder replaces the rectangular traffic-light
// patch. Keep the curve in points so every density and palette shares it.
static NSBezierPath *FITrafficShoulder(NSRect bounds) {
    CGFloat w=NSWidth(bounds), h=NSHeight(bounds);
    // Toolbar-less disk-image windows have only a narrow traffic-light rail.
    // Preserve a smooth shoulder there instead of squeezing it to a 2pt cusp.
    CGFloat run=MIN(FIGeometry().trafficBlendWidth,w*.42);
    NSBezierPath *path=[NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(0,0)];
    [path lineToPoint:NSMakePoint(0,h)];
    [path lineToPoint:NSMakePoint(w-run,h)];
    [path curveToPoint:NSMakePoint(w,0)
        controlPoint1:NSMakePoint(w-run*.42,h)
        controlPoint2:NSMakePoint(w-run*.58,0)];
    [path closePath];
    return path;
}

@interface FinderiumTrafficTint : NSView
@end
@implementation FinderiumTrafficTint
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    [NSGraphicsContext saveGraphicsState];
    [FITrafficShoulder(self.bounds) addClip];
    FIDrawSidebarSurface(self,FIDesign(@"finderDesign"));
    [NSGraphicsContext restoreGraphicsState];
}
@end

// Paint only the empty upper-right shoulder and the shadow outside the
// sidebar. Native rows, accessibility and hit testing remain in Finder.
@interface FinderiumSidebarContour : NSView
@end
@implementation FinderiumSidebarContour
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    CGFloat h=NSHeight(self.bounds), r=FIGeometry().tabBarHeight;
    CGFloat k=.5522847498307936;
    NSBezierPath *edge=[NSBezierPath bezierPath];
    [edge moveToPoint:NSMakePoint(0,h)];
    [edge curveToPoint:NSMakePoint(r,h-r)
        controlPoint1:NSMakePoint(r*k,h) controlPoint2:NSMakePoint(r,h-r+r*k)];
    [edge lineToPoint:NSMakePoint(r,0)];
    NSBezierPath *cutout=[NSBezierPath bezierPath];
    [cutout moveToPoint:NSMakePoint(0,h)];
    [cutout lineToPoint:NSMakePoint(r,h)];
    [cutout lineToPoint:NSMakePoint(r,h-r)];
    [cutout curveToPoint:NSMakePoint(0,h)
        controlPoint1:NSMakePoint(r,h-r+r*k) controlPoint2:NSMakePoint(r*k,h)];
    [cutout closePath];
    [NSGraphicsContext saveGraphicsState];
    [cutout addClip]; FIDrawToolbarSurface(self);
    [NSGraphicsContext restoreGraphicsState];
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
        [NSGraphicsContext saveGraphicsState];
        NSShadow *shadow=[NSShadow new];
        shadow.shadowColor=[NSColor.blackColor colorWithAlphaComponent:.24];
        shadow.shadowBlurRadius=9; shadow.shadowOffset=NSMakeSize(3,-1);
        [shadow set];
        [[NSColor.blackColor colorWithAlphaComponent:.13] setStroke];
        edge.lineWidth=1/MAX(1,self.window.backingScaleFactor); [edge stroke];
        [NSGraphicsContext restoreGraphicsState];
        [[NSColor.whiteColor colorWithAlphaComponent:.14] setStroke];
        [edge stroke];
    }
}
@end

@interface FinderiumFolderTitle : NSTextField
@end
@implementation FinderiumFolderTitle
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@interface FinderiumTrafficBackdrop : NSView
@end
@implementation FinderiumTrafficBackdrop
- (void)drawRect:(NSRect)dirtyRect {
    [FIWindowPalette(self.window,FIDesign(@"tabDesign"),@"Tab strip") setFill];
    NSRectFill(self.bounds);
}
- (void)layout {
    [super layout];
    NSView *material=self.subviews.firstObject;
    material.wantsLayer=YES;
    CAShapeLayer *mask=[CAShapeLayer layer];
    mask.frame=material.bounds;
    mask.path=FITrafficShoulder(material.bounds).CGPath;
    material.layer.mask=mask;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES;
        self.layer.masksToBounds=YES;
        self.layer.cornerRadius=FIGeometry().trafficCornerRadius;
        self.layer.maskedCorners=kCALayerMinXMaxYCorner;
        NSVisualEffectView *material=[[NSVisualEffectView alloc] initWithFrame:self.bounds];
        material.material=NSVisualEffectMaterialSidebar;
        material.blendingMode=NSVisualEffectBlendingModeBehindWindow;
        material.state=NSVisualEffectStateFollowsWindowActiveState;
        material.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [self addSubview:material];
        FinderiumTrafficTint *tint=[[FinderiumTrafficTint alloc] initWithFrame:self.bounds];
        tint.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [self addSubview:tint];
    }
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)setNeedsDisplay:(BOOL)needsDisplay {
    [super setNeedsDisplay:needsDisplay];
    for (NSView *child in self.subviews) child.needsDisplay=needsDisplay;
}
@end

// Route input in the transparent header area to the native sidebar below it.
@interface FinderiumSidebarInputBridge : NSView
@property (nonatomic, weak) NSView *sidebar;
@end
@implementation FinderiumSidebarInputBridge
- (BOOL)isAccessibilityElement { return NO; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (NSView *)hitTest:(NSPoint)point {
    if (self.isHiddenOrHasHiddenAncestor || self.sidebar.isHiddenOrHasHiddenAncestor || !self.sidebar.window) return nil;
    NSPoint local=[self convertPoint:point fromView:self.superview];
    if (!NSPointInRect(local,self.bounds)) return nil;
    NSPoint screen=[self.window convertPointToScreen:[self.superview convertPoint:point toView:nil]];
    NSPoint world=[self.sidebar.window convertPointFromScreen:screen];
    return [self.sidebar hitTest:[self.sidebar.superview convertPoint:world fromView:nil]];
}
@end

@interface FinderiumWindowChrome : NSObject
@property (nonatomic, strong) FinderiumTabStrip *strip;
@property (nonatomic, strong) FinderiumToolbarBackdrop *toolbarBackdrop;
@property (nonatomic, strong) FinderiumToolbarBackdrop *toolbarBand;
@property (nonatomic, strong) FinderiumAddressBar *addressBar;
@property (nonatomic) BOOL originalToolbarClipping;
@property (nonatomic) BOOL savedToolbarClipping;
@property (nonatomic, strong) FinderiumTrafficBackdrop *trafficBackdrop;
@property (nonatomic, strong) FinderiumSidebarContour *sidebarContour;
@property (nonatomic, strong) NSMapTable<NSView *, FinderiumSidebarInputBridge *> *sidebarInputBridges;
@property (nonatomic, strong) NSMapTable<NSView *, NSNumber *> *sidebarTopInsets;
@property (nonatomic, weak) NSView *trafficContainer;
@property (nonatomic) BOOL trafficContainerClipping;
@property (nonatomic, strong) FinderiumFolderTitle *folderTitle;
@property (nonatomic, weak) NSView *insetToolbar;
@property (nonatomic) NSPoint originalToolbarOrigin;
@property (nonatomic) NSPoint insetToolbarOrigin;
@property (nonatomic, strong) NSTitlebarAccessoryViewController *toolbarSpace;
@property (nonatomic, weak) NSWindow *window;
@property (nonatomic, strong) NSMapTable<NSControl *, NSLayoutConstraint *> *controlHeightConstraints;
@property (nonatomic, strong) NSMapTable<NSControl *, NSNumber *> *controlAutoresizing;
@property (nonatomic, strong) NSMapTable<NSTextField *, NSFont *> *originalToolbarFonts;
@property (nonatomic, strong) NSMapTable<NSButton *, NSValue *> *trafficOrigins;
@property (nonatomic) NSWindowToolbarStyle originalToolbarStyle;
@property (nonatomic) NSWindowTitleVisibility originalTitleVisibility;
@property (nonatomic) NSTitlebarSeparatorStyle originalSeparatorStyle;
@property (nonatomic, strong) NSMapTable<NSSplitViewItem *, NSNumber *> *sidebarLayouts;
@property (nonatomic) BOOL attached;
@property (nonatomic) BOOL updating;
@property (nonatomic, strong) NSMapTable<NSTitlebarAccessoryViewController *, NSDictionary *> *nativeAccessories;
@end
@implementation FinderiumWindowChrome
@end

static NSMapTable<NSWindow *, FinderiumWindowChrome *> *FIWindowChromes(void) {
    static NSMapTable *windows;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ windows = [NSMapTable weakToStrongObjectsMapTable]; });
    return windows;
}

static void FIHandleChromeWindowEvent(NSWindow *window) {
    if (FIIsDiskImageWindow(window)) { FIPrepareDiskImageWindow(window); return; }
    if (!FIIsFolderWindow(window)) return;
    FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
    if (chrome.updating) return;
    // Always install initial chrome immediately. Batch only repeated native
    // notifications once the window is already styled, and repair native resets.
    if (FINativeTabCreationDepth && chrome.attached && FIFlag(@"tabsEnabled",YES) &&
        ![FinderiumDualMode isBorrowedWindow:window] &&
        window.toolbarStyle==NSWindowToolbarStyleExpanded && window.titleVisibility==NSWindowTitleHidden) {
        [FIPendingTabChromeWindows() addObject:window];
        FIHideNativeTabBar(window);
        return;
    }
    FIAttachTabStrip(window);
}
static void FIFinishNativeTabChrome(void) {
    if (FINativeTabCreationDepth) return;
    NSArray<NSWindow *> *pending=FIPendingTabChromeWindows().allObjects;
    [FIPendingTabChromeWindows() removeAllObjects];
    for (NSWindow *window in pending) {
        if (![NSApp.windows containsObject:window] || !window.isVisible || window.isMiniaturized) continue;
        if (window.tabGroup.selectedWindow && window.tabGroup.selectedWindow!=window) continue;
        FIAttachTabStrip(window);
    }
}
#ifdef FINDERIUM_CHROME_TESTING
void FIHandleChromeWindowEventForTesting(NSWindow *window) { FIHandleChromeWindowEvent(window); }
#endif

static void FIUpdateDualToolbarPresentation(void) {
    static NSMapTable<NSView *, NSNumber *> *originalAlpha;
    static NSMapTable<NSScrollView *, NSValue *> *originalScrollerInsets;
    if (!originalAlpha) originalAlpha=[NSMapTable weakToStrongObjectsMapTable];
    if (!originalScrollerInsets) originalScrollerInsets=[NSMapTable weakToStrongObjectsMapTable];
    NSHashTable<NSScrollView *> *insetScrollers=[NSHashTable weakObjectsHashTable];
    NSHashTable<NSView *> *suppressed=[NSHashTable weakObjectsHashTable];
    for (NSWindow *window in FIWindowChromes()) {
        FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
        BOOL selected=!window.tabGroup.selectedWindow || window.tabGroup.selectedWindow==window;
        BOOL dual=[FinderiumDualMode isDualForWindow:window];
        if (dual) [FinderiumDualMode browserRootForWindow:window].alphaValue=selected ? 1 : 0;
        if (chrome.attached && dual && selected && FIFlag(@"tabsEnabled",YES)) {
            NSView *toolbar=FINativeToolbarView(window);
            if (toolbar) [suppressed addObject:toolbar];
            chrome.toolbarBand.hidden=YES;
            chrome.toolbarBackdrop.hidden=YES;
            chrome.folderTitle.hidden=YES;
            chrome.sidebarContour.hidden=YES;
        } else if (dual || !selected) {
            chrome.toolbarBand.hidden=YES;
            chrome.toolbarBackdrop.hidden=YES;
            chrome.folderTitle.hidden=YES;
            chrome.sidebarContour.hidden=YES;
        } else chrome.sidebarContour.hidden=NO;
        if (chrome.attached && !dual && selected && chrome.sidebarContour.superview && FIFlag(@"tabsEnabled",YES)) {
            // Keep the native rounded thumb below the sidebar's curved shoulder.
            // Inset only the scroller track, leaving sidebar rows and scrolling
            // geometry intact. Window coordinates account for full-height sidebars.
            NSRect rail=[chrome.strip convertRect:chrome.strip.bounds toView:nil];
            CGFloat trackTop=NSMinY(rail)-FIGeometry().tabBarHeight+12;
            NSMutableArray<NSView *> *pending=[FISidebarRoots(window).allObjects mutableCopy];
            while (pending.count) {
                NSView *view=pending.lastObject; [pending removeLastObject];
                if (![view isKindOfClass:NSScrollView.class]) { [pending addObjectsFromArray:view.subviews]; continue; }
                NSScrollView *scroll=(NSScrollView *)view;
                NSValue *saved=[originalScrollerInsets objectForKey:scroll];
                NSEdgeInsets insets=scroll.scrollerInsets;
                if (!saved) {
                    saved=[NSValue valueWithBytes:&insets objCType:@encode(NSEdgeInsets)];
                    [originalScrollerInsets setObject:saved forKey:scroll];
                } else [saved getValue:&insets size:sizeof(insets)];
                NSRect rect=[scroll convertRect:scroll.bounds toView:nil];
                insets.top=MAX(insets.top,MAX(0,NSMaxY(rect)-trackTop));
                if (!NSEdgeInsetsEqual(scroll.scrollerInsets,insets)) scroll.scrollerInsets=insets;
                [insetScrollers addObject:scroll];
            }
        }
    }
    for (NSScrollView *scroll in originalScrollerInsets.keyEnumerator.allObjects) {
        if ([insetScrollers containsObject:scroll]) continue;
        NSEdgeInsets insets;
        [[originalScrollerInsets objectForKey:scroll] getValue:&insets size:sizeof(insets)];
        scroll.scrollerInsets=insets;
        [originalScrollerInsets removeObjectForKey:scroll];
    }
    for (NSView *view in originalAlpha.keyEnumerator.allObjects) {
        if ([suppressed containsObject:view]) continue;
        view.alphaValue=[[originalAlpha objectForKey:view] doubleValue];
        [originalAlpha removeObjectForKey:view];
    }
    for (NSView *view in suppressed) {
        if (![originalAlpha objectForKey:view]) [originalAlpha setObject:@(view.alphaValue) forKey:view];
        view.alphaValue=0;
    }
}

FinderiumTabStrip *FIWindowTabStrip(NSWindow *window) {
    FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
    return chrome.attached && chrome.strip.superview ? chrome.strip : nil;
}

// Offset the toolbar contents as one coordinate space, including native bezels
// and hit testing. Native cells keep their parents and event handling.
static void FIRestoreToolbarTopInset(FinderiumWindowChrome *chrome) {
    NSView *toolbar=chrome.insetToolbar;
    if (toolbar && NSEqualPoints(toolbar.bounds.origin,chrome.insetToolbarOrigin))
        toolbar.boundsOrigin=chrome.originalToolbarOrigin;
    if (toolbar && chrome.savedToolbarClipping) toolbar.clipsToBounds=chrome.originalToolbarClipping;
    chrome.savedToolbarClipping=NO;
    chrome.insetToolbar=nil;
}
static void FIRestoreHeaderGeometry(FinderiumWindowChrome *chrome) {
    [chrome.addressBar removeFromSuperview];
    chrome.addressBar = nil;
    for (NSView *sidebar in chrome.sidebarTopInsets.keyEnumerator.allObjects) {
        NSEdgeInsets insets=sidebar.additionalSafeAreaInsets;
        insets.top=[[chrome.sidebarTopInsets objectForKey:sidebar] doubleValue];
        sidebar.additionalSafeAreaInsets=insets;
    }
    [chrome.sidebarTopInsets removeAllObjects];
    for (NSView *bridge in chrome.sidebarInputBridges.objectEnumerator.allObjects) [bridge removeFromSuperview];
    [chrome.sidebarInputBridges removeAllObjects];
    NSUInteger index=[chrome.window.titlebarAccessoryViewControllers indexOfObjectIdenticalTo:chrome.toolbarSpace];
    if (index!=NSNotFound) [chrome.window removeTitlebarAccessoryViewControllerAtIndex:index];
    chrome.toolbarSpace=nil;
    if (chrome.trafficContainer) chrome.trafficContainer.clipsToBounds=chrome.trafficContainerClipping;
    chrome.trafficContainer=nil;
    for (NSControl *control in chrome.controlHeightConstraints) [chrome.controlHeightConstraints objectForKey:control].active=NO;
    [chrome.controlHeightConstraints removeAllObjects];
    for (NSControl *control in chrome.controlAutoresizing) control.translatesAutoresizingMaskIntoConstraints=[[chrome.controlAutoresizing objectForKey:control] boolValue];
    [chrome.controlAutoresizing removeAllObjects];
    for (NSTextField *field in chrome.originalToolbarFonts) field.font=[chrome.originalToolbarFonts objectForKey:field];
    [chrome.originalToolbarFonts removeAllObjects];
    for (NSButton *button in chrome.trafficOrigins) [button setFrameOrigin:[[chrome.trafficOrigins objectForKey:button] pointValue]];
    [chrome.trafficOrigins removeAllObjects];
}
static void FICenterTrafficLights(NSWindow *window, FinderiumWindowChrome *chrome, NSRect tabFrame);
static void FIApplyToolbarTopInset(NSWindow *window) {
    FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
    NSView *toolbar=chrome.toolbarBackdrop.superview;
    chrome.toolbarBand.hidden=NO;
    if (!chrome.attached || !toolbar) return;
    // Keep an already aligned toolbar in place. Restoring its native origin
    // before applying the same offset dirties AppKit's entire header twice.
    if (chrome.insetToolbar!=toolbar) FIRestoreToolbarTopInset(chrome);
    FIInterfaceGeometry geometry=FIGeometry();
    BOOL metricsChanged=NO;
    if (!chrome.controlHeightConstraints) chrome.controlHeightConstraints=[NSMapTable weakToStrongObjectsMapTable];
    if (!chrome.controlAutoresizing) chrome.controlAutoresizing=[NSMapTable weakToStrongObjectsMapTable];
    if (!chrome.originalToolbarFonts) chrome.originalToolbarFonts=[NSMapTable weakToStrongObjectsMapTable];
    NSMutableArray<NSView *> *views=[NSMutableArray arrayWithArray:toolbar.subviews];
    while (views.count) {
        NSView *view=views.lastObject; [views removeLastObject];
        if ([view isKindOfClass:NSButton.class] || [view isKindOfClass:NSSegmentedControl.class] || [view isKindOfClass:NSSearchField.class]) {
            NSControl *control=(NSControl *)view;
            NSLayoutConstraint *height=[chrome.controlHeightConstraints objectForKey:control];
            if (!height) {
                metricsChanged=YES;
                [chrome.controlAutoresizing setObject:@(control.translatesAutoresizingMaskIntoConstraints) forKey:control];
                control.translatesAutoresizingMaskIntoConstraints=NO;
                height=[control.heightAnchor constraintEqualToConstant:geometry.controlHeight];
                height.identifier=@"FinderiumNativeControlHeight";
                height.priority=NSLayoutPriorityRequired;
                height.active=YES;
                [chrome.controlHeightConstraints setObject:height forKey:control];
            }
            if (fabs(height.constant-geometry.controlHeight)>.01) {
                height.constant=geometry.controlHeight; metricsChanged=YES;
            }
            if ([control isKindOfClass:NSSearchField.class]) {
                NSTextField *field=(NSTextField *)control;
                if (![chrome.originalToolbarFonts objectForKey:field] && field.font) [chrome.originalToolbarFonts setObject:field.font forKey:field];
                NSFont *font=[NSFont systemFontOfSize:geometry.searchFontSize];
                if (![field.font isEqual:font]) { field.font=font; metricsChanged=YES; }
            }
            continue; // Native cells own their internal views and Liquid Glass.
        }
        [views addObjectsFromArray:view.subviews];
    }
    for (NSToolbarItem *item in window.toolbar.items) {
        if (([item.itemIdentifier isEqual:@"folder"] || [item.itemIdentifier isEqual:@"com.apple.finder.TITLE"]) &&
            [item.view isKindOfClass:NSTextField.class]) {
            NSTextField *title=(NSTextField *)item.view;
            if (![chrome.originalToolbarFonts objectForKey:title] && title.font)
                [chrome.originalToolbarFonts setObject:title.font forKey:title];
            NSFont *font=[NSFont systemFontOfSize:geometry.titleFontSize weight:NSFontWeightSemibold];
            if (![title.font isEqual:font]) { title.font=font; metricsChanged=YES; }
        }
    }
    // Reserve the difference through AppKit's accessory layout so the content
    // layout guide and full-height sidebar get the same 90-point header.
    // Native toolbar frames and glass sizes remain under AppKit's control;
    // the row includes this padding and the native controls share its axis.
    NSRect outerFrame=window.frame;
    [window.contentView.superview layoutSubtreeIfNeeded];
    CGFloat reserved=chrome.toolbarSpace ? NSHeight(chrome.toolbarSpace.view.frame) : 0;
    CGFloat external=0;
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers)
        if (accessory!=chrome.toolbarSpace && accessory.layoutAttribute==NSLayoutAttributeBottom && !accessory.hidden)
            external+=NSHeight(accessory.view.frame);
    CGFloat nativeHeader=MAX(0,NSHeight(toolbar.superview.bounds)-reserved-external);
    CGFloat addressHeight = [FinderiumDualMode isDualForWindow:window] ? 0 : FIAddressBarHeight();
    CGFloat extra=MAX(0,geometry.tabBarHeight+geometry.toolbarHeight+addressHeight-nativeHeader);
    if (!chrome.toolbarSpace) {
        chrome.toolbarSpace=[NSTitlebarAccessoryViewController new];
        chrome.toolbarSpace.layoutAttribute=NSLayoutAttributeBottom;
        chrome.toolbarSpace.automaticallyAdjustsSize=NO;
        chrome.toolbarSpace.view=[[FinderiumToolbarSpace alloc] initWithFrame:NSMakeRect(0,0,NSWidth(window.frame),extra)];
        [window insertTitlebarAccessoryViewController:chrome.toolbarSpace atIndex:0];
    }
    // This transparent accessory only reserves layout space. AppKit's soft
    // scroll edge would add a dark scrim over the full-height sidebar.
    if (@available(macOS 26.1, *)) {
        if (chrome.toolbarSpace.preferredScrollEdgeEffectStyle!=NSScrollEdgeEffectStyle.hardStyle)
            chrome.toolbarSpace.preferredScrollEdgeEffectStyle=NSScrollEdgeEffectStyle.hardStyle;
    }
    NSSize reservation=NSMakeSize(NSWidth(window.frame),extra);
    if (!NSEqualSizes(chrome.toolbarSpace.view.frame.size,reservation)) {
        [chrome.toolbarSpace.view setFrameSize:reservation]; metricsChanged=YES;
    }
    if (fabs(chrome.toolbarSpace.fullScreenMinHeight-extra)>.01) {
        chrome.toolbarSpace.fullScreenMinHeight=extra; metricsChanged=YES;
    }
    if (metricsChanged) [window.contentView.superview layoutSubtreeIfNeeded];
    if (!NSEqualRects(window.frame,outerFrame)) {
        [window setFrame:outerFrame display:NO];
        [window.contentView.superview layoutSubtreeIfNeeded];
    }
    ((FinderiumToolbarSpace *)chrome.toolbarSpace.view).nativeToolbar=toolbar;
    if (chrome.insetToolbar!=toolbar || !chrome.savedToolbarClipping) {
        chrome.originalToolbarClipping=toolbar.clipsToBounds;
        chrome.originalToolbarOrigin=toolbar.bounds.origin;
        chrome.savedToolbarClipping=YES;
    } else if (!NSEqualPoints(toolbar.bounds.origin,chrome.insetToolbarOrigin)) {
        // Finder supplied a new native origin (e.g. after changing toolbar mode).
        chrome.originalToolbarOrigin=toolbar.bounds.origin;
    }
    chrome.insetToolbar=toolbar;
    if (toolbar.clipsToBounds) toolbar.clipsToBounds=NO;
    chrome.insetToolbarOrigin=toolbar.bounds.origin;
    NSControl *reference=nil;
    for (NSControl *control in chrome.controlHeightConstraints) {
        if (!control.isHiddenOrHasHiddenAncestor && control.window==toolbar.window && NSHeight(control.bounds)>0) { reference=control; break; }
    }
    if (reference) {
        NSRect controlRect=[reference convertRect:reference.bounds toView:nil];
        NSRect tabRect=[chrome.strip convertRect:chrome.strip.bounds toView:nil];
        CGFloat target=NSMinY(tabRect)-geometry.toolbarHeight/2;
        CGFloat offset=NSMidY(controlRect)-target;
        NSPoint origin=toolbar.bounds.origin;
        origin.y+=toolbar.isFlipped ? -offset : offset;
        if (fabs(offset)>.1) toolbar.boundsOrigin=origin;
        chrome.insetToolbarOrigin=toolbar.bounds.origin;
    }
    if (!chrome.toolbarBand) chrome.toolbarBand=[[FinderiumToolbarBackdrop alloc] initWithFrame:NSZeroRect];
    if (chrome.toolbarBand.superview!=toolbar.superview)
        [toolbar.superview addSubview:chrome.toolbarBand positioned:NSWindowBelow relativeTo:toolbar];
    NSRect header=[toolbar.superview convertRect:toolbar.superview.bounds toView:nil];
    NSRect band=NSMakeRect(NSMinX(header),NSMaxY(header)-geometry.tabBarHeight-geometry.toolbarHeight,NSWidth(header),geometry.toolbarHeight);
    chrome.toolbarBand.frame=FIHeaderContentBounds(window,toolbar.superview,[toolbar.superview convertRect:band fromView:nil]);
    chrome.toolbarBand.autoresizingMask=NSViewWidthSizable | (toolbar.superview.isFlipped ? NSViewMaxYMargin : NSViewMinYMargin);
    chrome.toolbarBand.needsDisplay=YES;
    if (addressHeight > 0) {
        if (!chrome.addressBar) chrome.addressBar = [[FinderiumAddressBar alloc] initWithHostWindow:window];
        if (chrome.addressBar.superview != toolbar.superview)
            [toolbar.superview addSubview:chrome.addressBar positioned:NSWindowAbove relativeTo:toolbar];
        NSRect row = NSMakeRect(NSMinX(header),NSMinY(band)-addressHeight,NSWidth(header),addressHeight);
        chrome.addressBar.frame = FIHeaderContentBounds(window,toolbar.superview,[toolbar.superview convertRect:row fromView:nil]);
        [chrome.addressBar refresh];
        [chrome.addressBar setNeedsLayout:YES];
    } else {
        [chrome.addressBar removeFromSuperview];
        chrome.addressBar = nil;
    }
    ((FinderiumToolbarSpace *)chrome.toolbarSpace.view).addressBar = chrome.addressBar;
    NSRect backdrop=chrome.toolbarBackdrop.frame;
    backdrop.origin.y=toolbar.bounds.origin.y;
    backdrop.size.height=NSHeight(toolbar.bounds);
    chrome.toolbarBackdrop.frame=FIHeaderContentBounds(window,toolbar,backdrop);
    NSRect tabFrame=[chrome.strip convertRect:chrome.strip.bounds toView:nil];
    FICenterTrafficLights(window,chrome,tabFrame);
    if (!chrome.sidebarInputBridges) chrome.sidebarInputBridges=[NSMapTable weakToStrongObjectsMapTable];
    NSSet<NSView *> *sidebars=FISidebarRoots(window);
    if (!chrome.sidebarTopInsets) chrome.sidebarTopInsets=[NSMapTable weakToStrongObjectsMapTable];
    for (NSView *sidebar in chrome.sidebarTopInsets.keyEnumerator.allObjects) {
        if ([sidebars containsObject:sidebar]) continue;
        NSEdgeInsets insets=sidebar.additionalSafeAreaInsets;
        insets.top=[[chrome.sidebarTopInsets objectForKey:sidebar] doubleValue];
        sidebar.additionalSafeAreaInsets=insets;
        [chrome.sidebarTopInsets removeObjectForKey:sidebar];
    }
    for (NSView *sidebar in sidebars) {
        if (!sidebar.window || sidebar.isHiddenOrHasHiddenAncestor) continue;
        NSNumber *original=[chrome.sidebarTopInsets objectForKey:sidebar];
        if (!original) {
            // Dual Mode reparents sidebars between windows. Transfer ownership
            // so the same six-point inset is never added twice.
            for (FinderiumWindowChrome *other in FIWindowChromes().objectEnumerator) {
                if (other==chrome) continue;
                original=[other.sidebarTopInsets objectForKey:sidebar];
                if (original) { [other.sidebarTopInsets removeObjectForKey:sidebar]; break; }
            }
            if (!original) original=@(sidebar.additionalSafeAreaInsets.top);
            [chrome.sidebarTopInsets setObject:original forKey:sidebar];
        }
        NSEdgeInsets insets=sidebar.additionalSafeAreaInsets;
        CGFloat top=original.doubleValue+geometry.sidebarTopSpacing;
        if (fabs(insets.top-top)>.01) {
            insets.top=top;
            sidebar.additionalSafeAreaInsets=insets;
            [sidebar layoutSubtreeIfNeeded];
            metricsChanged=YES;
        }
    }
    for (NSView *sidebar in chrome.sidebarInputBridges.keyEnumerator.allObjects) {
        if (![sidebars containsObject:sidebar] || sidebar.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(sidebar.visibleRect)) {
            [[chrome.sidebarInputBridges objectForKey:sidebar] removeFromSuperview];
            [chrome.sidebarInputBridges removeObjectForKey:sidebar];
        }
    }
    for (NSView *sidebar in sidebars) {
        if (!sidebar.window || sidebar.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(sidebar.visibleRect)) continue;
        FinderiumSidebarInputBridge *bridge=[chrome.sidebarInputBridges objectForKey:sidebar];
        if (!bridge) {
            bridge=[[FinderiumSidebarInputBridge alloc] initWithFrame:NSZeroRect];
            bridge.sidebar=sidebar;
            [chrome.sidebarInputBridges setObject:bridge forKey:sidebar];
        }
        NSRect screen=[sidebar.window convertRectToScreen:[sidebar convertRect:sidebar.visibleRect toView:nil]];
        NSRect world=[toolbar.window convertRectFromScreen:screen];
        NSRect input=NSIntersectionRect(world,NSMakeRect(NSMinX(header),NSMinY(header),NSWidth(header),MAX(0,NSMinY(tabFrame)-NSMinY(header))));
        bridge.frame=[toolbar.superview convertRect:input fromView:nil];
        bridge.hidden=NSIsEmptyRect(input);
        if (bridge.superview!=toolbar.superview) [bridge removeFromSuperview];
        [toolbar.superview addSubview:bridge positioned:NSWindowAbove relativeTo:toolbar];
    }
    if (metricsChanged) {
        __weak NSWindow *weakWindow=window;
        dispatch_async(dispatch_get_main_queue(), ^{ if (weakWindow) FIAttachTabStrip(weakWindow); });
    }
}

static void FICenterTrafficLights(NSWindow *window, FinderiumWindowChrome *chrome, NSRect tabFrame) {
    if (!chrome.trafficOrigins) chrome.trafficOrigins=[NSMapTable weakToStrongObjectsMapTable];
    NSButton *close=[window standardWindowButton:NSWindowCloseButton];
    CGFloat delta=0;
    if (close && !close.isHiddenOrHasHiddenAncestor) {
        NSRect rect=[close convertRect:close.bounds toView:nil];
        delta=FIGeometry().trafficLeadingInset-NSMinX(rect);
    }
    for (NSNumber *type in @[@(NSWindowCloseButton),@(NSWindowMiniaturizeButton),@(NSWindowZoomButton)]) {
        NSButton *button=[window standardWindowButton:type.integerValue];
        if (!button || button.isHiddenOrHasHiddenAncestor || !button.superview) continue;
        if (![chrome.trafficOrigins objectForKey:button]) [chrome.trafficOrigins setObject:[NSValue valueWithPoint:button.frame.origin] forKey:button];
        NSPoint axis=[button.superview convertPoint:NSMakePoint(0,NSMidY(tabFrame)) fromView:nil];
        NSPoint origin=button.frame.origin;
        NSRect world=[button convertRect:button.bounds toView:nil];
        origin.x=[button.superview convertPoint:NSMakePoint(NSMinX(world)+delta,NSMinY(world)) fromView:nil].x;
        origin.y=axis.y-NSHeight(button.frame)/2;
        if (!NSEqualPoints(button.frame.origin,origin)) [button setFrameOrigin:origin];
    }
}

static void FIPositionFolderTitle(NSWindow *window) {
    FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
    if (chrome.folderTitle) chrome.folderTitle.hidden=YES;
    if (!chrome.attached || [FinderiumDualMode isDualForWindow:window] || !window.toolbar || !window.title.length) return;
    NSToolbarItem *back=nil;
    for (NSToolbarItem *item in window.toolbar.items) {
        if ([item.itemIdentifier isEqual:@"com.apple.finder.BACK"]) back=item;
        // Some toolbar delegates already provide the native folder title.
        if ([item.itemIdentifier isEqual:@"folder"] || [item.itemIdentifier isEqual:@"com.apple.finder.TITLE"] ||
            ([item.view isKindOfClass:NSTextField.class] && [((NSTextField *)item.view).stringValue isEqual:window.title])) return;
    }
    NSView *backView=back.view;
    if (!backView || backView.isHiddenOrHasHiddenAncestor || backView.window!=FINativeToolbarView(window).window) return;
    NSView *toolbarView=backView.superview;
    while (toolbarView && ![NSStringFromClass(toolbarView.class) containsString:@"NSToolbarView"]) toolbarView=toolbarView.superview;
    if (!toolbarView) return;
    NSRect navigation=[backView convertRect:backView.bounds toView:toolbarView];
    CGFloat left=NSMaxX(navigation)+FIGeometry().toolbarPadding;
    CGFloat right=NSWidth(toolbarView.bounds)-FIGeometry().toolbarPadding;
    NSMutableArray<NSView *> *views=[NSMutableArray arrayWithArray:toolbarView.subviews];
    while (views.count) {
        NSView *view=views.lastObject; [views removeLastObject];
        if (view==chrome.folderTitle || view.isHiddenOrHasHiddenAncestor || view==backView || [view isDescendantOf:backView]) continue;
        if ([view isKindOfClass:NSControl.class]) {
            NSRect rect=[view convertRect:view.bounds toView:toolbarView];
            if (NSWidth(rect)>0 && NSMaxX(rect)>left) right=MIN(right,NSMinX(rect)-FIGeometry().groupSpacing);
            continue;
        }
        [views addObjectsFromArray:view.subviews];
    }
    CGFloat width=MIN(320,MAX(0,right-left));
    if (width<48) return; // Give native controls priority in narrow windows.
    if (!chrome.folderTitle) {
        chrome.folderTitle=[FinderiumFolderTitle labelWithString:window.title];
        chrome.folderTitle.font=[NSFont systemFontOfSize:FIGeometry().titleFontSize weight:NSFontWeightSemibold];
        chrome.folderTitle.lineBreakMode=NSLineBreakByTruncatingMiddle;
        chrome.folderTitle.maximumNumberOfLines=1;
        chrome.folderTitle.clipsToBounds=YES;
    }
    if (chrome.folderTitle.superview!=toolbarView) [toolbarView addSubview:chrome.folderTitle];
    chrome.folderTitle.stringValue=window.title;
    NSString *theme=FIDesign(@"finderDesign");
    chrome.folderTitle.textColor=FIPaletteHasRole(theme,@"Primary text") ? FIPaletteColor(theme,@"Primary text") : NSColor.labelColor;
    chrome.folderTitle.frame=FICenteredLabelFrame(chrome.folderTitle,left,NSMidY(navigation),width);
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
        // Initial styling is complete. A native New Tab normally already
        // joined and selected it; avoid repeating presentation/layout.
        if ([group.windows containsObject:tab] && group.selectedWindow==tab) return;
        if (!group) {
            [host addTabbedWindow:tab ordered:NSWindowAbove];
            group=host.tabGroup;
        }
        if (![group.windows containsObject:tab]) {
            NSUInteger index = [group.windows indexOfObjectIdenticalTo:host];
            if (index == NSNotFound) return;
            [group insertWindow:tab atIndex:index + 1];
        }
        group.selectedWindow = tab;
        if (!tab.isKeyWindow) [tab makeKeyAndOrderFront:nil];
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
    if (!window.isKeyWindow) [window makeKeyAndOrderFront:nil];
    NSSet<NSWindow *> *before = [NSSet setWithArray:NSApp.windows];
    BOOL opened=NO;
    FINativeTabCreationDepth++;
    @try {
        opened=FIPerformMenuItemKey(@"t");
        if (opened) FIGroupCreatedTab(window,before,0);
    } @finally {
        FINativeTabCreationDepth--;
        // Complete the remaining work before returning to AppKit's first paint.
        FIFinishNativeTabChrome();
    }
    return opened;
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
        if (accessory == chrome.toolbarSpace || accessory.layoutAttribute != NSLayoutAttributeBottom) continue;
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
            [chrome.nativeAccessories setObject:@{@"hidden":@(accessory.isHidden),
                @"height":@(NSHeight(accessory.view.frame)), @"automatic":@(accessory.automaticallyAdjustsSize),
                @"fullscreen":@(accessory.fullScreenMinHeight)} forKey:accessory];
        }
        // AppKit requires its native bar when there are multiple tabs. The public
        // accessory API collapses that row without removing it or changing its views.
        if (!accessory.hidden) accessory.hidden = YES;
        if (window.styleMask & NSWindowStyleMaskFullScreen) {
            // Fullscreen can retain a native tab-row reservation even when hidden.
            if (accessory.automaticallyAdjustsSize) accessory.automaticallyAdjustsSize=NO;
            if (accessory.fullScreenMinHeight!=0) accessory.fullScreenMinHeight=0;
            if (NSHeight(accessory.view.frame)!=0)
                [accessory.view setFrameSize:NSMakeSize(NSWidth(accessory.view.frame),0)];
        }
        FIHiddenTabBarCount++;
    }
}

static void FIRestoreNativeAccessories(FinderiumWindowChrome *chrome) {
    for (NSTitlebarAccessoryViewController *accessory in chrome.nativeAccessories) {
        NSDictionary *original=[chrome.nativeAccessories objectForKey:accessory];
        accessory.automaticallyAdjustsSize=[original[@"automatic"] boolValue];
        accessory.fullScreenMinHeight=[original[@"fullscreen"] doubleValue];
        [accessory.view setFrameSize:NSMakeSize(NSWidth(accessory.view.frame),[original[@"height"] doubleValue])];
        accessory.hidden=[original[@"hidden"] boolValue];
    }
    [chrome.nativeAccessories removeAllObjects];
}

void FIRestoreDiskImageChrome(NSWindow *window) {
    FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
    if (!chrome || chrome.updating) return;
    chrome.updating=YES;
    FIRestoreToolbarTopInset(chrome);
    FIRestoreHeaderGeometry(chrome);
    FIRestoreDetailedPalette(window);
    FIApplyAlternativeWindowDesign(window,NO);
    FIApplyCurrentWindowDesign(window,NO);
    [chrome.strip removeFromSuperview];
    [chrome.folderTitle removeFromSuperview];
    [chrome.toolbarBand removeFromSuperview];
    [chrome.toolbarBackdrop removeFromSuperview];
    [chrome.trafficBackdrop removeFromSuperview];
    [chrome.sidebarContour removeFromSuperview];
    if (chrome.attached) {
        window.toolbarStyle=chrome.originalToolbarStyle;
        window.titleVisibility=chrome.originalTitleVisibility;
        window.titlebarSeparatorStyle=chrome.originalSeparatorStyle;
    }
    FIRestoreNativeAccessories(chrome);
    [FIPendingTabChromeWindows() removeObject:window];
    [FIWindowChromes() removeObjectForKey:window];
}

void FIAttachTabStrip(NSWindow *window) {
    if (FIIsDiskImageWindow(window)) { FIPrepareDiskImageWindow(window); return; }
    if (!FIIsFolderWindow(window)) return;
    FinderiumWindowChrome *chrome = [FIWindowChromes() objectForKey:window];
    if (chrome.updating || chrome.strip.reordering) return;
    FIApplyNativeToolbarIconScale(window);
    if ([FinderiumDualMode isBorrowedWindow:window]) { FIApplyWindowDesign(window); return; }
    NSRect originalFrame = window.frame;
    if (!FIFlag(@"tabsEnabled", YES)) {
        FIRestoreToolbarTopInset(chrome);
        FIRestoreHeaderGeometry(chrome);
        [chrome.folderTitle removeFromSuperview];
        chrome.folderTitle=nil;
        FIApplyWindowDesign(window);
        FIRestoreToolbarSpacing();
        if (!chrome.attached) return;
        chrome.updating = YES;
        [chrome.strip removeFromSuperview];
        window.toolbarStyle = chrome.originalToolbarStyle;
        window.titleVisibility = chrome.originalTitleVisibility;
        window.titlebarSeparatorStyle = chrome.originalSeparatorStyle;
        [chrome.sidebarLayouts removeAllObjects];
        chrome.attached = NO;
        [chrome.toolbarBand removeFromSuperview];
        chrome.toolbarBand=nil;
        [chrome.toolbarBackdrop removeFromSuperview];
        chrome.toolbarBackdrop = nil;
        [chrome.trafficBackdrop removeFromSuperview];
        chrome.trafficBackdrop=nil;
        [chrome.sidebarContour removeFromSuperview];
        chrome.sidebarContour=nil;
        FIRestoreNativeAccessories(chrome);
        if (!NSEqualRects(window.frame, originalFrame)) [window setFrame:originalFrame display:NO];
        chrome.updating = NO;
        FIUpdateDualToolbarPresentation();
        return;
    }
    if (!chrome) {
        chrome = [FinderiumWindowChrome new];
        chrome.window=window;
        chrome.nativeAccessories = [NSMapTable weakToStrongObjectsMapTable];
        chrome.sidebarLayouts = [NSMapTable weakToStrongObjectsMapTable];
        [FIWindowChromes() setObject:chrome forKey:window];
        chrome.strip = [[FinderiumTabStrip alloc] initWithHostWindow:window];
    }
    chrome.updating = YES;
    if (!chrome.attached) {
        [window.contentView.superview layoutSubtreeIfNeeded];
        chrome.originalToolbarStyle = window.toolbarStyle;
        chrome.originalTitleVisibility = window.titleVisibility;
        chrome.originalSeparatorStyle = window.titlebarSeparatorStyle;
        window.toolbarStyle = NSWindowToolbarStyleExpanded;
        window.titleVisibility = NSWindowTitleHidden;
        [window.contentView.superview addSubview:chrome.strip positioned:NSWindowAbove relativeTo:nil];
        chrome.attached = YES;
    }
    if (window.titlebarSeparatorStyle!=NSTitlebarSeparatorStyleNone)
        window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    // Finder may reset its window configuration after tab changes.
    if (window.toolbarStyle != NSWindowToolbarStyleExpanded) window.toolbarStyle = NSWindowToolbarStyleExpanded;
    if (window.titleVisibility != NSWindowTitleHidden) window.titleVisibility = NSWindowTitleHidden;
    // Paint once after native geometry has settled, rather than restoring and
    // recreating every row decoration twice per layout.
    [window.contentView.superview layoutSubtreeIfNeeded];
    if (!NSEqualRects(window.frame,originalFrame)) {
        [window setFrame:originalFrame display:NO];
        [window.contentView.superview layoutSubtreeIfNeeded];
    }
    // Never change styleMask on a live tab. Rebuilding its frame can detach it
    // from the native tab group. Control only the sidebar's documented layout.
    NSMutableArray<NSViewController *> *controllers = [NSMutableArray array];
    if (window.contentViewController) [controllers addObject:window.contentViewController];
    // Finder can own its content controllers outside NSWindow's controller
    // property. Discover those via public responder/delegate relationships too.
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    if (window.contentView) [views addObject:[FinderiumDualMode browserRootForWindow:window]];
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
    CGFloat leading = 12.0;
    NSButton *leadingClose=[window standardWindowButton:NSWindowCloseButton];
    CGFloat trafficShift=0;
    if (leadingClose && !leadingClose.isHiddenOrHasHiddenAncestor)
        trafficShift=FIGeometry().trafficLeadingInset-NSMinX([leadingClose convertRect:leadingClose.bounds toView:nil]);
    for (NSNumber *type in @[@(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton)]) {
        NSButton *button = [window standardWindowButton:type.integerValue];
        if (!button || button.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [button convertRect:button.bounds toView:nil];
        leading = MAX(leading, NSMaxX(rect) + trafficShift + FIGeometry().trafficTabGap);
    }
    // Let the first tab nest into the sidebar shoulder, as in a native browser.
    for (NSSplitViewItem *item in chrome.sidebarLayouts) {
        NSView *sidebar = item.viewController.view;
        if (item.isCollapsed || sidebar.window != window || sidebar.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [sidebar convertRect:sidebar.bounds toView:nil];
        if (NSWidth(rect) <= 0 || NSHeight(rect) <= 0) continue;
        // A sidebar in the right half of Dual Mode must not shift the whole row.
        if (NSMinX(rect) > NSMinX(window.contentLayoutRect) + 1.0) continue;
        leading=MAX(leading,NSMaxX(rect)-FIGeometry().tabBarHeight);
        for (NSView *ancestor = sidebar.superview; ancestor; ancestor = ancestor.superview) {
            if ([ancestor isKindOfClass:NSSplitView.class]) { sidebarSplit = (NSSplitView *)ancestor; break; }
        }
    }
    if (![FinderiumDualMode isDualForWindow:window]) {
        FIPositionNavigation(window, sidebarSplit);
        FIAlignToolbar(window);
    }
    // Own only the tab rail. Right accessories have a fixed system height, so
    // reserve the extra header through a bottom accessory and place our view
    // in the frame's coordinate space. Native Finder views keep their parents.
    CGFloat width=MAX(0,NSWidth(window.frame)-leading);
    NSView *frameView=FINativeToolbarView(window).superview ?: window.contentView.superview;
    if (chrome.strip.superview!=frameView) [frameView addSubview:chrome.strip positioned:NSWindowAbove relativeTo:nil];
    NSRect header=[frameView convertRect:frameView.bounds toView:nil];
    width=MAX(0,NSWidth(header)-leading);
    NSRect rail=NSMakeRect(NSMinX(header)+leading,NSMaxY(header)-FIGeometry().tabBarHeight,width,FIGeometry().tabBarHeight);
    chrome.strip.frame=[frameView convertRect:rail fromView:nil];
    chrome.strip.autoresizingMask=NSViewWidthSizable | (frameView.isFlipped ? NSViewMaxYMargin : NSViewMinYMargin);
    if (!FIFlag(@"hideNativeTabBar", YES)) FIRestoreNativeAccessories(chrome);
    FIHideNativeTabBar(window);
    // Changing toolbar style can resize an AppKit window
    // to preserve its old content size. Keep the user's outer window unchanged.
    if (!NSEqualRects(window.frame, originalFrame)) [window setFrame:originalFrame display:NO];
    [window.contentView.superview layoutSubtreeIfNeeded];
    NSRect tabFrame = [chrome.strip convertRect:chrome.strip.bounds toView:nil];
    FICenterTrafficLights(window,chrome,tabFrame);
    NSButton *close=[window standardWindowButton:NSWindowCloseButton];
    NSView *buttonParent=close.superview;
    if (chrome.trafficBackdrop) chrome.trafficBackdrop.hidden=NO;
    if (!buttonParent && chrome.trafficContainer) {
        chrome.trafficContainer.clipsToBounds=chrome.trafficContainerClipping;
        chrome.trafficContainer=nil;
    }
    if (buttonParent) {
        if (chrome.trafficContainer!=buttonParent) {
            if (chrome.trafficContainer) chrome.trafficContainer.clipsToBounds=chrome.trafficContainerClipping;
            chrome.trafficContainer=buttonParent;
            chrome.trafficContainerClipping=buttonParent.clipsToBounds;
        }
        buttonParent.clipsToBounds=NO;
        if (!chrome.trafficBackdrop) chrome.trafficBackdrop=[[FinderiumTrafficBackdrop alloc] initWithFrame:NSZeroRect];
        NSView *firstButton=close;
        for (NSView *child in buttonParent.subviews)
            if (child==close || child==[window standardWindowButton:NSWindowMiniaturizeButton] ||
                child==[window standardWindowButton:NSWindowZoomButton]) { firstButton=child; break; }
        if (chrome.trafficBackdrop.superview!=buttonParent)
            [buttonParent addSubview:chrome.trafficBackdrop positioned:NSWindowBelow relativeTo:firstButton];
        NSRect traffic=NSMakeRect(0,NSMinY(tabFrame),NSMinX(tabFrame),NSHeight(tabFrame));
        chrome.trafficBackdrop.frame=[buttonParent convertRect:traffic fromView:nil];
        chrome.trafficBackdrop.autoresizingMask=buttonParent.isFlipped ? NSViewMaxYMargin : NSViewMinYMargin;
        chrome.trafficBackdrop.needsLayout=YES;
        chrome.trafficBackdrop.needsDisplay=YES;
    }
    NSView *view=FINativeToolbarView(window);
    if (view) {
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
        chrome.toolbarBackdrop.frame = FIHeaderContentBounds(window,view,panel);
        chrome.toolbarBackdrop.hidden = NSIsEmptyRect(panel);
    }
    [window.contentView.superview layoutSubtreeIfNeeded];
    chrome.toolbarBackdrop.needsDisplay=YES;
    FIApplyWindowDesign(window);
    // The contour must sit above material backgrounds, rather than underneath
    // AppKit's opaque sidebar/toolbar surfaces. It never receives mouse events.
    NSRect column=FIHeaderContentBounds(window,frameView,frameView.bounds);
    column=[frameView convertRect:column toView:nil];
    CGFloat sidebarEdge=NSMinX(column), radius=FIGeometry().tabBarHeight;
    if (sidebarEdge>NSMinX(header)+1 && sidebarSplit) {
        if (!chrome.sidebarContour) chrome.sidebarContour=[[FinderiumSidebarContour alloc] initWithFrame:NSZeroRect];
        NSRect contour=NSMakeRect(sidebarEdge-radius,0,radius+14,NSMinY(tabFrame));
        chrome.sidebarContour.frame=[frameView convertRect:contour fromView:nil];
        [frameView addSubview:chrome.sidebarContour positioned:NSWindowAbove relativeTo:nil];
        chrome.sidebarContour.needsDisplay=YES;
    } else {
        [chrome.sidebarContour removeFromSuperview];
    }
    if (!NSEqualRects(window.frame,originalFrame)) [window setFrame:originalFrame display:NO];
    [window.contentView.superview layoutSubtreeIfNeeded];
    FIApplyToolbarTopInset(window);
    FIPositionFolderTitle(window);
    FIApplyNativeToolbarIconScale(window);
    [chrome.strip refresh];
    FIUpdateDualToolbarPresentation();
    [FIPendingTabChromeWindows() removeObject:window];
    chrome.updating = NO;
    // Native titlebar layout is deferred when an accessory's height changes.
    // Complete that pass before aligning the standard window buttons.
    __weak NSWindow *geometryWindow=window;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *live=geometryWindow;
        if (!live) return;
        FinderiumWindowChrome *current=[FIWindowChromes() objectForKey:live];
        if (!current.attached || !FIFlag(@"tabsEnabled",YES)) return;
        NSRect tabs=[current.strip convertRect:current.strip.bounds toView:nil];
        FICenterTrafficLights(live,current,tabs);
    });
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
            FIReopenClosedTab(window);
            return nil;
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



static const void *FIPresentedWindowKey=&FIPresentedWindowKey;
static const void *FIPendingPresentationKey=&FIPendingPresentationKey;

void FIHandleWindowPresentation(NSWindow *window) {
    if (FIIsDiskImageWindow(window)) { FIPrepareDiskImageWindow(window); return; }
    // Do not merge a not-yet-resolved destination into a regular browser.
    if (!FIWindowFolderURL(window)) return;
    if (!FIIsFolderWindow(window) || [FinderiumDualMode isBorrowedWindow:window]) return;
    if (objc_getAssociatedObject(window,FIPresentedWindowKey)) return;
    objc_setAssociatedObject(window,FIPresentedWindowKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!FIFlag(@"tabsEnabled",YES) || !FIFlag(@"singleWindowEnabled",NO) ||
        !window.isVisible || window.attachedSheet || window.tabGroup.windows.count>1) return;
    for (NSWindow *host in NSApp.orderedWindows) {
        if (host==window || !FIIsFolderWindow(host) || !host.isVisible || host.isMiniaturized ||
            host.attachedSheet || [FinderiumDualMode isBorrowedWindow:host] ||
            (host.tabGroup.selectedWindow && host.tabGroup.selectedWindow!=host)) continue;
        // Only resolved regular folders reach this point. Mounted images remain
        // standalone, even if they received early chrome before URL resolution.
        [host addTabbedWindow:window ordered:NSWindowAbove];
        host.tabGroup.selectedWindow=window;
        [window makeKeyAndOrderFront:nil];
        return;
    }
}

static void FIQueueWindowPresentation(NSWindow *window) {
    if (!FIIsFolderWindow(window) || objc_getAssociatedObject(window,FIPendingPresentationKey)) return;
    objc_setAssociatedObject(window,FIPendingPresentationKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak NSWindow *weakWindow=window;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *live=weakWindow;
        if (!live) return;
        // Keep the guard during grouping: makeKeyAndOrderFront can call orderFront.
        FIHandleWindowPresentation(live);
        FIHandleChromeWindowEvent(live);
        objc_setAssociatedObject(live,FIPendingPresentationKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    });
}

@implementation NSWindow (Finderium)

- (void)fi_orderFront:(id)sender {
    if ([FinderiumDualMode redirectPresentationForBorrowedWindow:self]) return;
    NSValue *imageSize=FIFlag(@"serviceEnabled",YES) ? FIPrepareDiskImageWindow(self) : nil;
    [self fi_orderFront:sender];
    FIFinishDiskImagePresentation(self,imageSize);
    FIQueueWindowPresentation(self);
}

- (void)fi_makeKeyAndOrderFront:(id)sender {
    if ([FinderiumDualMode redirectPresentationForBorrowedWindow:self]) return;
    NSValue *imageSize=FIFlag(@"serviceEnabled",YES) ? FIPrepareDiskImageWindow(self) : nil;
    [self fi_makeKeyAndOrderFront:sender];
    FIFinishDiskImagePresentation(self,imageSize);
    FIQueueWindowPresentation(self);
}

@end

static void FIWriteServiceStatus(void) {
    static NSString *lastStatus;
    NSWindow *window = FIActiveFolderWindow();
    NSString *status = [NSString stringWithFormat:@"pid=%d version=%s build=%s service=%d cut=%lu tabs=%lu dual=%d\nlayout: %@\ndualLayout: %@\n",
        getpid(), FINDERIUM_RELEASE_VERSION, FINDERIUM_RELEASE_BUILD, FIFlag(@"serviceEnabled", YES), (unsigned long)FICutItemCount(),
        (unsigned long)(window ? FITabWindows(window).count : 0),
        window ? [FinderiumDualMode isDualForWindow:window] : NO,
        window ? FIWindowLayoutReport(window) : @"no folder window",
        window ? [FinderiumDualMode layoutReportForWindow:window] : @"single"];
    // Acknowledgements depend on the contents and process launch date, not a
    // continuously changing mtime. Do not create/rename a file every second.
    if ([lastStatus isEqualToString:status] && [NSFileManager.defaultManager fileExistsAtPath:FIStatusPath]) return;
    if ([status writeToFile:FIStatusPath atomically:YES encoding:NSUTF8StringEncoding error:NULL]) lastStatus = status;
}

void FIApplyPreferences(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
    FIApplyFinderIconPreference();
    if (!FIFlag(@"serviceEnabled", YES)) FIRestoreAllToolbarIcons();
    if (!FIFlag(@"dualModeEnabled", YES) || !FIFlag(@"tabsEnabled", YES)) [FinderiumDualMode restoreAll];
    if (!FIFlag(@"cutPasteEnabled", YES)) FIClearCutIntent();
    for (NSWindow *window in NSApp.windows) {
        if (FIFlag(@"serviceEnabled",YES) && FIIsDiskImageWindow(window))
            FIFinishDiskImagePresentation(window,FIPrepareDiskImageWindow(window));
        else FIAttachTabStrip(window);
    }
    FIWriteServiceStatus();
}

#pragma mark - Install

static void FIInstall(void) {
    FIObserveDiskImageMounts();
    NSInteger pid = getpid();
    NSLog(@"[Finderium] injected into Finder pid=%ld", (long)pid);

    for (NSWindow *window in NSApp.windows)
        if (FIIsFolderWindow(window)) objc_setAssociatedObject(window,FIPresentedWindowKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    FISwizzle([NSWindow class], @selector(orderFront:), @selector(fi_orderFront:));
    FISwizzle([NSWindow class], @selector(makeKeyAndOrderFront:), @selector(fi_makeKeyAndOrderFront:));

    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                          handler:^NSEvent *(NSEvent *event) {
        return FIHandleKeyEvent(event, event.window ?: FIActiveFolderWindow());
    }];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    // Scrolling can expose new file rows without changing the folder URL.
    // Coalesce these events through the tab poller rather than rebuilding the
    // window on every scroll event. Ignore the tab strip's own scroll view.
    [center addObserverForName:NSViewBoundsDidChangeNotification object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            if (![note.object isKindOfClass:NSClipView.class]) return;
            NSView *view = note.object;
            NSWindow *window = view.window;
            if (!window.isVisible || !FIFlag(@"tabsEnabled",YES)) return;
            // Our own layout changes clip bounds too. Feeding those back into
            // the poller keeps rebuilding the same window after each new tab.
            FinderiumWindowChrome *chrome=[FIWindowChromes() objectForKey:window];
            static char boundsKey;
            NSValue *previous=objc_getAssociatedObject(view,&boundsKey);
            NSRect bounds=view.bounds;
            objc_setAssociatedObject(view,&boundsKey,[NSValue valueWithRect:bounds],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (chrome.updating || (previous && NSEqualPoints(previous.rectValue.origin,bounds.origin))) return;
            NSView *root = [FinderiumDualMode browserRootForWindow:window];
            if ([view isDescendantOf:root]) [FIWindowTabStrip(window) invalidateContent];
        }];
    [center addObserverForName:NSTableViewSelectionDidChangeNotification object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:NSTableView.class]) FIRefreshTableSelection(note.object);
        }];
    [center addObserverForName:NSSplitViewDidResizeSubviewsNotification object:nil
        queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:NSView.class]) FIHandleChromeWindowEvent(((NSView *)note.object).window);
        }];
    for (NSNotificationName name in @[NSWindowDidResizeNotification, NSWindowDidBecomeKeyNotification,
                                     NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification]) {
        [center addObserverForName:name object:nil queue:[NSOperationQueue mainQueue]
                       usingBlock:^(NSNotification *note) { FIHandleChromeWindowEvent(note.object); }];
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
        FIRememberClosedTab(window);
        [FinderiumDualMode restoreForClosingWindow:window];
    }];
    [center addObserverForName:NSApplicationWillTerminateNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        FIUpdateFinderApplicationIcon(nil,NO);
        [FinderiumDualMode restoreAll];
    }];
    [center addObserverForName:NSApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        for (NSWindow *window in NSApp.windows) FIHandleChromeWindowEvent(window);
    }];

    FIApplyPreferences();
    NSTimer *heartbeat = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        FIWriteServiceStatus();
    }];
    heartbeat.tolerance = 0.2;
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
