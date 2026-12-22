#import "FinderiumTweak.h"
#import "FinderiumAlternativeDesign.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>

/// One continuous system titlebar material, with Chrome-shaped tabs above the
/// native Finder toolbar. Individual tabs are not separate glass buttons.
static const CGFloat FITabPreferredWidth = 210.0;
static const CGFloat FITabMinimumWidth = 112.0;
static CGFloat FITabOverlap(void) { return FIGeometry().shoulderRadius * 2; }

static NSImage *FISymbol(NSString *name, CGFloat size) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [image imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]] ?: image;
}

// Hover feedback for Finderium-owned buttons only; native Finder controls stay native.
@interface FinderiumTabActionButton : NSButton
@property (nonatomic, strong) NSTrackingArea *hoverTracking;
@property (nonatomic) BOOL hovered;
@end
@implementation FinderiumTabActionButton
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverTracking) [self removeTrackingArea:self.hoverTracking];
    self.hoverTracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:self.hoverTracking];
}
- (void)mouseEntered:(NSEvent *)event { self.hovered=YES; self.needsDisplay=YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered=NO; self.needsDisplay=YES; }
- (void)drawRect:(NSRect)dirtyRect {
    if (self.hovered || self.highlighted) {
        [[(self.contentTintColor ?: NSColor.labelColor) colorWithAlphaComponent:self.highlighted ? .16 : .09] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,2,2) xRadius:6 yRadius:6] fill];
    }
    [super drawRect:dirtyRect];
}
@end

@interface FinderiumTabBackdrop : NSView
@end
@implementation FinderiumTabBackdrop
- (void)drawRect:(NSRect)dirtyRect {
    NSString *theme=FIDesign(@"tabDesign");
    if (FIPaletteHasRole(theme,@"Inactive tab")) {
        [FIPaletteColor(theme,@"Tab strip") setFill]; NSRectFill(self.bounds); return;
    }
    if (FIAlternativeAppearance()) {
        NSRect rail=self.bounds; rail.size.height=MIN(2,NSHeight(rail));
        NSGradient *shade=[[NSGradient alloc] initWithStartingColor:[NSColor.separatorColor colorWithAlphaComponent:.22] endingColor:NSColor.clearColor];
        [shade drawInRect:rail angle:90]; return;
    }
    [FIWindowPalette(self.window, FIDesign(@"tabDesign"), @"Tab strip") setFill];
    NSRectFill(self.bounds);
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
@end

@class FinderiumTabView;
@interface FinderiumTabStrip ()
@property (nonatomic, strong) NSMutableArray<FinderiumTabView *> *tabs;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSView *tabContainer;
@property (nonatomic, strong) FinderiumTabBackdrop *backdrop;
@property (nonatomic, strong) NSButton *plusButton;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, copy) NSArray *pollState;
@property (nonatomic) BOOL contentNeedsRefresh;
@property (nonatomic, weak) NSWindow *previousSelection;
@property (nonatomic, readwrite) BOOL reordering;
@property (nonatomic) BOOL animateReorder;
- (NSArray *)windowState;
@end


@interface FinderiumTabView : NSView
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *secondLabel;
@property (nonatomic, strong) NSImageView *secondIcon;
@property (nonatomic) BOOL paired;
@property (nonatomic, strong) CAGradientLayer *fillLayer;
@property (nonatomic, strong) CAShapeLayer *fillMask;
@property (nonatomic, strong) CAShapeLayer *edgeLayer;
@property (nonatomic, strong) CAShapeLayer *markerLayer;
@property (nonatomic, strong) NSView *pairDivider;
- (void)updateAppearanceAnimated:(BOOL)animated;
- (NSBezierPath *)tabOutline;
@property (nonatomic, strong) NSButton *closeButton;
@property (nonatomic, weak) NSWindow *targetWindow;
@property (nonatomic, copy) NSURL *iconURL;
@property (nonatomic) BOOL selected;
@property (nonatomic) BOOL hovered;
@property (nonatomic, strong) NSTrackingArea *tracking;
@end

@implementation FinderiumTabView

