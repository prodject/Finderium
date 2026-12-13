// Historical visual renderer from 5327fd10e9faf292c41ed1f7fd1564d0ad01338a.
// Scoped behind alternativeAppearanceEnabled; only its own retained state is restored.
#import "FinderiumTweak.h"
#import "FinderiumAlternativeDesign.h"
#import <objc/runtime.h>
#import <CoreImage/CoreImage.h>
BOOL FIAlternativeAppearance(void) { return FIFlag(@"alternativeAppearanceEnabled",NO); }
// Palettes introduced after the historical revision use the closest original style.
static NSString *FIAlternativeTheme(NSString *theme) {
    if (FIPaletteHasRole(theme,@"Primary text")) return theme;
    NSDictionary *aliases=@{@"classicLight":@"pearl",@"classicLightRU":@"pearl",@"midnightBlue":@"obsidian",
        @"charcoalDarkRU":@"obsidian",@"colorRibbon":@"candy",@"floatingGlass":@"glacier",
        @"sideTabs":@"pearl",@"minimalList":@"mist",@"stackedTabs":@"candy"};
    return aliases[theme] ?: theme;
}
BOOL FIAlternativeDesignDark(NSString *theme) {
    theme=FIAlternativeTheme(theme);
    if ([theme isEqual:@"chromium"]) return YES;
    return [@[@"obsidian", @"aurora", @"twilight", @"spectrum", @"glacier"] containsObject:theme];
}
NSColor *FIAlternativeDesignAccent(NSString *theme, NSUInteger index) {
    if (FIPaletteHasRole(theme,@"Accent")) return FIPaletteColor(theme,@"Accent");
    theme=FIAlternativeTheme(theme);
    if ([theme isEqualToString:@"candy"] || [theme isEqualToString:@"spectrum"])
        return [NSColor colorWithCalibratedHue:fmod(0.60 + index * 0.19, 1.0) saturation:0.65 brightness:0.95 alpha:1];
    if ([theme isEqualToString:@"aurora"] || [theme isEqualToString:@"twilight"])
        return [NSColor colorWithCalibratedRed:0.55 green:0.27 blue:0.95 alpha:1];
    return [NSColor colorWithCalibratedRed:0.25 green:0.62 blue:1 alpha:1];
}

static NSColor *FIThemeColor(CGFloat r, CGFloat g, CGFloat b) {
    return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:1];
}
static NSArray<NSColor *> *FIThemePalette(NSString *theme) {
    if (FIPaletteHasRole(theme,@"Sidebar bottom"))
        return @[FIPaletteColor(theme,@"Toolbar"),FIPaletteColor(theme,@"Active tab"),FIPaletteColor(theme,@"Sidebar bottom")];
    theme=FIAlternativeTheme(theme);
    if ([theme isEqual:@"chromium"]) return @[FIPaletteColor(theme,@"Toolbar"),FIPaletteColor(theme,@"Active tab"),FIPaletteColor(theme,@"Sidebar")];
    if ([theme isEqual:@"obsidian"]) return @[FIThemeColor(.035,.05,.09), FIThemeColor(.12,.15,.23), FIThemeColor(.025,.035,.065)];
    if ([theme isEqual:@"candy"]) return @[FIThemeColor(.98,.75,.91), FIThemeColor(.78,.76,1), FIThemeColor(.64,.91,.96)];
    if ([theme isEqual:@"mist"]) return @[FIThemeColor(.88,.92,.97), FIThemeColor(.98,.99,1), FIThemeColor(.79,.85,.92)];
    if ([theme isEqual:@"pearl"]) return @[FIThemeColor(.91,.87,.96), FIThemeColor(1,.98,.95), FIThemeColor(.85,.87,.94)];
    if ([theme isEqual:@"aurora"]) return @[FIThemeColor(.64,.15,.81), FIThemeColor(.17,.22,.67), FIThemeColor(.20,.50,.96)];
    if ([theme isEqual:@"twilight"]) return @[FIThemeColor(.27,.17,.43), FIThemeColor(.14,.14,.32), FIThemeColor(.29,.25,.53)];
    if ([theme isEqual:@"spectrum"]) return @[FIThemeColor(.44,.22,.59), FIThemeColor(.17,.24,.40), FIThemeColor(.16,.43,.65)];
    return @[FIThemeColor(.43,.58,.96), FIThemeColor(.18,.46,.74), FIThemeColor(.40,.73,1)];
}

