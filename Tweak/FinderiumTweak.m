#import "FinderiumTweak.h"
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
static NSColor *FIThemeColor(CGFloat r, CGFloat g, CGFloat b) {
    return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:1];
}
static NSArray<NSColor *> *FIThemePalette(NSString *theme) {
    if ([theme isEqual:@"obsidian"]) return @[FIThemeColor(.035,.05,.09), FIThemeColor(.12,.15,.23), FIThemeColor(.025,.035,.065)];
    if ([theme isEqual:@"candy"]) return @[FIThemeColor(.98,.75,.91), FIThemeColor(.78,.76,1), FIThemeColor(.64,.91,.96)];
    if ([theme isEqual:@"mist"]) return @[FIThemeColor(.88,.92,.97), FIThemeColor(.98,.99,1), FIThemeColor(.79,.85,.92)];
    if ([theme isEqual:@"pearl"]) return @[FIThemeColor(.91,.87,.96), FIThemeColor(1,.98,.95), FIThemeColor(.85,.87,.94)];
    if ([theme isEqual:@"aurora"]) return @[FIThemeColor(.64,.15,.81), FIThemeColor(.17,.22,.67), FIThemeColor(.20,.50,.96)];
    if ([theme isEqual:@"twilight"]) return @[FIThemeColor(.27,.17,.43), FIThemeColor(.14,.14,.32), FIThemeColor(.29,.25,.53)];
    if ([theme isEqual:@"spectrum"]) return @[FIThemeColor(.44,.22,.59), FIThemeColor(.17,.24,.40), FIThemeColor(.16,.43,.65)];
    return @[FIThemeColor(.43,.58,.96), FIThemeColor(.18,.46,.74), FIThemeColor(.40,.73,1)];
}

@interface FinderiumDesignTint : NSView
@property (nonatomic, copy) NSString *theme;
@property (nonatomic) BOOL sidebar;
@end
@implementation FinderiumDesignTint
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    BOOL contrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    BOOL luminous = [@[@"aurora", @"glacier"] containsObject:self.theme];
    CGFloat opacity = reduce ? 1 : luminous ? .42 : .60;
    if (self.sidebar) {
        [[FIThemePalette(self.theme)[1] colorWithAlphaComponent:.16] setFill];
        NSRectFill(self.bounds);
        return;
    }
    NSArray<NSColor *> *palette = FIThemePalette(self.theme);
    NSGradient *tint = [[NSGradient alloc] initWithColors:@[
        [palette[0] colorWithAlphaComponent:opacity],
        [palette[1] colorWithAlphaComponent:opacity],
        [palette[2] colorWithAlphaComponent:opacity]]];
    [tint drawInRect:self.bounds angle:self.sidebar ? -65 : 0];
    if (!reduce) {
        NSGradient *light = [[NSGradient alloc] initWithStartingColor:
            [NSColor.whiteColor colorWithAlphaComponent:luminous ? .17 : .10]
            endingColor:NSColor.clearColor];
        [light drawInRect:self.bounds angle:self.sidebar ? 0 : -90];
    }
    if (!self.sidebar) return; // No full-width highlight stripe above the sidebar.
    [[NSColor.whiteColor colorWithAlphaComponent:contrast ? .65 : .26] setStroke];
    NSBezierPath *edge = [NSBezierPath bezierPath];
    CGFloat x = NSMaxX(self.bounds) - .5;
    [edge moveToPoint:self.sidebar ? NSMakePoint(x,0) : NSMakePoint(0,NSMaxY(self.bounds)-.5)];
    [edge lineToPoint:self.sidebar ? NSMakePoint(x,NSMaxY(self.bounds)) : NSMakePoint(x,NSMaxY(self.bounds)-.5)];
    edge.lineWidth = .5;
    [edge stroke];
}
@end

// Regional tints do not add another blur compositor over the unified glass.
@interface FinderiumDesignSurface : NSView
@property (nonatomic, strong) FinderiumDesignTint *tint;
@property (nonatomic, copy) NSString *theme;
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
- (void)setTheme:(NSString *)theme {
    _theme = [theme copy];
    self.tint.theme = theme;
    self.tint.needsDisplay = YES;
}
- (void)setSidebar:(BOOL)sidebar { _sidebar = sidebar; self.tint.sidebar = sidebar; self.tint.needsDisplay = YES; }
@end