- (instancetype)initWithWindow:(NSWindow *)window selected:(BOOL)selected {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    _targetWindow = window;
    _selected = selected;
    self.wantsLayer = YES;
    _fillLayer = [CAGradientLayer layer];
    _fillLayer.startPoint = CGPointMake(.5,1);
    _fillLayer.endPoint = CGPointMake(.5,0);
    _fillMask = [CAShapeLayer layer];
    _fillLayer.mask = _fillMask;
    [self.layer addSublayer:_fillLayer];
    _edgeLayer = [CAShapeLayer layer];
    _edgeLayer.fillColor = nil;
    _edgeLayer.lineWidth = .5;
    [self.layer addSublayer:_edgeLayer];
    _markerLayer = [CAShapeLayer layer];
    _markerLayer.lineWidth = 2;
    _markerLayer.lineCap = kCALineCapRound;
    _markerLayer.fillColor = nil;
    [self.layer addSublayer:_markerLayer];
    _pairDivider = [[NSView alloc] initWithFrame:NSZeroRect];
    _pairDivider.wantsLayer = YES;
    [self addSubview:_pairDivider];
    [self setAccessibilityElement:YES];
    [self setAccessibilityRole:NSAccessibilityRadioButtonRole];

    _iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _iconView.image = [NSWorkspace.sharedWorkspace iconForContentType:UTTypeFolder];
    _iconView.imageScaling = NSImageScaleProportionallyDown;
    [self addSubview:_iconView];

    _label = [NSTextField labelWithString:@""];
    _label.font = [NSFont systemFontOfSize:FIGeometry().tabFontSize weight:NSFontWeightMedium];
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    _label.maximumNumberOfLines = 1;
    [self addSubview:_label];

    _secondLabel = [NSTextField labelWithString:@""];
    _secondLabel.font = _label.font;
    _secondLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _secondLabel.maximumNumberOfLines = 1;
    _secondLabel.hidden = YES;
    [self addSubview:_secondLabel];
    _secondIcon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _secondIcon.image = [NSWorkspace.sharedWorkspace iconForContentType:UTTypeFolder];
    _secondIcon.hidden = YES;
    [self addSubview:_secondIcon];

    _closeButton = [FinderiumTabActionButton buttonWithImage:FISymbol(@"xmark", FIGeometry().closeSymbolSize) target:nil action:nil];
    _closeButton.bordered = NO;
    _closeButton.imageScaling = NSImageScaleProportionallyDown;
    _closeButton.toolTip = FIText(@"Close tab", @"Закрыть вкладку");
    [_closeButton setAccessibilityLabel:FIText(@"Close tab", @"Закрыть вкладку")];
    [self addSubview:_closeButton];
    return self;
}

- (BOOL)mouseDownCanMoveWindow { return NO; }

- (NSBezierPath *)tabOutline {
    FIInterfaceGeometry geometry=FIGeometry();
    CGFloat w=NSWidth(self.bounds), h=NSHeight(self.bounds);
    NSString *shape=FITabShape();
    if (!self.selected && [shape isEqual:@"capsule"])
        return [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,7,3) xRadius:geometry.upperRadius+1 yRadius:geometry.upperRadius+1];
    if (!self.selected && [shape isEqual:@"rounded"])
        return [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,4,2) xRadius:geometry.upperRadius-1 yRadius:geometry.upperRadius-1];
    NSBezierPath *path=[NSBezierPath bezierPath];
    [path moveToPoint:NSZeroPoint];
    // Mirrored circular shoulders and upper corners, joined by vertical tangents.
    CGFloat r=geometry.upperRadius+([shape isEqual:@"capsule"] ? 1 :
        ([shape isEqual:@"rounded"] || [shape isEqual:@"compact"]) ? -1 : 0);
    CGFloat shoulder=geometry.shoulderRadius-([shape isEqual:@"compact"] ? 1 : 0);
    CGFloat body=shoulder+([shape isEqual:@"slanted"] ? 6 : 0);
    CGFloat k=.5522847498307936;
    [path curveToPoint:NSMakePoint(shoulder,shoulder)
        controlPoint1:NSMakePoint(shoulder*k,0) controlPoint2:NSMakePoint(shoulder,shoulder*(1-k))];
    CGFloat rise=MAX(0,h-r-shoulder);
    if (body!=shoulder)
        [path curveToPoint:NSMakePoint(body,h-r) controlPoint1:NSMakePoint(shoulder,shoulder+rise/3)
            controlPoint2:NSMakePoint(body,h-r-rise/3)];
    else [path lineToPoint:NSMakePoint(body,h-r)];
    [path curveToPoint:NSMakePoint(body+r,h)
        controlPoint1:NSMakePoint(body,h-r+r*k) controlPoint2:NSMakePoint(body+r-r*k,h)];
    [path lineToPoint:NSMakePoint(w-body-r,h)];
    [path curveToPoint:NSMakePoint(w-body,h-r)
        controlPoint1:NSMakePoint(w-body-r+r*k,h) controlPoint2:NSMakePoint(w-body,h-r+r*k)];
    if (body!=shoulder)
        [path curveToPoint:NSMakePoint(w-shoulder,shoulder) controlPoint1:NSMakePoint(w-body,h-r-rise/3)
            controlPoint2:NSMakePoint(w-shoulder,shoulder+rise/3)];
    else [path lineToPoint:NSMakePoint(w-shoulder,shoulder)];
    [path curveToPoint:NSMakePoint(w,0)
        controlPoint1:NSMakePoint(w-shoulder,shoulder*(1-k)) controlPoint2:NSMakePoint(w-shoulder*k,0)];
    return path; // Deliberately open: no stroke along the toolbar connection.
}

