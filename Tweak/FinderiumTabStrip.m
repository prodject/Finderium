#import "FinderiumTweak.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

/// One continuous system titlebar material, with Chrome-shaped tabs above the
/// native Finder toolbar. Individual tabs are not separate glass buttons.
static const CGFloat FITabPreferredWidth = 210.0;
static const CGFloat FITabMinimumWidth = 112.0;
static const CGFloat FITabOverlap = 12.0;

static NSImage *FISymbol(NSString *name, CGFloat size) {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [image imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium]] ?: image;
}

@interface FinderiumTabBackdrop : NSView
@end
@implementation FinderiumTabBackdrop
- (void)drawRect:(NSRect)dirtyRect {
    // A continuous rail below the tabs, with transparent space around their
    // curved shoulders. A full-height material here forms a second rounded
    // silhouette that protrudes beside the first tab.
    NSRect rail = self.bounds;
    rail.size.height = MIN(2, NSHeight(rail));
    NSGradient *shade = [[NSGradient alloc] initWithStartingColor:
        [NSColor.separatorColor colorWithAlphaComponent:0.22]
        endingColor:NSColor.clearColor];
    [shade drawInRect:rail angle:90];
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)isAccessibilityElement { return NO; }
@end

@interface FinderiumTabView : NSView
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *secondLabel;
@property (nonatomic, strong) NSImageView *secondIcon;
@property (nonatomic) BOOL paired;
@property (nonatomic) BOOL leadingTab;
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
    _closeButton.toolTip = @"Закрыть вкладку";
    [_closeButton setAccessibilityLabel:@"Закрыть вкладку"];
    [self addSubview:_closeButton];
    return self;
}

- (BOOL)mouseDownCanMoveWindow { return NO; }

