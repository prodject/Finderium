#import "FinderiumTweak.h"
#import "FinderiumAlternativeDesign.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>

/// One continuous system titlebar material, with Chrome-shaped tabs above the
/// native Finder toolbar. Individual tabs are not separate glass buttons.
static const CGFloat FITabPreferredWidth = 210.0;
static const CGFloat FITabMinimumWidth = 112.0;
static CGFloat FITabOverlap(void) { return FIAlternativeAppearance() ? 12 : 16; }

static NSImage *FISymbol(NSString *name, CGFloat size) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [image imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]] ?: image;
}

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
@property (nonatomic, weak) NSWindow *previousSelection;
@property (nonatomic, readwrite) BOOL reordering;
@property (nonatomic) BOOL animateReorder;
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
    _label.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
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

    _closeButton = [NSButton buttonWithImage:FISymbol(@"xmark", 9) target:nil action:nil];
    _closeButton.bordered = NO;
    _closeButton.imageScaling = NSImageScaleProportionallyDown;
    _closeButton.toolTip = FIText(@"Close tab", @"Закрыть вкладку");
    [_closeButton setAccessibilityLabel:FIText(@"Close tab", @"Закрыть вкладку")];
    [self addSubview:_closeButton];
    return self;
}

- (BOOL)mouseDownCanMoveWindow { return NO; }

- (NSBezierPath *)tabOutline {
    CGFloat w=NSWidth(self.bounds), h=NSHeight(self.bounds)-2;
    NSString *shape=FITabShape();
    if ([shape isEqual:@"capsule"])
        return [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,7,3) xRadius:14 yRadius:14];
    if ([shape isEqual:@"rounded"])
        return [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,4,2) xRadius:7 yRadius:7];
    NSBezierPath *path=[NSBezierPath bezierPath];
    [path moveToPoint:NSZeroPoint];
    if ([shape isEqual:@"slanted"]) {
        [path lineToPoint:NSMakePoint(14,h-8)];
        [path curveToPoint:NSMakePoint(26,h) controlPoint1:NSMakePoint(17,h) controlPoint2:NSMakePoint(20,h)];
        [path lineToPoint:NSMakePoint(w-26,h)];
        [path curveToPoint:NSMakePoint(w-14,h-8) controlPoint1:NSMakePoint(w-20,h) controlPoint2:NSMakePoint(w-17,h)];
        [path lineToPoint:NSMakePoint(w,0)];
        return path;
    }
    if ([shape isEqual:@"compact"]) {
        [path curveToPoint:NSMakePoint(10,10) controlPoint1:NSMakePoint(6,0) controlPoint2:NSMakePoint(8,3)];
        [path lineToPoint:NSMakePoint(12,h-9)];
        [path curveToPoint:NSMakePoint(23,h) controlPoint1:NSMakePoint(13,h-3) controlPoint2:NSMakePoint(17,h)];
        [path lineToPoint:NSMakePoint(w-23,h)];
        [path curveToPoint:NSMakePoint(w-12,h-9) controlPoint1:NSMakePoint(w-17,h) controlPoint2:NSMakePoint(w-13,h-3)];
        [path lineToPoint:NSMakePoint(w-10,10)];
        [path curveToPoint:NSMakePoint(w,0) controlPoint1:NSMakePoint(w-8,3) controlPoint2:NSMakePoint(w-6,0)];
        return path;
    }
    [path curveToPoint:NSMakePoint(14,h*.5) controlPoint1:NSMakePoint(10,0) controlPoint2:NSMakePoint(12,h*.2)];
    [path curveToPoint:NSMakePoint(28,h) controlPoint1:NSMakePoint(16,h*.8) controlPoint2:NSMakePoint(18,h)];
    [path lineToPoint:NSMakePoint(w-28,h)];
    [path curveToPoint:NSMakePoint(w-14,h*.5) controlPoint1:NSMakePoint(w-18,h) controlPoint2:NSMakePoint(w-16,h*.8)];
    [path curveToPoint:NSMakePoint(w,0) controlPoint1:NSMakePoint(w-12,h*.2) controlPoint2:NSMakePoint(w-10,0)];
    return path; // Deliberately open: no stroke along the toolbar connection.
}