static NSColor *FITextOnColor(NSColor *background) {
    NSColor *rgb=[background colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat luminance=rgb.redComponent*.2126+rgb.greenComponent*.7152+rgb.blueComponent*.0722;
    return luminance>.55 ? [NSColor colorWithWhite:.10 alpha:1] : [NSColor colorWithWhite:.96 alpha:1];
}

static NSColor *FISelectedTabText(NSWindow *window) {
    NSString *finder=FIDesign(@"finderDesign");
    return FIPaletteHasRole(finder,@"Primary text") ? FIPaletteColor(finder,@"Primary text") : FITextOnColor(FIChromeColor(window));
}

- (void)updateAppearanceAnimated:(BOOL)animated {
    if (!self.fillLayer) return;
    NSString *theme=FIDesign(@"tabDesign");
    BOOL alternative=FIAlternativeAppearance();
    self.fillLayer.hidden=alternative || self.selected; self.edgeLayer.hidden=alternative || (!self.selected && !self.hovered);
    if (alternative) {
        BOOL dark=[theme isEqual:@"chromium"] ? [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua] : FIAlternativeDesignDark(theme);
        BOOL detailed=FIPaletteHasRole(theme,@"Primary text");
        NSString *inactiveRole=FIPaletteHasRole(theme,@"Inactive text") ? @"Inactive text" : @"Secondary text";
        NSColor *text=detailed ? FIPaletteColor(theme,self.selected ? @"Primary text" : inactiveRole) : dark ? NSColor.whiteColor : NSColor.blackColor;
        if (self.selected) text=FISelectedTabText(self.window);
        self.label.textColor=self.secondLabel.textColor=[text colorWithAlphaComponent:detailed || self.selected ? 1 : .78];
        self.closeButton.contentTintColor=self.label.textColor;
        self.markerLayer.hidden=YES; self.pairDivider.hidden=YES;
        return;
    }
    NSColor *strip=FIWindowPalette(self.window,theme,@"Tab strip");
    BOOL detailed = FIPaletteHasRole(theme,@"Inactive tab");
    NSColor *inactive = strip;
    NSColor *top=self.selected ? FIWindowPalette(self.window,theme,@"Active tab") : inactive;
    NSRect windowRect=[self convertRect:self.bounds toView:nil];
    NSColor *toolbar=FIModernToolbarTintColor(self.window,NSMidX(windowRect)/MAX(1,NSWidth(self.window.frame)));
    NSColor *bottom=self.selected ? toolbar : inactive;
    if (self.selected) top=toolbar;
    if (self.hovered && !self.selected) top=bottom=FIPaletteHasRole(theme,@"Tab hover") ? FIPaletteColor(theme,@"Tab hover") : [strip blendedColorWithFraction:.16 ofColor:FIWindowPalette(self.window,theme,@"Active tab")];
    NSArray *colors=@[(__bridge id)top.CGColor,(__bridge id)bottom.CGColor];
    self.fillLayer.startPoint=CGPointMake(0,.5);
    self.fillLayer.endPoint=CGPointMake(1,.5);
    if (self.selected) {
        CGFloat windowWidth=MAX(1,NSWidth(self.window.frame));
        colors=@[(__bridge id)FIModernToolbarTintColor(self.window,NSMinX(windowRect)/windowWidth).CGColor,
                 (__bridge id)FIModernToolbarTintColor(self.window,NSMidX(windowRect)/windowWidth).CGColor,
                 (__bridge id)FIModernToolbarTintColor(self.window,NSMaxX(windowRect)/windowWidth).CGColor];
    }
    if (![self.fillLayer.colors isEqual:colors]) {
        NSArray *from=((CAGradientLayer *)self.fillLayer.presentationLayer).colors ?: self.fillLayer.colors;
        if (!from && animated) from=@[(__bridge id)strip.CGColor,(__bridge id)strip.CGColor];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.fillLayer.colors=colors;
        [CATransaction commit];
        if (animated && from && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            CABasicAnimation *fade=[CABasicAnimation animationWithKeyPath:@"colors"];
            fade.fromValue=from;
            fade.toValue=colors;
            fade.duration=self.hovered ? .12 : .18;
            fade.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [self.fillLayer addAnimation:fade forKey:@"appearance"];
        }
    }
    NSString *inactiveRole=FIPaletteHasRole(theme,@"Inactive text") ? @"Inactive text" : @"Secondary text";
    NSColor *text=detailed ? FIPaletteColor(theme,self.selected ? @"Primary text" : inactiveRole) : FITextOnColor([top blendedColorWithFraction:.5 ofColor:bottom]);
    if (self.selected) text=FISelectedTabText(self.window);
    self.label.textColor=self.secondLabel.textColor=[text colorWithAlphaComponent:detailed || self.selected ? 1 : .78];
    self.closeButton.contentTintColor=self.label.textColor;
    self.edgeLayer.strokeColor=(detailed ? FIPaletteColor(theme,@"Separator") : [text colorWithAlphaComponent:self.selected ? .14 : .07]).CGColor;
    self.pairDivider.layer.backgroundColor=[text colorWithAlphaComponent:.16].CGColor;
    self.pairDivider.hidden=!self.paired;
    self.markerLayer.hidden=!FIFlag(@"tabColorsEnabled",NO);
    NSUInteger identity=(self.targetWindow.representedURL.path ?: self.targetWindow.title ?: @"Finder").hash;
    self.markerLayer.strokeColor=FIDesignAccent(theme,identity%17).CGColor;
}

- (void)drawRect:(NSRect)dirtyRect {
    [self updateAppearanceAnimated:NO];
    if (FIAlternativeAppearance()) {
        FIDrawAlternativeTab(self,FIDesign(@"tabDesign"),self.selected,self.hovered,self.paired,[self tabOutline],(NSUInteger)MAX(0,self.closeButton.tag));
    } else if (self.selected) {
        [NSGraphicsContext saveGraphicsState];
        [[self tabOutline] addClip];
        FIDrawToolbarSurface(self);
        [NSGraphicsContext restoreGraphicsState];
    }
}

- (void)layout {
    [super layout];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.fillLayer.frame=self.bounds;
    self.fillMask.frame=self.bounds;
    self.edgeLayer.frame=self.bounds;
    self.markerLayer.frame=self.bounds;
    NSBezierPath *outline=[self tabOutline];
    self.fillMask.path=outline.CGPath;
    self.edgeLayer.path=outline.CGPath;
    CGMutablePathRef mark=CGPathCreateMutable();
    CGPathMoveToPoint(mark,NULL,30,NSHeight(self.bounds)-3);
    CGPathAddLineToPoint(mark,NULL,MAX(30,NSWidth(self.bounds)-30),NSHeight(self.bounds)-3);
    self.markerLayer.path=mark;
    CGPathRelease(mark);
    [CATransaction commit];
    self.pairDivider.frame=NSMakeRect(NSWidth(self.bounds)/2,7,.5,MAX(0,NSHeight(self.bounds)-14));
    [self updateAppearanceAnimated:NO];
    FIInterfaceGeometry geometry=FIGeometry();
    CGFloat center = NSMidY(self.bounds) + FIGeometry().tabTopInset/2;
    CGFloat icon=geometry.folderIconSize, padding=geometry.tabPadding;
    self.iconView.frame = NSMakeRect(padding, center-icon/2, icon, icon);
    self.closeButton.frame = NSMakeRect(NSWidth(self.bounds)-padding-geometry.closeHitSize,
        center-geometry.closeHitSize/2, geometry.closeHitSize, geometry.closeHitSize);
    CGFloat contentEnd=NSMinX(self.closeButton.frame)-geometry.iconTitleGap;
    CGFloat middle=NSWidth(self.bounds)/2;
    CGFloat titleX=padding+icon+geometry.iconTitleGap;
    self.label.frame=FICenteredLabelFrame(self.label,titleX,center,
        (self.paired ? middle-geometry.iconTitleGap : contentEnd)-titleX);
    CGFloat secondX=middle+geometry.iconTitleGap;
    self.secondIcon.frame=NSMakeRect(secondX,center-icon/2,icon,icon);
    self.secondIcon.imageScaling=NSImageScaleProportionallyDown;
    self.secondLabel.frame=FICenteredLabelFrame(self.secondLabel,secondX+icon+geometry.iconTitleGap,
        center,contentEnd-secondX-icon-geometry.iconTitleGap);
    CGFloat scale=self.window.backingScaleFactor ?: 1;
    self.edgeLayer.lineWidth=1/scale;
    for (CALayer *layer in @[self.fillLayer,self.fillMask,self.edgeLayer,self.markerLayer]) layer.contentsScale=scale;

}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsLayout=YES;
}