// Only the perimeter is drawn above content. Its interior is fully transparent.
@interface FinderiumDesignRim : NSView
@property (nonatomic, copy) NSString *theme;
@end
@implementation FinderiumDesignRim
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    if (![@[@"aurora", @"glacier"] containsObject:self.theme]) return;
    BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    NSBezierPath *rim = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1) xRadius:19 yRadius:19];
    [NSGraphicsContext saveGraphicsState];
    [rim addClip];
    NSArray *colors = [self.theme isEqual:@"aurora"] ?
        @[FIThemeColor(1,.24,.92), FIThemeColor(.35,.72,1), FIThemeColor(.65,.35,1)] :
        @[FIThemeColor(.63,.77,1), FIThemeColor(.47,.89,1), NSColor.whiteColor];
    NSGradient *glow = [[NSGradient alloc] initWithColors:colors];
    // Broad soft inner halo, followed by a crisp specular edge.
    if (!reduce) {
        for (NSInteger i = 9; i > 0; i--) {
            [[colors[0] colorWithAlphaComponent:.018] setStroke];
            rim.lineWidth = i * 2;
            [rim stroke];
        }
    }
    [NSGraphicsContext saveGraphicsState];
    rim.lineWidth = 2;
    NSBezierPath *inner = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 2, 2) xRadius:18 yRadius:18];
    NSBezierPath *band = [rim copy];
    [band appendBezierPath:inner];
    band.windingRule = NSWindingRuleEvenOdd;
    [band addClip];
    [glow drawInRect:self.bounds angle:20];
    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext restoreGraphicsState];
}
@end

@interface FinderiumWindowGlass : NSGlassEffectView
@end
@implementation FinderiumWindowGlass
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
@end

@interface FinderiumFileSeparator : NSView
@end
@implementation FinderiumFileSeparator
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
    CGFloat opacity = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast ? .40 : dark ? .16 : .13;
    [[(dark ? NSColor.whiteColor : NSColor.blackColor) colorWithAlphaComponent:opacity] setFill];
    NSRectFill(self.bounds);
}
@end

@interface FinderiumDesignState : NSObject
@property (nonatomic, strong) NSAppearance *appearance;
@property (nonatomic, strong) NSMapTable<NSTableRowView *, FinderiumFileSeparator *> *separators;
@property (nonatomic) BOOL opaque;
@property (nonatomic, strong) NSColor *windowBackground;
@property (nonatomic, strong) NSGlassEffectView *glass;
@property (nonatomic, strong) NSMapTable<NSVisualEffectView *, id> *materials;
@property (nonatomic, strong) NSMapTable<NSView *, FinderiumDesignSurface *> *surfaces;
@property (nonatomic, strong) FinderiumDesignRim *rim;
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