@interface FinderiumAlternativeDesignTint : NSView
@property (nonatomic, copy) NSString *theme;
@property (nonatomic) BOOL sidebar;
@end
@implementation FinderiumAlternativeDesignTint
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    BOOL contrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    BOOL luminous = [@[@"aurora", @"glacier"] containsObject:self.theme];
    BOOL transparent=FITransparentBackground() && !contrast;
    BOOL glass=FIFlag(@"liquidGlassEnabled",NO) && !reduce && !contrast;
    CGFloat opacity=transparent ? FIBackgroundOpacity() : glass ? (luminous ? .42 : .60) : 1;
    if (FIPaletteHasRole(self.theme,@"Primary text") && !self.sidebar) {
        [[FIPaletteColor(self.theme,@"Content") colorWithAlphaComponent:opacity] setFill];
        NSRectFill(self.bounds); return;
    }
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
            [NSColor.whiteColor colorWithAlphaComponent:(luminous ? .17 : .10)*(transparent ? opacity : 1)]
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
@interface FinderiumAlternativeDesignSurface : NSView
@property (nonatomic, strong) FinderiumAlternativeDesignTint *tint;
@property (nonatomic, copy) NSString *theme;
@property (nonatomic) BOOL sidebar;
@end
@implementation FinderiumAlternativeDesignSurface
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = YES;
        _tint = [[FinderiumAlternativeDesignTint alloc] initWithFrame:self.bounds];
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
@interface FinderiumAlternativeDesignRim : NSView
@property (nonatomic, copy) NSString *theme;
@end
@implementation FinderiumAlternativeDesignRim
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

@interface FinderiumAlternativeWindowGlass : NSGlassEffectView
@end
@implementation FinderiumAlternativeWindowGlass
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
@end

@interface FinderiumAlternativeFileSeparator : NSView
@end
@implementation FinderiumAlternativeFileSeparator
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
    NSString *theme=FIDesign(@"finderDesign");
    if (FIPaletteHasRole(theme,@"Separator") && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
        [FIPaletteColor(theme,@"Separator") setFill]; NSRectFill(self.bounds); return;
    }
    CGFloat opacity = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast ? .40 : dark ? .16 : .13;
    [[(dark ? NSColor.whiteColor : NSColor.blackColor) colorWithAlphaComponent:opacity] setFill];
    NSRectFill(self.bounds);
}
@end

// A uniform tint only; never reuse the central gradient/glass over a sidebar.
@interface FinderiumSidebarTint : NSView
@property (nonatomic, copy) NSString *theme;
@end
@implementation FinderiumSidebarTint
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    CGFloat alpha=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast ? 0 : .35;
    if (FIPaletteHasRole(self.theme,@"Sidebar bottom")) {
        NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[FIPaletteColor(self.theme,@"Sidebar") colorWithAlphaComponent:alpha]
            endingColor:[FIPaletteColor(self.theme,@"Sidebar bottom") colorWithAlphaComponent:alpha]];
        [gradient drawInRect:self.bounds angle:self.isFlipped ? 90 : -90]; return;
    }
    NSArray<NSColor *> *palette=FIThemePalette(self.theme);
    NSColor *color=[palette[0] blendedColorWithFraction:.25 ofColor:palette[1]];
    [[color colorWithAlphaComponent:alpha] setFill];
    NSRectFill(self.bounds);
}
@end