- (void)setSelected:(BOOL)selected {
    BOOL changed=_selected!=selected;
    _selected=selected;
    [self updateAppearanceAnimated:changed];
    [self setAccessibilityValue:@(selected)];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.tracking) [self removeTrackingArea:self.tracking];
    self.tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:self.tracking];
}

- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; [self updateAppearanceAnimated:YES]; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; [self updateAppearanceAnimated:YES]; }

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (!hit || hit == self.closeButton || [hit isDescendantOf:self.closeButton]) return hit;
    return self;
}

- (void)mouseDown:(NSEvent *)event {
    FinderiumTabStrip *strip=nil;
    for (NSView *view=self.superview; view; view=view.superview)
        if ([view isKindOfClass:FinderiumTabStrip.class]) { strip=(FinderiumTabStrip *)view; break; }
    if (!strip) return;
    NSWindow *target=self.targetWindow;
    NSPoint origin=event.locationInWindow;
    BOOL dragged=NO;
    while (YES) {
        NSEvent *next=[self.window nextEventMatchingMask:NSEventMaskLeftMouseDragged|NSEventMaskLeftMouseUp];
        if (!next || next.type==NSEventTypeLeftMouseUp) break;
        if (!dragged && hypot(next.locationInWindow.x-origin.x,next.locationInWindow.y-origin.y)<4) continue;
        dragged=YES;
        NSView *container=strip.tabContainer;
        NSScrollView *scroll=strip.scrollView;
        NSPoint local=[scroll convertPoint:next.locationInWindow fromView:nil];
        NSPoint scrollOrigin=scroll.contentView.bounds.origin;
        CGFloat limit=MAX(0,NSWidth(container.bounds)-NSWidth(scroll.contentView.bounds));
        if (local.x<20) scrollOrigin.x=MAX(0,scrollOrigin.x-18);
        else if (local.x>NSWidth(scroll.bounds)-20) scrollOrigin.x=MIN(limit,scrollOrigin.x+18);
        [scroll.contentView scrollToPoint:scrollOrigin];
        [scroll reflectScrolledClipView:scroll.contentView];
        NSPoint point=[container convertPoint:next.locationInWindow fromView:nil];
        NSArray *tabs=strip.tabs;
        NSUInteger destination=tabs.count ? tabs.count-1 : 0;
        for (NSUInteger i=0;i<tabs.count;i++) {
            if (point.x<NSMidX(((NSView *)tabs[i]).frame)) { destination=i; break; }
        }
        [strip moveTabWindow:target toIndex:destination];
    }
    [self accessibilityPerformPress];
}