static NSColor *FITextOnColor(NSColor *background) {
    NSColor *rgb=[background colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat luminance=rgb.redComponent*.2126+rgb.greenComponent*.7152+rgb.blueComponent*.0722;
    return luminance>.55 ? [NSColor colorWithWhite:.10 alpha:1] : [NSColor colorWithWhite:.96 alpha:1];
}

- (void)updateAppearanceAnimated:(BOOL)animated {
    if (!self.fillLayer) return;
    NSString *theme=FIDesign(@"tabDesign");
    BOOL alternative=FIAlternativeAppearance() && !FIPaletteIsFlat(theme);
    self.fillLayer.hidden=alternative; self.edgeLayer.hidden=alternative;
    if (alternative) {
        BOOL dark=[theme isEqual:@"chromium"] ? [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua] : FIAlternativeDesignDark(theme);
        BOOL detailed=FIPaletteHasRole(theme,@"Primary text");
        NSString *inactiveRole=FIPaletteHasRole(theme,@"Inactive text") ? @"Inactive text" : @"Secondary text";
        NSColor *text=detailed ? FIPaletteColor(theme,self.selected ? @"Primary text" : inactiveRole) : dark ? NSColor.whiteColor : NSColor.blackColor;
        self.label.textColor=self.secondLabel.textColor=[text colorWithAlphaComponent:detailed || self.selected ? 1 : .78];
        self.closeButton.contentTintColor=self.label.textColor;
        self.markerLayer.hidden=YES; self.pairDivider.hidden=YES;
        return;
    }
    NSColor *strip=FIWindowPalette(self.window,theme,@"Tab strip");
    BOOL detailed = FIPaletteHasRole(theme,@"Inactive tab");
    NSColor *inactive = detailed ? FIPaletteColor(theme,@"Inactive tab") : strip;
    NSColor *top=self.selected ? FIWindowPalette(self.window,theme,@"Active tab") : inactive;
    NSRect windowRect=[self convertRect:self.bounds toView:nil];
    NSColor *toolbar=FIModernToolbarTintColor(self.window,NSMidX(windowRect)/MAX(1,NSWidth(self.window.frame)));
    NSColor *bottom=self.selected ? (detailed ? top : toolbar) : inactive;
    if (self.hovered && !self.selected) top=bottom=FIPaletteHasRole(theme,@"Tab hover") ? FIPaletteColor(theme,@"Tab hover") : [strip blendedColorWithFraction:.16 ofColor:FIWindowPalette(self.window,theme,@"Active tab")];
    NSArray *colors=@[(__bridge id)top.CGColor,(__bridge id)bottom.CGColor];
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
    if (FIAlternativeAppearance() && !FIPaletteIsFlat(FIDesign(@"tabDesign"))) FIDrawAlternativeTab(self,FIDesign(@"tabDesign"),self.selected,self.hovered,self.paired,[self tabOutline],(NSUInteger)MAX(0,self.closeButton.tag));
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
    CGFloat center = NSMidY(self.bounds) - 1;
    self.iconView.frame = NSMakeRect(21, center - 8, 16, 16);
    self.closeButton.frame = NSMakeRect(NSWidth(self.bounds) - 34, center - 9, 18, 18);
    CGFloat contentEnd = NSWidth(self.bounds) - 37;
    CGFloat middle = (NSWidth(self.bounds) - 25) / 2 + 5;
    self.label.frame = NSMakeRect(44, center - 8, MAX(0, (self.paired ? middle - 8 : contentEnd) - 44), 16);
    self.secondIcon.frame = NSMakeRect(middle + 10, center - 8, 16, 16);
    self.secondLabel.frame = NSMakeRect(middle + 33, center - 8, MAX(0, contentEnd - middle - 33), 16);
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
    NSWindow *host = self.window;
    if (!host || !self.targetWindow) return NO;
    NSWindowTabGroup *group = host.tabGroup;
    if (![group.windows containsObject:self.targetWindow]) return NO;
    group.selectedWindow = self.targetWindow;
    FIAttachTabStrip(self.targetWindow);
    return YES;
}
@end

@implementation FinderiumTabStrip

- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric, 32); }
- (BOOL)mouseDownCanMoveWindow { return YES; }

- (instancetype)initWithHostWindow:(NSWindow *)window {
    self = [super initWithFrame:NSMakeRect(0, 0, MAX(0, NSWidth(window.frame) - 100), 32)];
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
    _scrollView.borderType = NSNoBorder;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.hasVerticalScroller = NO;
    _scrollView.horizontalScrollElasticity = NSScrollElasticityNone;
    _scrollView.verticalScrollElasticity = NSScrollElasticityNone;
    _scrollView.documentView = _tabContainer;
    [self addSubview:_scrollView];

    _plusButton = [NSButton buttonWithImage:FISymbol(@"plus", 15) target:self action:@selector(newTab:)];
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
        if (host.isVisible || !FIFlag(@"tabsEnabled", YES)) FIAttachTabStrip(host);
    }];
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
    [self writeStatus];
}

- (void)layoutTabs {
    CGFloat height = NSHeight(self.bounds);
    CGFloat available = MAX(0, NSWidth(self.bounds) - 38);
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
        NSRect frame=NSMakeRect(x,0,tabWidth,height);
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
    self.plusButton.frame = NSMakeRect(viewport + 3, MAX(0, (height - 28) / 2), 28, 28);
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
    dispatch_async(dispatch_get_main_queue(), ^{ [window performClose:nil]; });
}

- (void)newTab:(id)sender {
    FIOpenNewTab(self.hostWindow);
}

- (void)writeStatus {
    NSWindow *host = self.hostWindow;
    [FinderiumDualMode refreshAll];
    NSString *status = [NSString stringWithFormat:@"pid=%d version=%s build=%s service=%d cut=%lu tabs=%lu dual=%d\nlayout: %@\ndualLayout: %@\n",
        getpid(), FINDERIUM_RELEASE_VERSION, FINDERIUM_RELEASE_BUILD, FIFlag(@"serviceEnabled", YES), (unsigned long)FICutItemCount(), (unsigned long)self.tabs.count, [FinderiumDualMode isDualForWindow:host], FIWindowLayoutReport(host),
        [FinderiumDualMode layoutReportForWindow:host]];
    [status writeToFile:FIStatusPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}
@end