@interface FinderiumAlternativeDesignState : NSObject
@property (nonatomic, strong) NSAppearance *appearance;
@property (nonatomic, strong) NSMapTable<NSTableRowView *, FinderiumAlternativeFileSeparator *> *separators;
@property (nonatomic) BOOL opaque;
@property (nonatomic, strong) NSColor *windowBackground;
@property (nonatomic, strong) NSGlassEffectView *glass;
@property (nonatomic, strong) NSMapTable<NSVisualEffectView *, id> *materials;
@property (nonatomic, strong) NSMapTable<NSView *, FinderiumAlternativeDesignSurface *> *surfaces;
@property (nonatomic, strong) NSMapTable<NSView *, FinderiumSidebarTint *> *sidebarTints;
@property (nonatomic, strong) FinderiumAlternativeDesignRim *rim;
@property (nonatomic, strong) NSMapTable<NSView *, NSDictionary *> *backgrounds;
@end
@implementation FinderiumAlternativeDesignState
@end

static NSSet<NSView *> *FIAlternativeSidebarRoots(NSWindow *window) {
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

static BOOL FIAlternativeContainsFileView(NSView *document) {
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

void FIApplyAlternativeWindowDesign(NSWindow *window, BOOL enabled) {
    static char stateKey;
    FinderiumAlternativeDesignState *state = objc_getAssociatedObject(window, &stateKey);
    NSString *theme = FIAlternativeTheme(FIDesign(@"finderDesign"));
    if (!enabled || !FIFlag(@"serviceEnabled", YES)) {
        if (state) {
            window.appearance = state.appearance;
            window.opaque = state.opaque;
            window.backgroundColor = state.windowBackground;
            [state.glass removeFromSuperview];
            for (NSView *tint in state.sidebarTints.objectEnumerator) [tint removeFromSuperview];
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
            for (FinderiumAlternativeDesignSurface *surface in state.surfaces.objectEnumerator) [surface removeFromSuperview];
            [state.rim removeFromSuperview];
            objc_setAssociatedObject(window, &stateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!state) {
        state = [FinderiumAlternativeDesignState new];
        state.appearance = window.appearance;
        state.opaque = window.opaque;
        state.windowBackground = window.backgroundColor;
        state.materials = [NSMapTable weakToStrongObjectsMapTable];
        state.glass = [[FinderiumAlternativeWindowGlass alloc] initWithFrame:NSZeroRect];
        state.glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        state.glass.wantsLayer = YES;
        state.glass.layer.zPosition = -1000;
        state.glass.layer.masksToBounds = YES;
        state.glass.cornerRadius = 19;
        state.surfaces = [NSMapTable weakToStrongObjectsMapTable];
        state.sidebarTints = [NSMapTable weakToStrongObjectsMapTable];
        state.backgrounds = [NSMapTable weakToStrongObjectsMapTable];
        state.separators = [NSMapTable weakToStrongObjectsMapTable];
        state.rim = [[FinderiumAlternativeDesignRim alloc] initWithFrame:NSZeroRect];
        state.rim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        objc_setAssociatedObject(window, &stateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSAppearance *appearance = [NSAppearance appearanceNamed:FIAlternativeDesignDark(theme) ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    if (window.appearance != appearance) window.appearance = appearance;
    NSView *root = window.contentView.superview;
    if (!root) return;
    BOOL effectsAllowed=!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency &&
        !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast &&
        !(window.styleMask & NSWindowStyleMaskFullScreen);
    BOOL glassEnabled=FIFlag(@"liquidGlassEnabled",NO) && effectsAllowed;
    BOOL transparent=FITransparentBackground() && effectsAllowed;
    BOOL translucent=glassEnabled || transparent;
    window.opaque = translucent ? NO : state.opaque;
    // The native sidebar must retain a native base, never a central palette fill.
    __block NSColor *nativeBase;
    [appearance performAsCurrentDrawingAppearance:^{
        NSColor *rgb=[NSColor.windowBackgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        nativeBase=[NSColor colorWithSRGBRed:rgb.redComponent green:rgb.greenComponent blue:rgb.blueComponent alpha:1];
    }];
    window.backgroundColor = translucent ? NSColor.clearColor : nativeBase;
    if (glassEnabled) {
        state.glass.style = transparent ? NSGlassEffectViewStyleClear : NSGlassEffectViewStyleRegular;
        state.glass.alphaValue=transparent ? FIBackgroundOpacity() : 1;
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
    NSSet<NSView *> *sidebarRoots = FIAlternativeSidebarRoots(window);
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:root];
    while (views.count) {
        NSView *view = views.lastObject;
        [views removeLastObject];
        if ([view isKindOfClass:FinderiumAlternativeDesignSurface.class] || [view isKindOfClass:FinderiumAlternativeDesignRim.class] ||
            [view isKindOfClass:FinderiumAlternativeWindowGlass.class]) continue;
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
                if (![child isKindOfClass:FinderiumAlternativeDesignSurface.class]) { leafBackground = NO; break; }
            material.maskImage = translucent && leafBackground ? emptyMaterialMask : (original == NSNull.null ? nil : original);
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
                    FinderiumAlternativeFileSeparator *line = [state.separators objectForKey:row];
                    BOOL needsLine = index >= 0 && index < table.numberOfRows - 1 && !row.isGroupRowStyle &&
                        table.style != NSTableViewStyleSourceList;
                    if (!line && needsLine) {
                        line = [[FinderiumAlternativeFileSeparator alloc] initWithFrame:NSZeroRect];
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
                if (FIAlternativeContainsFileView(document)) {
                    if (!saved) [state.backgrounds setObject:@{@"draws":@(scroll.drawsBackground)} forKey:view];
                    if (![state.backgrounds objectForKey:scroll.contentView])
                        [state.backgrounds setObject:@{@"draws":@(scroll.contentView.drawsBackground)} forKey:scroll.contentView];
                    scroll.drawsBackground = NO;
                    scroll.contentView.drawsBackground = NO;
                }
            }
        }
        NSString *name = NSStringFromClass(view.class);
        BOOL header = [name containsString:@"NSTitlebarView"] || [name containsString:@"NSToolbarView"];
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
    for (NSView *owner in state.sidebarTints.keyEnumerator.allObjects) {
        if (![[targets objectForKey:owner] boolValue]) {
            [[state.sidebarTints objectForKey:owner] removeFromSuperview];
            [state.sidebarTints removeObjectForKey:owner];
        }
    }
    CGFloat sidebarEdge = 0;
    NSRect rootWorld=[root convertRect:root.bounds toView:nil];
    CGFloat sidebarRight=NSMaxX(rootWorld);
    for (NSView *owner in targets) {
        if (![[targets objectForKey:owner] boolValue] || owner.isHiddenOrHasHiddenAncestor) continue;
        NSRect rect = [owner convertRect:owner.bounds toView:nil];
        if (NSMinX(rect) <= NSMinX(window.contentLayoutRect) + 1)
            sidebarEdge = MAX(sidebarEdge, NSMaxX(rect));
        else if (NSMinX(rect)>NSMidX(rootWorld)) sidebarRight=MIN(sidebarRight,NSMinX(rect));
    }
    NSRect paintRegion=rootWorld;
    paintRegion.origin.x=MAX(NSMinX(rootWorld),sidebarEdge);
    paintRegion.size.width=MAX(0,sidebarRight-NSMinX(paintRegion));
    if (glassEnabled) {
        state.glass.frame=[root convertRect:paintRegion fromView:nil];
        state.glass.cornerRadius=0;
    }
    CGFloat tabBottom = NSMaxY(root.bounds);
    FinderiumTabStrip *strip=FIWindowTabStrip(window);
    if (strip) tabBottom=NSMinY([strip convertRect:strip.bounds toView:nil]);
    for (NSView *owner in targets) {
        // Sidebar tint is separate, uniform and clipped to the native region.
        // Native materials, rows and safe-area insets remain untouched.
        if ([[targets objectForKey:owner] boolValue]) {
            [[state.surfaces objectForKey:owner] removeFromSuperview];
            [state.surfaces removeObjectForKey:owner];
            NSView *host=owner;
            FinderiumSidebarTint *tint=[state.sidebarTints objectForKey:owner];
            if (!tint) {
                tint=[[FinderiumSidebarTint alloc] initWithFrame:NSZeroRect];
                tint.wantsLayer=YES;
                tint.layer.masksToBounds=YES;
                // Color blending keeps black/white native text at its original
                // luminance while tinting even opaque sidebar backgrounds.
                tint.layer.compositingFilter=[CIFilter filterWithName:@"CIColorBlendMode"];
                tint.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
                [state.sidebarTints setObject:tint forKey:owner];
            }
            if (tint.superview!=host) [tint removeFromSuperview];
            if (host.subviews.lastObject!=tint)
                [host addSubview:tint positioned:NSWindowAbove relativeTo:nil];
            tint.frame=NSIntersectionRect(host.bounds,[host convertRect:owner.bounds fromView:owner]);
            tint.theme=theme;
            tint.needsDisplay=YES;
            continue;
        }
        FinderiumAlternativeDesignSurface *surface = [state.surfaces objectForKey:owner];
        if (!surface) {
            surface = [[FinderiumAlternativeDesignSurface alloc] initWithFrame:owner.bounds];
            surface.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [owner addSubview:surface positioned:NSWindowBelow relativeTo:nil];
            [state.surfaces setObject:surface forKey:owner];
        }
        // Every central fill, including header fills, stops at native sidebars.
        NSRect panel = owner.bounds;
        NSString *ownerClass = NSStringFromClass(owner.class);
        BOOL titlebar=[ownerClass containsString:@"NSTitlebarView"];
        if (titlebar) {
            CGFloat bottom = [owner convertPoint:NSMakePoint(0,tabBottom) fromView:nil].y;
            if (!owner.isFlipped) {
                CGFloat top = NSMaxY(panel);
                panel.origin.y = MIN(top, MAX(NSMinY(panel), bottom));
                panel.size.height = MAX(0, top - NSMinY(panel));
            } else {
                panel.size.height = MAX(0, MIN(NSHeight(panel), bottom - NSMinY(panel)));
            }
        }
        NSRect world=[owner convertRect:panel toView:nil];
        // Header materials span the whole window, just as in the stable native
        // layout. Only file-area surfaces are clipped at the sidebar boundary.
        if (owner==window.contentView || [owner isDescendantOf:window.contentView])
            world=NSIntersectionRect(world,paintRegion);
        panel=NSIsEmptyRect(world) ? NSZeroRect : [owner convertRect:world fromView:nil];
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
    state.rim.hidden = (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
    state.rim.theme = theme;
    state.rim.needsDisplay = YES;
}


void FIDrawAlternativeTab(NSView *view, NSString *theme, BOOL selected, BOOL hovered, BOOL paired, NSBezierPath *outline, NSUInteger index) {
    theme=FIAlternativeTheme(theme);
    BOOL detailed=FIPaletteHasRole(theme,@"Inactive tab");
    BOOL dark = [[view.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSColor *base = dark ? [NSColor colorWithWhite:selected ? 0.19 : 0.13 alpha:selected ? 0.92 : 0.65]
        : [NSColor colorWithWhite:1 alpha:selected ? 0.96 : 0.50];
    BOOL custom = ![theme isEqualToString:@"chromium"];
    NSColor *accent = FIAlternativeDesignAccent(theme, index);
    BOOL luminous = [@[@"aurora", @"glacier", @"spectrum"] containsObject:theme];
    if (custom) {
        dark = FIAlternativeDesignDark(theme);
        base = dark ? [NSColor colorWithWhite:0.08 alpha:selected ? 0.78 : 0.45]
                    : [NSColor colorWithWhite:1 alpha:selected ? 0.92 : 0.40];
        if (luminous || [theme isEqualToString:@"candy"])
            base = [base blendedColorWithFraction:selected ? 0.40 : 0.17 ofColor:accent];
        if (luminous && FIFlag(@"liquidGlassEnabled",NO))
            base = [base colorWithAlphaComponent:selected ? .65 : .35];
        if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency ||
            NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast)
            base = [base colorWithAlphaComponent:1];
    }
    if (detailed) base=FIPaletteColor(theme,selected ? @"Active tab" : @"Inactive tab");
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:selected ? 0.23 : 0.10];
    shadow.shadowBlurRadius = selected ? 5 : 2;
    shadow.shadowOffset = NSMakeSize(0,-1);
    if (custom && luminous && selected) {
        shadow.shadowColor = [accent colorWithAlphaComponent:0.8];
        shadow.shadowBlurRadius = 9;
        shadow.shadowOffset = NSZeroSize;
    }
    [shadow set];
    [base setFill];
    [outline fill];
    [NSGraphicsContext restoreGraphicsState];
    NSGradient *sheen = [[NSGradient alloc] initWithStartingColor:
        [NSColor.whiteColor colorWithAlphaComponent:dark ? 0.015 : 0.03]
        endingColor:[NSColor.whiteColor colorWithAlphaComponent:selected ? 0.15 : hovered ? 0.13 : 0.065]];
    if (!detailed) [sheen drawInBezierPath:outline angle:90];
    [(dark ? [NSColor.whiteColor colorWithAlphaComponent:selected ? 0.30 : 0.14]
        : [NSColor.blackColor colorWithAlphaComponent:selected ? 0.19 : 0.10]) setStroke];
    if (detailed) [FIPaletteColor(theme,@"Separator") setStroke];
    outline.lineWidth = 0.5;
    [outline stroke]; // Open bottom joins the active tab to the control surface.
    if (custom && (luminous || [theme isEqualToString:@"spectrum"])) {
        [[accent colorWithAlphaComponent:selected ? 0.95 : 0.38] setStroke];
        outline.lineWidth = selected ? 1.2 : 0.6;
        [outline stroke];
    }
    if (paired) {
        [NSColor.separatorColor setStroke];
        NSBezierPath *separator = [NSBezierPath bezierPath];
        CGFloat middle = (NSWidth(view.bounds) - 25) / 2 + 5;
        [separator moveToPoint:NSMakePoint(middle, 8)];
        [separator lineToPoint:NSMakePoint(middle, NSHeight(view.bounds) - 9)];
        separator.lineWidth = 0.5;
        [separator stroke];
    }
}


// Modern toolbar tint shares the historical palette, with independently adjustable strength.
NSColor *FIModernToolbarTintColor(NSWindow *window, CGFloat position) {
    NSColor *base=FIChromeColor(window);
    if (!FIFlag(@"toolbarTintEnabled",NO)) return base;
    id value=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("toolbarTintPercent"),(__bridge CFStringRef)FIFinderiumPreferencesSuite));
    CGFloat amount=([value isKindOfClass:NSNumber.class] ? [value doubleValue] : 60)/100;
    amount=MIN(1,MAX(0,amount));
    NSString *theme=FIDesign(@"finderDesign");
    NSArray<NSColor *> *palette=FIThemePalette(theme);
    CGFloat x=MIN(1,MAX(0,position))*2;
    NSUInteger segment=x<1 ? 0 : 1;
    NSColor *color=[palette[segment] blendedColorWithFraction:x-segment ofColor:palette[segment+1]];
    return [base blendedColorWithFraction:amount ofColor:color];
}
void FIDrawModernToolbarTint(NSWindow *window, NSRect bounds) {
    NSGradient *gradient=[[NSGradient alloc] initWithColors:@[FIModernToolbarTintColor(window,0),
        FIModernToolbarTintColor(window,.5),FIModernToolbarTintColor(window,1)]];
    [gradient drawInRect:bounds angle:0];
}