- (BOOL)accessibilityPerformPress {
    FinderiumTabStrip *strip=nil;
    for (NSView *view=self.superview; view; view=view.superview)
        if ([view isKindOfClass:FinderiumTabStrip.class]) { strip=(FinderiumTabStrip *)view; break; }
    // In fullscreen self.window is AppKit's toolbar host, not the Finder tab group.
    NSWindow *host = strip.hostWindow;
    if (!self.window || !host || !self.targetWindow) return NO;
    NSWindowTabGroup *group = host.tabGroup;
    if (![group.windows containsObject:self.targetWindow]) return NO;
    if (group.selectedWindow==self.targetWindow) return YES;
    group.selectedWindow = self.targetWindow;
    FIAttachTabStrip(self.targetWindow);
    return YES;
}
@end

@implementation FinderiumTabStrip

- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric, FIGeometry().tabBarHeight); }
- (BOOL)mouseDownCanMoveWindow { return YES; }

- (instancetype)initWithHostWindow:(NSWindow *)window {
    self = [super initWithFrame:NSMakeRect(0, 0, MAX(0, NSWidth(window.frame) - 100), FIGeometry().tabBarHeight)];
    if (!self) return nil;
    _hostWindow = window;
    _tabs = [NSMutableArray array];
    self.autoresizingMask = NSViewNotSizable;
    [self setAccessibilityRole:NSAccessibilityTabGroupRole];
    [self setAccessibilityLabel:FIText(@"Finder tabs", @"Вкладки Finder")];

    _backdrop = [[FinderiumTabBackdrop alloc] initWithFrame:self.bounds];
    _backdrop.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addSubview:_backdrop];

    _tabContainer = [[NSView alloc] initWithFrame:NSZeroRect];
    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scrollView.drawsBackground = NO;
    _scrollView.automaticallyAdjustsContentInsets=NO;
    _scrollView.contentInsets=NSEdgeInsetsMake(0,0,0,0);
    _scrollView.borderType = NSNoBorder;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.hasVerticalScroller = NO;
    _scrollView.horizontalScrollElasticity = NSScrollElasticityNone;
    _scrollView.verticalScrollElasticity = NSScrollElasticityNone;
    _scrollView.documentView = _tabContainer;
    [self addSubview:_scrollView];

    _plusButton = [FinderiumTabActionButton buttonWithImage:FISymbol(@"plus", FIGeometry().addSymbolSize) target:self action:@selector(newTab:)];
    _plusButton.bordered = NO;
    _plusButton.contentTintColor = NSColor.labelColor;
    _plusButton.toolTip = FIText(@"New tab (⌘T)", @"Новая вкладка (⌘T)");
    [_plusButton setAccessibilityLabel:FIText(@"New tab", @"Новая вкладка")];
    [self addSubview:_plusButton];

    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *timer) {
        FinderiumTabStrip *strip = weakSelf;
        NSWindow *host = strip.hostWindow;
        if (!strip || !host) { [timer invalidate]; return; }
        // Finder has no public notification for every native tab/navigation
        // change. Poll cheap window metadata, not the entire AppKit view tree.
        if (!host.isVisible || host.isMiniaturized ||
            (host.tabGroup.selectedWindow && host.tabGroup.selectedWindow != host) ||
            !FIFlag(@"tabsEnabled", YES)) {
            strip.pollState = nil;
            return;
        }
        NSArray *state = [strip windowState];
        if (!strip.contentNeedsRefresh && [strip.pollState isEqual:state]) return;
        FIAttachTabStrip(host);
        strip.pollState = [strip windowState];
    }];
    _timer.tolerance = 0.1;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    return self;
}