static void FIApplyWindowDesign(NSWindow *window) {
    static char stateKey;
    FinderiumDesignState *state = objc_getAssociatedObject(window, &stateKey);
    NSString *theme = FIDesign(@"finderDesign");
    if (!FIFlag(@"serviceEnabled", YES) || [theme isEqualToString:@"chromium"]) {
        if (state) {
            window.appearance = state.appearance;
            window.opaque = state.opaque;
            window.backgroundColor = state.windowBackground;
            [state.glass removeFromSuperview];
            for (NSView *separator in state.separators.objectEnumerator) [separator removeFromSuperview];
            for (NSVisualEffectView *view in state.materials) {
                id mask = [state.materials objectForKey:view];
                view.maskImage = mask == NSNull.null ? nil : mask;
            }
            for (NSView *view in state.backgrounds) {
                NSDictionary *saved = [state.backgrounds objectForKey:view];
                if ([view isKindOfClass:NSScrollView.class]) ((NSScrollView *)view).drawsBackground = [saved[@"draws"] boolValue];
                if ([view isKindOfClass:NSClipView.class]) ((NSClipView *)view).drawsBackground = [saved[@"draws"] boolValue];
                if ([view isKindOfClass:NSTableView.class]) {
                    ((NSTableView *)view).backgroundColor = saved[@"color"] == NSNull.null ? nil : saved[@"color"];
                    if (saved[@"alternating"]) ((NSTableView *)view).usesAlternatingRowBackgroundColors = [saved[@"alternating"] boolValue];
                }
                if ([view isKindOfClass:NSCollectionView.class]) ((NSCollectionView *)view).backgroundColors = saved[@"colors"] == NSNull.null ? nil : saved[@"colors"];
            }
            // Table setters can recolor their rows, so restore per-row custom
            // backgrounds only after every table has recovered its own flags.
            for (NSView *view in state.backgrounds) {
                NSDictionary *saved = [state.backgrounds objectForKey:view];
                if ([view isKindOfClass:NSTableRowView.class] && saved[@"rowColor"])
                    ((NSTableRowView *)view).backgroundColor = saved[@"rowColor"] == NSNull.null ? nil : saved[@"rowColor"];
            }
            for (FinderiumDesignSurface *surface in state.surfaces.objectEnumerator) [surface removeFromSuperview];
            [state.rim removeFromSuperview];
            objc_setAssociatedObject(window, &stateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!state) {
        state = [FinderiumDesignState new];
        state.appearance = window.appearance;
        state.opaque = window.opaque;
        state.windowBackground = window.backgroundColor;
        state.materials = [NSMapTable weakToStrongObjectsMapTable];
        state.glass = [[FinderiumWindowGlass alloc] initWithFrame:NSZeroRect];
        state.glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        state.glass.wantsLayer = YES;
        state.glass.layer.zPosition = -1000;
        state.glass.cornerRadius = 19;
        state.surfaces = [NSMapTable weakToStrongObjectsMapTable];
        state.backgrounds = [NSMapTable weakToStrongObjectsMapTable];
        state.separators = [NSMapTable weakToStrongObjectsMapTable];
        state.rim = [[FinderiumDesignRim alloc] initWithFrame:NSZeroRect];
        state.rim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        objc_setAssociatedObject(window, &stateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSAppearance *appearance = [NSAppearance appearanceNamed:FIDesignDark(theme) ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    if (window.appearance != appearance) window.appearance = appearance;
    NSView *root = window.contentView.superview;
    if (!root) return;
    BOOL glassEnabled = FIFlag(@"liquidGlassEnabled", YES) &&
        !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency &&
        !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast &&
        !(window.styleMask & NSWindowStyleMaskFullScreen);
    window.opaque = glassEnabled ? NO : state.opaque;
    window.backgroundColor = glassEnabled ? NSColor.clearColor : state.windowBackground;
    if (glassEnabled) {
        state.glass.style = FIFlag(@"clearGlassEnabled", YES) ? NSGlassEffectViewStyleClear : NSGlassEffectViewStyleRegular;
        state.glass.tintColor = [FIThemePalette(theme)[1] colorWithAlphaComponent:.12];
        if (state.glass.superview != root) {
            [state.glass removeFromSuperview];
            state.glass.frame = root.bounds;
            [root addSubview:state.glass positioned:NSWindowBelow relativeTo:nil];
        }
        state.glass.hidden = NO;
    } else {
        [state.glass removeFromSuperview];
    }
    static NSImage *emptyMaterialMask;
    if (!emptyMaterialMask) emptyMaterialMask = [[NSImage alloc] initWithSize:NSMakeSize(1,1)];
    // Find actual sidebar/header materials, including ones recreated by Finder.
    NSMapTable<NSView *, NSNumber *> *targets = [NSMapTable strongToStrongObjectsMapTable];
    if (window.contentView) [targets setObject:@NO forKey:window.contentView];
    NSSet<NSView *> *sidebarRoots = FISidebarRoots(window);
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:root];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view isKindOfClass:FinderiumDesignSurface.class] || [view isKindOfClass:FinderiumDesignRim.class] ||
            [view isKindOfClass:FinderiumWindowGlass.class]) continue;
        NSString *viewClass = NSStringFromClass(view.class);
        if ([viewClass containsString:@"QuickLook"] || [viewClass hasPrefix:@"QL"] ||
            [viewClass containsString:@"WebView"] || [viewClass containsString:@"TextView"]) continue;
        BOOL nativeSidebar = [sidebarRoots containsObject:view] ||
            ([view isKindOfClass:NSVisualEffectView.class] && ((NSVisualEffectView *)view).material == NSVisualEffectMaterialSidebar);
        if (nativeSidebar) {
            [targets setObject:@YES forKey:view];
            continue; // Only an owned tint child; never inspect/change native rows or material.
        }
        if ([view isKindOfClass:NSVisualEffectView.class]) {
            NSVisualEffectView *material = (NSVisualEffectView *)view;
            if (![state.materials objectForKey:material])
                [state.materials setObject:material.maskImage ?: NSNull.null forKey:material];
            id original = [state.materials objectForKey:material];
            // AppKit composites sidebar descendants into its material on some
            // builds. Mask only leaf backgrounds so sidebar labels stay visible.
            BOOL leafBackground = YES;
            for (NSView *child in material.subviews)
                if (![child isKindOfClass:FinderiumDesignSurface.class]) { leafBackground = NO; break; }
            material.maskImage = glassEnabled && leafBackground ? emptyMaterialMask : (original == NSNull.null ? nil : original);
        }
        // Transparent file-list backgrounds expose the material below the real
        // Finder views. Preserve every touched property for Chromium/Stop.
        if ([view isDescendantOf:window.contentView]) {
            NSDictionary *saved = [state.backgrounds objectForKey:view];
            if ([view isKindOfClass:NSTableView.class]) {
                NSTableView *table = (NSTableView *)view;
                [table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *row, NSInteger index) {
                    if (!row) return;
                    if (![state.backgrounds objectForKey:row])
                        [state.backgrounds setObject:@{@"rowColor":row.backgroundColor ?: NSNull.null} forKey:row];
                    FinderiumFileSeparator *line = [state.separators objectForKey:row];
                    BOOL needsLine = index >= 0 && index < table.numberOfRows - 1 && !row.isGroupRowStyle &&
                        table.style != NSTableViewStyleSourceList;
                    if (!line && needsLine) {
                        line = [[FinderiumFileSeparator alloc] initWithFrame:NSZeroRect];
                        [row addSubview:line];
                        [state.separators setObject:line forKey:row];
                    }
                    if (line) {
                        CGFloat pixel = 1.0 / MAX(1, window.backingScaleFactor);
                        line.frame = NSMakeRect(8, row.isFlipped ? NSHeight(row.bounds)-pixel : 0,
                            MAX(0, NSWidth(row.bounds)-16), pixel);
                        line.autoresizingMask = NSViewWidthSizable;
                        line.hidden = !needsLine || row.isSelected;
                        line.needsDisplay = YES;
                    }
                }];
                if (!saved) [state.backgrounds setObject:@{@"color":table.backgroundColor ?: NSNull.null,
                    @"alternating":@(table.usesAlternatingRowBackgroundColors)} forKey:view];
                table.backgroundColor = NSColor.clearColor;
                if (table.usesAlternatingRowBackgroundColors) table.usesAlternatingRowBackgroundColors = NO;
            } else if ([view isKindOfClass:NSTableRowView.class]) {
                // Row fill is independent of selection/drop highlighting. Do not
                // touch selected, emphasized, dragging or cell/text backgrounds.
                NSTableRowView *row = (NSTableRowView *)view;
                if (!saved) [state.backgrounds setObject:@{@"rowColor":row.backgroundColor ?: NSNull.null} forKey:view];
                if (row.backgroundColor.alphaComponent != 0) {
                    row.backgroundColor = NSColor.clearColor;
                    row.needsDisplay = YES;
                }
            } else if ([view isKindOfClass:NSCollectionView.class]) {
                NSCollectionView *collection = (NSCollectionView *)view;
                if (!saved) [state.backgrounds setObject:@{@"colors":collection.backgroundColors ?: NSNull.null} forKey:view];
                collection.backgroundColors = @[NSColor.clearColor];
            } else if ([view isKindOfClass:NSScrollView.class]) {
                NSScrollView *scroll = (NSScrollView *)view;
                NSView *document = scroll.documentView;
                if ([document isKindOfClass:NSTableView.class] || [document isKindOfClass:NSCollectionView.class]) {
                    if (!saved) [state.backgrounds setObject:@{@"draws":@(scroll.drawsBackground)} forKey:view];
                    if (![state.backgrounds objectForKey:scroll.contentView])
                        [state.backgrounds setObject:@{@"draws":@(scroll.contentView.drawsBackground)} forKey:scroll.contentView];
                    scroll.drawsBackground = NO;
                    scroll.contentView.drawsBackground = NO;
                }
            }
        }
        NSString *name = NSStringFromClass(view.class);
        BOOL header = [name containsString:@"NSTitlebarView"] || [name containsString:@"NSToolbarView"] ||
            [name isEqual:@"FinderiumToolbarBackdrop"];
        BOOL sidebar = NO;
        if ([view isKindOfClass:NSVisualEffectView.class]) {
            NSVisualEffectMaterial material = ((NSVisualEffectView *)view).material;
            sidebar = material == NSVisualEffectMaterialSidebar;
            NSRect rect = [view convertRect:view.bounds toView:nil];
            header |= (material == NSVisualEffectMaterialTitlebar || material == NSVisualEffectMaterialHeaderView) &&
                NSMinY(rect) >= NSMaxY(window.contentLayoutRect) - 1;
        }
        if (header || sidebar) [targets setObject:@(sidebar) forKey:view];
        [views addObjectsFromArray:view.subviews];
    }
    // Remove panels whose native owners disappeared or changed role.
    for (NSView *owner in state.surfaces.keyEnumerator.allObjects) {
        if (![targets objectForKey:owner]) {
            [[state.surfaces objectForKey:owner] removeFromSuperview];
            [state.surfaces removeObjectForKey:owner];
        }
    }
    CGFloat sidebarEdge = 0;
    for (NSView *owner in targets) {
        if (![[targets objectForKey:owner] boolValue] || owner.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [owner convertRect:owner.bounds toView:nil];
        if (NSMinX(rect) <= NSMinX(window.contentLayoutRect) + 1)
            sidebarEdge = MAX(sidebarEdge, NSMaxX(rect));
    }
    CGFloat tabBottom = NSMaxY(root.bounds);
    for (NSTitlebarAccessoryViewController *accessory in window.titlebarAccessoryViewControllers) {
        if ([accessory.view isKindOfClass:FinderiumTabStrip.class])
            tabBottom = NSMinY([accessory.view convertRect:accessory.view.bounds toView:nil]);
    }
    for (NSView *owner in targets) {
        FinderiumDesignSurface *surface = [state.surfaces objectForKey:owner];
        if (!surface) {
            surface = [[FinderiumDesignSurface alloc] initWithFrame:owner.bounds];
            surface.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [owner addSubview:surface positioned:NSWindowBelow relativeTo:nil];
            [state.surfaces setObject:surface forKey:owner];
        }
        // Native titlebar containers may include the whole toolbar row. Give
        // only the tab rail their full width; tools start at the sidebar edge.
        NSRect panel = owner.bounds;
        NSString *ownerClass = NSStringFromClass(owner.class);
        if ([ownerClass containsString:@"NSTitlebarView"]) {
            CGFloat bottom = [owner convertPoint:NSMakePoint(0,tabBottom) fromView:nil].y;
            if (!owner.isFlipped) {
                CGFloat top = NSMaxY(panel);
                panel.origin.y = MIN(top, MAX(NSMinY(panel), bottom));
                panel.size.height = MAX(0, top - NSMinY(panel));
            } else {
                panel.size.height = MAX(0, MIN(NSHeight(panel), bottom - NSMinY(panel)));
            }
        } else if (![[targets objectForKey:owner] boolValue] && owner != window.contentView) {
            CGFloat right = NSMaxX(panel);
            panel.origin.x = MAX(NSMinX(panel), MIN(right,
                [owner convertPoint:NSMakePoint(sidebarEdge,0) fromView:nil].x));
            panel.size.width = MAX(0, right - NSMinX(panel));
        }
        if (![[targets objectForKey:owner] boolValue]) {
            CGFloat right = NSMaxX(panel);
            panel.origin.x = MAX(NSMinX(panel), MIN(right,
                [owner convertPoint:NSMakePoint(sidebarEdge,0) fromView:nil].x));
            panel.size.width = MAX(0, right - NSMinX(panel));
        }
        surface.autoresizingMask = NSViewNotSizable;
        surface.frame = panel;
        surface.hidden = NSIsEmptyRect(panel);
        surface.alphaValue = 1;
        surface.sidebar = [[targets objectForKey:owner] boolValue];
        surface.theme = theme;
        surface.needsDisplay = YES;
    }
    if (state.rim.superview != root) {
        [state.rim removeFromSuperview];
        state.rim.frame = root.bounds;
        [root addSubview:state.rim positioned:NSWindowAbove relativeTo:nil];
    }
    state.rim.hidden = !FIFlag(@"glassGlowEnabled", YES) || (window.styleMask & NSWindowStyleMaskFullScreen);
    state.rim.theme = theme;
    state.rim.needsDisplay = YES;
}

#pragma mark - Tab strip

@interface FinderiumToolbarBackdrop : NSView
@end
@implementation FinderiumToolbarBackdrop
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSGradient *sheen = [[NSGradient alloc] initWithStartingColor:[NSColor.blackColor colorWithAlphaComponent:0.03]
        endingColor:[NSColor.whiteColor colorWithAlphaComponent:0.08]];
    [sheen drawInRect:self.bounds angle:90];
    [[NSColor.separatorColor colorWithAlphaComponent:0.65] setStroke];
    NSBezierPath *line = [NSBezierPath bezierPath];
    [line moveToPoint:NSMakePoint(0,0.5)];
    [line lineToPoint:NSMakePoint(NSWidth(self.bounds),0.5)];
    line.lineWidth = 0.5;
    [line stroke];
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
@end

/// Keep the original window configuration so disabling tabs restores Finder.
@interface FinderiumWindowChrome : NSObject
@property (nonatomic, strong) FinderiumTabStrip *strip;
@property (nonatomic, strong) NSTitlebarAccessoryViewController *accessory;
@property (nonatomic, strong) FinderiumToolbarBackdrop *toolbarBackdrop;
@property (nonatomic) NSWindowToolbarStyle originalToolbarStyle;
@property (nonatomic) NSWindowTitleVisibility originalTitleVisibility;
@property (nonatomic) NSTitlebarSeparatorStyle originalSeparatorStyle;
@property (nonatomic) CGFloat originalHeaderHeight;
@property (nonatomic, strong) NSMapTable<NSView *, NSDictionary *> *sidebarSafeAreas;
@property (nonatomic, strong) NSMapTable<NSSplitViewItem *, NSNumber *> *sidebarLayouts;
@property (nonatomic, strong) NSMapTable<NSButton *, NSNumber *> *windowButtonX;
@property (nonatomic) BOOL attached;
@property (nonatomic) BOOL updating;
@property (nonatomic, strong) NSMapTable<NSTitlebarAccessoryViewController *, NSNumber *> *nativeAccessories;
@end
@implementation FinderiumWindowChrome
@end

// Preserve the native sidebar's content position when the *window header*
// grows. Subtract only the extra inherited safe area, never move its views.
static void FIUpdateSidebarSpacing(NSWindow *window, FinderiumWindowChrome *chrome, BOOL captureNative) {
    CGFloat headerHeight = NSHeight(window.contentView.superview.bounds) - NSMaxY(window.contentLayoutRect);
    CGFloat extraHeader = captureNative ? 0 : MAX(0, headerHeight - chrome.originalHeaderHeight);
    for (NSView *sidebar in FISidebarRoots(window)) {
        NSEdgeInsets insets = sidebar.additionalSafeAreaInsets;
        CGFloat inherited = sidebar.safeAreaInsets.top - insets.top;
        NSDictionary *saved = [chrome.sidebarSafeAreas objectForKey:sidebar];
        if (!saved) {
            CGFloat nativeInherited = captureNative ? inherited : MAX(0, inherited - extraHeader);
            if (!captureNative) {
                for (NSDictionary *known in chrome.sidebarSafeAreas.objectEnumerator)
                    nativeInherited = MIN(nativeInherited, [known[@"inheritedTop"] doubleValue]);
            }
            saved = @{@"insets":[NSValue valueWithBytes:&insets objCType:@encode(NSEdgeInsets)],
                @"inheritedTop":@(nativeInherited)};
            [chrome.sidebarSafeAreas setObject:saved forKey:sidebar];
        }
        if (captureNative) continue;
        NSEdgeInsets original;
        [saved[@"insets"] getValue:&original size:sizeof(original)];
        CGFloat additional = MAX(0, inherited - [saved[@"inheritedTop"] doubleValue]);

        insets.top = original.top - additional;
        if (fabs(sidebar.additionalSafeAreaInsets.top - insets.top) > .01)
            sidebar.additionalSafeAreaInsets = insets;
    }
}

static NSMapTable<NSWindow *, FinderiumWindowChrome *> *FIWindowChromes(void) {
    static NSMapTable *windows;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ windows = [NSMapTable weakToStrongObjectsMapTable]; });
    return windows;
}