- (NSBezierPath *)tabOutline {
    NSString *theme = FIDesign(@"tabDesign");
    if (self.leadingTab) {
        CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds) - 2;
        NSBezierPath *edge = [NSBezierPath bezierPath];
        [edge moveToPoint:NSZeroPoint];
        [edge lineToPoint:NSMakePoint(0,h)];
        [edge lineToPoint:NSMakePoint(w-23,h)];
        [edge curveToPoint:NSMakePoint(w-12,h-9) controlPoint1:NSMakePoint(w-17,h) controlPoint2:NSMakePoint(w-13,h-3)];
        [edge lineToPoint:NSMakePoint(w-10,10)];
        [edge curveToPoint:NSMakePoint(w,0) controlPoint1:NSMakePoint(w-8,3) controlPoint2:NSMakePoint(w-6,0)];
        return edge;
    }
    if ([theme isEqualToString:@"mist"]) {
        return [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 7, 3) xRadius:15 yRadius:15];
    }
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds) - 2.0;
    if ([theme isEqualToString:@"spectrum"]) {
        NSBezierPath *slanted = [NSBezierPath bezierPath];
        [slanted moveToPoint:NSMakePoint(0, 0)];
        [slanted lineToPoint:NSMakePoint(14, h - 8)];
        [slanted curveToPoint:NSMakePoint(26, h) controlPoint1:NSMakePoint(17, h) controlPoint2:NSMakePoint(20, h)];
        [slanted lineToPoint:NSMakePoint(w - 26, h)];
        [slanted curveToPoint:NSMakePoint(w - 14, h - 8) controlPoint1:NSMakePoint(w - 20, h) controlPoint2:NSMakePoint(w - 17, h)];
        [slanted lineToPoint:NSMakePoint(w, 0)];
        return slanted;
    }
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(0, 0)];
    [path curveToPoint:NSMakePoint(10, 10) controlPoint1:NSMakePoint(6, 0) controlPoint2:NSMakePoint(8, 3)];
    [path lineToPoint:NSMakePoint(12, h - 9)];
    [path curveToPoint:NSMakePoint(23, h) controlPoint1:NSMakePoint(13, h - 3) controlPoint2:NSMakePoint(17, h)];
    [path lineToPoint:NSMakePoint(w - 23, h)];
    [path curveToPoint:NSMakePoint(w - 12, h - 9) controlPoint1:NSMakePoint(w - 17, h) controlPoint2:NSMakePoint(w - 13, h - 3)];
    [path lineToPoint:NSMakePoint(w - 10, 10)];
    [path curveToPoint:NSMakePoint(w, 0) controlPoint1:NSMakePoint(w - 8, 3) controlPoint2:NSMakePoint(w - 6, 0)];
    return path;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *outline = [self tabOutline];
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSColor *base = dark ? [NSColor colorWithWhite:self.selected ? 0.19 : 0.13 alpha:self.selected ? 0.92 : 0.65]
        : [NSColor colorWithWhite:1 alpha:self.selected ? 0.96 : 0.50];
    NSString *theme = FIDesign(@"tabDesign");
    BOOL custom = ![theme isEqualToString:@"chromium"];
    NSColor *accent = FIDesignAccent(theme, (NSUInteger)MAX(0, self.closeButton.tag));
    BOOL luminous = [@[@"aurora", @"glacier", @"spectrum"] containsObject:theme];
    if (custom) {
        dark = FIDesignDark(theme);
        base = dark ? [NSColor colorWithWhite:0.08 alpha:self.selected ? 0.78 : 0.45]
                    : [NSColor colorWithWhite:1 alpha:self.selected ? 0.92 : 0.40];
        if (luminous || [theme isEqualToString:@"candy"])
            base = [base blendedColorWithFraction:self.selected ? 0.40 : 0.17 ofColor:accent];
        if (luminous && FIFlag(@"liquidGlassEnabled", YES))
            base = [base colorWithAlphaComponent:self.selected ? .65 : .35];
        if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency ||
            NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast)
            base = [base colorWithAlphaComponent:1];
        NSColor *text = dark ? NSColor.whiteColor : NSColor.blackColor;
        self.label.textColor = self.secondLabel.textColor = [text colorWithAlphaComponent:self.selected ? 1 : 0.78];
        self.closeButton.contentTintColor = text;
    }
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:self.selected ? 0.23 : 0.10];
    shadow.shadowBlurRadius = self.selected ? 5 : 2;
    shadow.shadowOffset = NSMakeSize(0,-1);
    if (custom && luminous && self.selected) {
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
        endingColor:[NSColor.whiteColor colorWithAlphaComponent:self.selected ? 0.15 : self.hovered ? 0.13 : 0.065]];
    [sheen drawInBezierPath:outline angle:90];
    [(dark ? [NSColor.whiteColor colorWithAlphaComponent:self.selected ? 0.30 : 0.14]
        : [NSColor.blackColor colorWithAlphaComponent:self.selected ? 0.19 : 0.10]) setStroke];
    outline.lineWidth = 0.5;
    [outline stroke]; // Open bottom joins the active tab to the control surface.
    if (custom && (luminous || [theme isEqualToString:@"spectrum"])) {
        [[accent colorWithAlphaComponent:self.selected ? 0.95 : 0.38] setStroke];
        outline.lineWidth = self.selected ? 1.2 : 0.6;
        [outline stroke];
    }
    if (self.paired) {
        [NSColor.separatorColor setStroke];
        NSBezierPath *separator = [NSBezierPath bezierPath];
        CGFloat middle = (NSWidth(self.bounds) - 25) / 2 + 5;
        [separator moveToPoint:NSMakePoint(middle, 8)];
        [separator lineToPoint:NSMakePoint(middle, NSHeight(self.bounds) - 9)];
        separator.lineWidth = 0.5;
        [separator stroke];
    }
}

- (void)layout {
    [super layout];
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
    if (_selected != selected) { _selected = selected; self.needsDisplay = YES; }
    self.label.textColor = selected ? NSColor.labelColor : NSColor.secondaryLabelColor;
    self.secondLabel.textColor = self.label.textColor;
    self.closeButton.contentTintColor = selected ? NSColor.labelColor : NSColor.secondaryLabelColor;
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

- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; self.needsDisplay = YES; }

- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (!hit || hit == self.closeButton || [hit isDescendantOf:self.closeButton]) return hit;
    return self;
}

- (void)mouseDown:(NSEvent *)event { [self accessibilityPerformPress]; }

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

@interface FinderiumTabStrip ()
@property (nonatomic, strong) NSMutableArray<FinderiumTabView *> *tabs;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSView *tabContainer;
@property (nonatomic, strong) FinderiumTabBackdrop *backdrop;
@property (nonatomic, strong) NSButton *plusButton;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, weak) NSWindow *previousSelection;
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
    [self setAccessibilityLabel:@"Вкладки Finder"];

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
    _plusButton.toolTip = @"Новая вкладка (⌘T)";
    [_plusButton setAccessibilityLabel:@"Новая вкладка"];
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
    NSWindow *host = self.hostWindow;
    if (!host) return;
    NSArray<NSWindow *> *windows = [self tabWindows];
    NSWindow *selected = host.tabGroup.selectedWindow ?: host;
    BOOL selectionChanged = self.previousSelection != selected;
    self.previousSelection = selected;

    while (self.tabs.count > windows.count) {
        [self.tabs.lastObject removeFromSuperview];
        [self.tabs removeLastObject];
    }
    while (self.tabs.count < windows.count) {
        FinderiumTabView *tab = [[FinderiumTabView alloc] initWithWindow:windows[self.tabs.count] selected:NO];
        [self.tabContainer addSubview:tab];
        [self.tabs addObject:tab];
    }
    FinderiumTabView *active = nil;
    for (NSUInteger i = 0; i < windows.count; i++) {
        NSWindow *window = windows[i];
        FinderiumTabView *tab = self.tabs[i];
        tab.targetWindow = window;
        tab.leadingTab = i == 0;
        NSArray<NSString *> *pairTitles = [FinderiumDualMode pairedTabTitlesForWindow:window];
        tab.paired = pairTitles.count == 2;
        tab.secondLabel.hidden = !tab.paired;
        tab.secondIcon.hidden = !tab.paired;
        tab.label.stringValue = tab.paired ? pairTitles[0] : (window.title.length ? window.title : @"Finder");
        tab.secondLabel.stringValue = tab.paired ? pairTitles[1] : @"";
        NSString *accessibleTitle = tab.paired ? [pairTitles componentsJoinedByString:@" и "] : tab.label.stringValue;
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
        (available + FITabOverlap * (count - 1)) / units)) : 0;
    CGFloat total = count ? units * width - FITabOverlap * (count - 1) : 0;
    CGFloat viewport = MIN(total, available);
    self.scrollView.frame = NSMakeRect(0, 0, viewport, height);
    self.tabContainer.frame = NSMakeRect(0, 0, total, height);
    CGFloat x = 0;
    for (NSUInteger i = 0; i < count; i++) {
        CGFloat tabWidth = width * (self.tabs[i].paired ? 2 : 1);
        self.tabs[i].frame = NSMakeRect(x, 0, tabWidth, height);
        x += tabWidth - FITabOverlap;
        [self.tabs[i] setNeedsLayout:YES];
    }
    self.plusButton.frame = NSMakeRect(viewport + 3, MAX(0, (height - 28) / 2), 28, 28);
    self.plusButton.hidden = NSWidth(self.bounds) < 32;
}

- (void)layout { [super layout]; [self layoutTabs]; }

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
    NSString *status = [NSString stringWithFormat:@"pid=%d version=1.19 service=%d cut=%lu tabs=%lu dual=%d\nlayout: %@\ndualLayout: %@\n",
        getpid(), FIFlag(@"serviceEnabled", YES), (unsigned long)FICutItemCount(), (unsigned long)self.tabs.count, [FinderiumDualMode isDualForWindow:host], FIWindowLayoutReport(host),
        [FinderiumDualMode layoutReportForWindow:host]];
    [status writeToFile:FIStatusPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}
@end