- (void)dealloc { [_timer invalidate]; }

- (NSArray<NSWindow *> *)tabWindows {
    NSWindow *host = self.hostWindow;
    if (!host) return @[];
    NSArray<NSWindow *> *windows = host.tabGroup.windows;
    return [windows containsObject:host] ? windows : @[host];
}

- (NSArray *)windowState {
    NSWindow *host = self.hostWindow;
    if (!host) return @[];
    NSMutableArray *state = [NSMutableArray arrayWithArray:@[
        NSStringFromRect(host.frame), NSStringFromRect(host.contentLayoutRect),
        NSStringFromRect(host.contentView.bounds), @(host.toolbarStyle),
        @(host.titleVisibility), @(host.styleMask), @(host.toolbar.isVisible),
        @(host.backingScaleFactor), host.effectiveAppearance.name ?: @"",
        host.toolbar.itemIdentifiers ?: @[],
        @((host.tabGroup.selectedWindow ?: host).windowNumber)
    ]];
    BOOL showsAddress = FIAddressBarHeight() > 0;
    for (NSWindow *window in [self tabWindows]) {
        [state addObject:@[@(window.windowNumber), window.title ?: @"",
            window.representedURL.absoluteString ?: @"",
            [FinderiumDualMode pairedTabTitlesForWindow:window]]];
        if (showsAddress) {
            [state addObject:[FinderiumDualMode folderURLForSourceWindow:window].absoluteString ?: @""];
            [state addObject:[FinderiumDualMode pairedFolderPathsForWindow:window]];
        }
    }
    return state;
}