// Preference toolbars center their native item viewers even with a leading
// flexible space. Adjust only their layout center, scoped to attached Finderium
// windows. Keep AppKit responsible for item placement, overflow and hit testing.
static void FIInstallToolbarAlignment(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = NSClassFromString(@"NSToolbarView");
        SEL selector = NSSelectorFromString(@"layout:visualCenterXForCenterItems:");
        Method method = class_getInstanceMethod(cls, selector);
        if (!method || method_getNumberOfArguments(method) != 4) return;
        char result[16], first[16], second[16];
        method_getReturnType(method,result,sizeof(result));
        method_getArgumentType(method,2,first,sizeof(first));
        method_getArgumentType(method,3,second,sizeof(second));
        if (result[0] != 'd' || first[0] != '@' || second[0] != '@') return;
        IMP original = method_getImplementation(method);
        IMP replacement = imp_implementationWithBlock(^double(NSView *view, id layout, id items) {
            double center = ((double(*)(id,SEL,id,id))original)(view,selector,layout,items);
            NSWindow *window = view.window;
            if (!window) return center;
            FinderiumWindowChrome *chrome = [FIWindowChromes() objectForKey:window];
            if (!chrome.attached || !FIFlag(@"tabsEnabled",YES) || window.toolbarStyle != NSWindowToolbarStylePreference ||
                ![items isKindOfClass:NSArray.class] || ![items count]) return center;
            CGFloat width = 0;
            for (id item in items) {
                if (![item isKindOfClass:NSView.class]) return center;
                CGFloat size = NSWidth(((NSView *)item).frame);
                if (!isfinite(size) || size <= 0) return center;
                width += size;
            }
            CGFloat available = NSWidth(view.bounds);
            if (width >= available - 24) return center;
            return MAX(center, available - 12 - width / 2);
        });
        method_setImplementation(method,replacement);
    });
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
        NSUInteger back = [liveToolbar.itemIdentifiers indexOfObject:@"com.apple.finder.BACK"];
        if (back == NSNotFound) return;
        [liveToolbar insertItemWithItemIdentifier:NSToolbarFlexibleSpaceItemIdentifier atIndex:back];
        [FISpacedToolbarFamilies() addObject:liveToolbar.identifier];
        [FIOwnedToolbarSpaces() setObject:liveToolbar.items[back] forKey:liveToolbar];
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
    if (chrome.updating) return;
    if ([FinderiumDualMode isBorrowedWindow:window]) { FIApplyWindowDesign(window); return; }
    NSRect originalFrame = window.frame;
    if (!FIFlag(@"tabsEnabled", YES)) {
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
        for (NSView *sidebar in chrome.sidebarSafeAreas) {
            NSEdgeInsets original;
            [[[chrome.sidebarSafeAreas objectForKey:sidebar] objectForKey:@"insets"] getValue:&original size:sizeof(original)];
            sidebar.additionalSafeAreaInsets = original;
        }
        [chrome.sidebarSafeAreas removeAllObjects];
        chrome.attached = NO;
        [chrome.toolbarBackdrop removeFromSuperview];
        chrome.toolbarBackdrop = nil;
        FIRestoreNativeAccessories(chrome);
        if (!NSEqualRects(window.frame, originalFrame)) [window setFrame:originalFrame display:NO];
        chrome.updating = NO;
        return;
    }
    if (!chrome) {
        chrome = [FinderiumWindowChrome new];
        chrome.nativeAccessories = [NSMapTable weakToStrongObjectsMapTable];
        chrome.sidebarLayouts = [NSMapTable weakToStrongObjectsMapTable];
        chrome.sidebarSafeAreas = [NSMapTable weakToStrongObjectsMapTable];
        chrome.windowButtonX = [NSMapTable weakToStrongObjectsMapTable];
        for (NSNumber *type in @[@(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton)]) {
            NSButton *button = [window standardWindowButton:type.integerValue];
            if (button) {
                NSRect rect = [button convertRect:button.bounds toView:nil];
                [chrome.windowButtonX setObject:@(NSMinX(rect)) forKey:button];
            }
        }
        [FIWindowChromes() setObject:chrome forKey:window];
        chrome.strip = [[FinderiumTabStrip alloc] initWithHostWindow:window];
        chrome.accessory = [NSTitlebarAccessoryViewController new];
        chrome.accessory.view = chrome.strip;
        chrome.accessory.layoutAttribute = NSLayoutAttributeRight;
    }
    FIInstallToolbarAlignment();
    chrome.updating = YES;
    if (!chrome.attached) {
        [window.contentView.superview layoutSubtreeIfNeeded];
        chrome.originalHeaderHeight = NSHeight(window.contentView.superview.bounds) - NSMaxY(window.contentLayoutRect);
        FIUpdateSidebarSpacing(window, chrome, YES);
        chrome.originalToolbarStyle = window.toolbarStyle;
        chrome.originalTitleVisibility = window.titleVisibility;
        chrome.originalSeparatorStyle = window.titlebarSeparatorStyle;
        window.toolbarStyle = NSWindowToolbarStylePreference;
        window.titleVisibility = NSWindowTitleHidden;
        [window addTitlebarAccessoryViewController:chrome.accessory];
        chrome.attached = YES;
    }
    window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    // Finder may reset its window configuration after tab changes.
    if (window.toolbarStyle != NSWindowToolbarStylePreference) window.toolbarStyle = NSWindowToolbarStylePreference;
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

            }
        }
        [controllers addObjectsFromArray:controller.childViewControllers];
    }
    NSSplitView *sidebarSplit = nil;
    CGFloat sidebarEdge = 0;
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
        sidebarEdge = MAX(sidebarEdge, NSMaxX(rect));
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
    // Preference-style toolbars provide vertical breathing room, but normally
    // align traffic lights with the tools. Keep the public standard buttons in
    // the tab row, preserving their original horizontal positions.
    NSRect tabFrame = [chrome.strip convertRect:chrome.strip.bounds toView:nil];
    for (NSButton *button in chrome.windowButtonX) {
        if (!button.superview || button.isHidden) continue;
        NSPoint position = NSMakePoint([[chrome.windowButtonX objectForKey:button] doubleValue],
            NSMidY(tabFrame) - NSHeight(button.frame) / 2);
        NSPoint local = [button.superview convertPoint:position fromView:nil];
        if (!NSEqualPoints(button.frame.origin, local)) button.frameOrigin = local;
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
            CGFloat right = NSMaxX(panel);
            CGFloat left = [view convertPoint:NSMakePoint(sidebarEdge,0) fromView:nil].x;
            panel.origin.x = MAX(NSMinX(panel), MIN(right,left));
            panel.size.width = MAX(0,right - NSMinX(panel));
            chrome.toolbarBackdrop.frame = panel;
            chrome.toolbarBackdrop.hidden = NSIsEmptyRect(panel);
            break;
        }
        [headerViews addObjectsFromArray:view.subviews];
    }
    FIUpdateSidebarSpacing(window, chrome, NO);
    FIApplyWindowDesign(window);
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
    NSString *status = [NSString stringWithFormat:@"pid=%d version=1.19 service=%d cut=%lu tabs=%lu dual=%d\nlayout: %@\ndualLayout: %@\n",
        getpid(), FIFlag(@"serviceEnabled", YES), (unsigned long)FICutItemCount(),
        (unsigned long)(window ? FITabWindows(window).count : 0),
        window ? [FinderiumDualMode isDualForWindow:window] : NO,
        window ? FIWindowLayoutReport(window) : @"no folder window",
        window ? [FinderiumDualMode layoutReportForWindow:window] : @"single"];
    [status writeToFile:FIStatusPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

void FIApplyPreferences(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)FIFinderiumPreferencesSuite);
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