- (void)refresh {
    [self setAccessibilityLabel:FIText(@"Finder tabs", @"Вкладки Finder")];
    _plusButton.toolTip = FIText(@"New tab (⌘T)", @"Новая вкладка (⌘T)");
    [_plusButton setAccessibilityLabel:FIText(@"New tab", @"Новая вкладка")];
    for (FinderiumTabView *tab in _tabs) {
        tab.closeButton.toolTip = FIText(@"Close tab", @"Закрыть вкладку");
        [tab.closeButton setAccessibilityLabel:FIText(@"Close tab", @"Закрыть вкладку")];
    }
    NSWindow *host = self.hostWindow;
    if (!host) return;
    NSArray<NSWindow *> *windows = [self tabWindows];
    NSWindow *selected = host.tabGroup.selectedWindow ?: host;
    BOOL selectionChanged = self.previousSelection != selected;
    self.previousSelection = selected;

    NSMutableArray *ordered=[NSMutableArray array];
    for (NSWindow *window in windows) {
        FinderiumTabView *match=nil;
        for (FinderiumTabView *tab in self.tabs) if (tab.targetWindow==window) { match=tab; break; }
        if (!match) { match=[[FinderiumTabView alloc] initWithWindow:window selected:NO]; [self.tabContainer addSubview:match]; }
        [ordered addObject:match];
    }
    for (FinderiumTabView *tab in self.tabs) if (![ordered containsObject:tab]) [tab removeFromSuperview];
    self.tabs=ordered;
    self.plusButton.contentTintColor=FIAlternativeAppearance() ? NSColor.labelColor : FITextOnColor(FIWindowPalette(self.window,FIDesign(@"tabDesign"),@"Tab strip"));
    self.backdrop.needsDisplay=YES;
    FinderiumTabView *active = nil;
    for (NSUInteger i = 0; i < windows.count; i++) {
        NSWindow *window = windows[i];
        FinderiumTabView *tab = self.tabs[i];
        tab.targetWindow = window;
        NSArray<NSString *> *pairTitles = [FinderiumDualMode pairedTabTitlesForWindow:window];
        tab.paired = pairTitles.count == 2;
        tab.secondLabel.hidden = !tab.paired;
        tab.secondIcon.hidden = !tab.paired;
        tab.label.stringValue = tab.paired ? pairTitles[0] : (window.title.length ? window.title : @"Finder");
        tab.secondLabel.stringValue = tab.paired ? pairTitles[1] : @"";
        NSString *accessibleTitle = tab.paired ? [pairTitles componentsJoinedByString:FIText(@" and ", @" и ")] : tab.label.stringValue;
        tab.toolTip = window.representedURL.path ?: tab.label.stringValue;
        [tab setAccessibilityLabel:accessibleTitle];
        NSURL *url = window.representedURL;
        if (url.isFileURL && ![tab.iconURL isEqual:url]) {
            tab.iconView.image = [NSWorkspace.sharedWorkspace iconForFile:url.path];
            tab.iconURL = url;
        } else if (!url.isFileURL && tab.iconURL) {
            tab.iconView.image = [NSWorkspace.sharedWorkspace iconForContentType:UTTypeFolder];
            tab.iconURL = nil;
        }
        tab.selected = window == selected;
        tab.needsDisplay = YES;
        tab.closeButton.target = self;
        tab.closeButton.action = @selector(closeTab:);
        tab.closeButton.tag = (NSInteger)i;
        if (tab.selected) active = tab;
    }
    // Draw the selected tab's shoulders over its neighbours.
    if (active) [self.tabContainer addSubview:active positioned:NSWindowAbove relativeTo:nil];
    [self layoutTabs];
    if (selectionChanged && active) [self.tabContainer scrollRectToVisible:active.frame];
    [FinderiumDualMode refreshAll];
    self.contentNeedsRefresh = NO;
    self.pollState = [self windowState];
}

- (void)invalidateContent { self.contentNeedsRefresh = YES; }

- (void)layoutTabs {
    CGFloat height = NSHeight(self.bounds);
    FIInterfaceGeometry geometry=FIGeometry();
    CGFloat available = MAX(0, NSWidth(self.bounds) - geometry.addButtonSize - 10);
    NSUInteger count = self.tabs.count;
    CGFloat preferred = FIFlag(@"compactTabs", NO) ? 160 : FITabPreferredWidth;
    CGFloat units = 0;
    for (FinderiumTabView *tab in self.tabs) units += tab.paired ? 2 : 1;
    CGFloat width = count ? MIN(preferred, MAX(FITabMinimumWidth,
        (available + FITabOverlap() * (count - 1)) / units)) : 0;
    CGFloat total = count ? units * width - FITabOverlap() * (count - 1) : 0;
    CGFloat viewport = MIN(total, available);
    self.scrollView.frame = NSMakeRect(0, 0, viewport, height);
    self.tabContainer.frame = NSMakeRect(0, 0, total, height);
    CGFloat x = 0;
    for (NSUInteger i = 0; i < count; i++) {
        CGFloat tabWidth = width * (self.tabs[i].paired ? 2 : 1);
        NSRect frame=NSMakeRect(x,0,tabWidth,MIN(geometry.tabHeight,height));
        if (!NSEqualRects(self.tabs[i].frame,frame)) {
            if (self.animateReorder && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
                [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
                    context.duration=.18;
                    context.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
                    self.tabs[i].animator.frame=frame;
                } completionHandler:nil];
            } else self.tabs[i].frame=frame;
        }
        x += tabWidth - FITabOverlap();
        [self.tabs[i] setNeedsLayout:YES];
    }
    self.plusButton.frame = NSMakeRect(viewport + 3, MAX(0, (height - geometry.addButtonSize) / 2), geometry.addButtonSize, geometry.addButtonSize);
    self.plusButton.hidden = NSWidth(self.bounds) < 32;
}

- (void)layout { [super layout]; [self layoutTabs]; }

- (BOOL)moveTabWindow:(NSWindow *)window toIndex:(NSUInteger)index {
    NSWindowTabGroup *group=self.hostWindow.tabGroup;
    NSArray *before=group.windows;
    NSUInteger source=[before indexOfObjectIdenticalTo:window];
    if (!FIFlag(@"tabsEnabled",YES) || self.reordering || source==NSNotFound || index>=before.count || source==index) return NO;
    NSWindow *selected=group.selectedWindow;
    self.reordering=YES;
    BOOL moved=NO;
    @try {
        [group insertWindow:window atIndex:(NSInteger)index];
        if ([group.windows containsObject:selected]) group.selectedWindow=selected;
        moved=[group.windows indexOfObjectIdenticalTo:window]==index;
    } @catch (NSException *exception) {
        NSLog(@"[Finderium] Tab reorder interrupted: %@",exception.name);
    } @finally { self.reordering=NO; }
    self.animateReorder=moved;
    [self refresh];
    self.animateReorder=NO;
    return moved;
}

- (void)closeTab:(NSButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.tabs.count) return;
    NSWindow *window = self.tabs[(NSUInteger)index].targetWindow;
    dispatch_async(dispatch_get_main_queue(), ^{ FIRememberClosedTab(window); [window performClose:nil]; });
}

- (void)newTab:(id)sender {
    FIOpenNewTab(self.hostWindow);
}

@end
