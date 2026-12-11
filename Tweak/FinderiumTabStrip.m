#import "FinderiumTweak.h"
#import <objc/runtime.h>

/// Chrome-like tab strip. It lives in the window titlebar row, right of the
/// traffic lights, and drives Finder's own tab group.

static NSImage *FICloseSymbol(void) {
    NSImage *image = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Закрыть вкладку"];
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:8 weight:NSFontWeightBold];
    NSImage *small = [image imageWithSymbolConfiguration:config];
    return small ?: image;
}

static NSImage *FIFolderSymbol(void) {
    NSImage *image = [NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:@"Папка"];
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightMedium];
    NSImage *small = [image imageWithSymbolConfiguration:config];
    return small ?: image;
}

@interface FinderiumTabView : NSView
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSButton *closeButton;
@property (nonatomic, strong, nullable) NSView *glass;
@property (nonatomic, strong) NSWindow *targetWindow;
@property (nonatomic, assign) BOOL selected;
@end

@implementation FinderiumTabView

- (instancetype)initWithWindow:(NSWindow *)window selected:(BOOL)selected {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _targetWindow = window;
        _selected = selected;

        Class glassClass = NSClassFromString(@"NSGlassEffectView");
        NSView *background = nil;
        if (glassClass) {
            background = [[glassClass alloc] initWithFrame:NSZeroRect];
            if ([background respondsToSelector:NSSelectorFromString(@"setStyle:")]) {
                [background setValue:@(0) forKey:@"style"]; // Regular
            }
            if ([background respondsToSelector:NSSelectorFromString(@"setCornerRadius:")]) {
                [background setValue:@(7.0) forKey:@"cornerRadius"];
            }
            [background setValue:@NO forKey:@"effectIsInteractive"];
        } else {
            NSVisualEffectView *visual = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
            visual.material = NSVisualEffectMaterialHeaderView;
            visual.blendingMode = NSVisualEffectBlendingModeWithinWindow;
            visual.state = NSVisualEffectStateActive;
            visual.wantsLayer = YES;
            visual.layer.cornerRadius = 7.0;
            visual.layer.masksToBounds = YES;
            background = visual;
        }
        background.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:background];
        _glass = background;

        _iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        _iconView.image = FIFolderSymbol();
        _iconView.contentTintColor = selected ? NSColor.labelColor : NSColor.secondaryLabelColor;
        [_iconView setTranslatesAutoresizingMaskIntoConstraints:NO];
        [self addSubview:_iconView];

        _label = [NSTextField labelWithString:@""];
        _label.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        _label.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _label.textColor = selected ? NSColor.labelColor : NSColor.secondaryLabelColor;
        [_label setTranslatesAutoresizingMaskIntoConstraints:NO];
        _label.maximumNumberOfLines = 1;
        [_label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:_label];

        _closeButton = [NSButton buttonWithImage:FICloseSymbol() target:nil action:nil];
        _closeButton.bordered = NO;
        _closeButton.imageScaling = NSImageScaleProportionallyDown;
        _closeButton.contentTintColor = NSColor.secondaryLabelColor;
        _closeButton.toolTip = @"Закрыть вкладку";
        _closeButton.alphaValue = selected ? 1.0 : 0.6;
        [_closeButton setTranslatesAutoresizingMaskIntoConstraints:NO];
        [self addSubview:_closeButton];

        [NSLayoutConstraint activateConstraints:@[
            [_iconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:9],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:13],
            [_iconView.heightAnchor constraintEqualToConstant:13],
            [_label.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:6],
            [_label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_closeButton.leadingAnchor constraintEqualToAnchor:_label.trailingAnchor constant:6],
            [_closeButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-7],
            [_closeButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_closeButton.widthAnchor constraintEqualToConstant:14],
            [_closeButton.heightAnchor constraintEqualToConstant:14]
        ]];

        NSClickGestureRecognizer *click =
            [[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(selectTab:)];
        [self addGestureRecognizer:click];
    }
    return self;
}

- (void)layout {
    [super layout];
    self.glass.frame = self.bounds;
}

- (void)setSelected:(BOOL)selected {
    _selected = selected;
    self.label.textColor = selected ? NSColor.labelColor : NSColor.secondaryLabelColor;
    self.iconView.contentTintColor = selected ? NSColor.labelColor : NSColor.secondaryLabelColor;
    self.closeButton.alphaValue = selected ? 1.0 : 0.6;
    if ([self.glass respondsToSelector:NSSelectorFromString(@"setStyle:")]) {
        [self.glass setValue:@(selected ? 1 : 0) forKey:@"style"]; // Clear when active
    }
}

- (void)selectTab:(id)sender {
    NSWindow *host = self.window;
    if (!host || !self.targetWindow) return;
    NSWindowTabGroup *group = host.tabGroup;
    if (group && [group.windows containsObject:self.targetWindow]) {
        group.selectedWindow = self.targetWindow;
    } else {
        [self.targetWindow makeKeyAndOrderFront:nil];
    }
}

@end

@interface FinderiumTabStrip ()
@property (nonatomic, strong) NSMutableArray<FinderiumTabView *> *tabs;
@property (nonatomic, strong) NSButton *plusButton;
@property (nonatomic, strong) NSTimer *timer;
@end

@implementation FinderiumTabStrip

- (NSSize)intrinsicContentSize {
    return NSMakeSize(260, 28);
}

- (instancetype)initWithHostWindow:(NSWindow *)window {
    self = [super initWithFrame:NSMakeRect(0, 0, 480, 28)];
    if (self) {
        _hostWindow = window;
        _tabs = [NSMutableArray array];
        self.layer.masksToBounds = YES;
        self.wantsLayer = YES;
        [self buildPlusButton];
        [self refresh];
        __weak typeof(self) weakSelf = self;
        _timer = [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) {
            FinderiumTabStrip *strong = weakSelf;
            if (!strong || !strong.window) { [t invalidate]; return; }
            FIAttachTabStrip(strong.window);
        }];
    }
    return self;
}

- (void)dealloc {
    [_timer invalidate];
}

- (void)buildPlusButton {
    Class glassClass = NSClassFromString(@"NSGlassEffectView");
    if (glassClass) {
        NSView *glass = [[glassClass alloc] initWithFrame:NSZeroRect];
        if ([glass respondsToSelector:NSSelectorFromString(@"setStyle:")]) {
            [glass setValue:@(0) forKey:@"style"];
        }
        if ([glass respondsToSelector:NSSelectorFromString(@"setCornerRadius:")]) {
            [glass setValue:@(7.0) forKey:@"cornerRadius"];
        }
        glass.autoresizingMask = 0;
        [self addSubview:glass];
        _plusButton = [NSButton buttonWithTitle:@"+" target:self action:@selector(newTab:)];
        _plusButton.bordered = NO;
        _plusButton.font = [NSFont systemFontOfSize:15 weight:NSFontWeightRegular];
        _plusButton.contentTintColor = NSColor.secondaryLabelColor;
        _plusButton.toolTip = @"Новая вкладка";
        [_plusButton setTranslatesAutoresizingMaskIntoConstraints:NO];
        [self addSubview:_plusButton];
        [NSLayoutConstraint activateConstraints:@[
            [_plusButton.leadingAnchor constraintEqualToAnchor:glass.leadingAnchor],
            [_plusButton.trailingAnchor constraintEqualToAnchor:glass.trailingAnchor],
            [_plusButton.topAnchor constraintEqualToAnchor:glass.topAnchor],
            [_plusButton.bottomAnchor constraintEqualToAnchor:glass.bottomAnchor]
        ]];
        objc_setAssociatedObject(self, "finderium.plusGlass", glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    _plusButton = [NSButton buttonWithTitle:@"+" target:self action:@selector(newTab:)];
    _plusButton.bezelStyle = NSBezelStyleCircular;
    _plusButton.bordered = NO;
    _plusButton.font = [NSFont systemFontOfSize:15 weight:NSFontWeightRegular];
    _plusButton.toolTip = @"Новая вкладка";
    [self addSubview:_plusButton];
}

- (NSArray<NSWindow *> *)tabWindows {
    NSWindow *host = self.hostWindow;
    if (!host) return @[];
    NSWindowTabGroup *group = host.tabGroup;
    NSArray<NSWindow *> *windows = group.windows;
    if (windows.count == 0 || ![windows containsObject:host]) return @[host];
    return windows;
}

- (void)refresh {
    NSWindow *host = self.hostWindow;
    if (!host) return;
    FIHideNativeTabBar(host);
    if (!FIFlag(@"tabsEnabled", YES)) {
        for (FinderiumTabView *tab in self.tabs) [tab removeFromSuperview];
        [self.tabs removeAllObjects];
        self.plusButton.hidden = YES;
        return;
    }
    self.plusButton.hidden = NO;

    NSArray<NSWindow *> *windows = [self tabWindows];
    NSWindow *selected = host.tabGroup ? host.tabGroup.selectedWindow : host;

    while (self.tabs.count > windows.count) {
        [[self.tabs lastObject] removeFromSuperview];
        [self.tabs removeLastObject];
    }
    while (self.tabs.count < windows.count) {
        FinderiumTabView *tab = [[FinderiumTabView alloc] initWithWindow:windows[self.tabs.count] selected:NO];
        [self addSubview:tab];
        [self.tabs addObject:tab];
    }

    for (NSUInteger i = 0; i < windows.count; i++) {
        NSWindow *window = windows[i];
        FinderiumTabView *tab = self.tabs[i];
        tab.targetWindow = window;
        NSString *title = window.title.length ? window.title : @"Finder";
        tab.label.stringValue = title;
        tab.selected = (window == selected);
        tab.closeButton.hidden = windows.count < 2;
    }

    [self layoutTabs];
    [self writeStatus];
}

- (BOOL)compact {
    return FIFlag(@"compactTabs", NO);
}

- (void)layoutTabs {
    CGFloat height = self.compact ? 22.0 : 26.0;
    CGFloat y = (NSHeight(self.bounds) - height) / 2.0;
    CGFloat gap = 4.0;
    CGFloat plusWidth = 24.0;
    CGFloat inset = 8.0;
    CGFloat available = NSWidth(self.bounds) - inset * 2.0 - plusWidth - gap;
    NSUInteger count = self.tabs.count;
    if (count == 0) return;

    // Every tab fits inside the strip: widths shrink as tabs are added.
    CGFloat width = available / (CGFloat)count - gap;
    width = MIN(240.0, MAX(52.0, width));
    CGFloat total = (CGFloat)count * width + (CGFloat)(count - 1) * gap;
    if (total > available) width = MAX(28.0, (available - (CGFloat)(count - 1) * gap) / (CGFloat)count);

    CGFloat x = inset;
    BOOL showClose = width >= 62.0;
    BOOL showLabel = width >= 78.0;
    BOOL showIcon = width >= 46.0;
    for (FinderiumTabView *tab in self.tabs) {
        tab.frame = NSMakeRect(x, y, width, height);
        tab.closeButton.action = @selector(closeTab:);
        tab.closeButton.target = self;
        [tab.closeButton setTag:(NSInteger)[self.tabs indexOfObject:tab]];
        tab.closeButton.hidden = !showClose || self.tabs.count < 2;
        tab.label.hidden = !showLabel;
        tab.iconView.hidden = !showIcon;
        x += width + gap;
    }
    NSRect plus = NSMakeRect(x, y, plusWidth, height);
    if (NSMaxX(plus) > NSWidth(self.bounds) - inset) {
        plus.origin.x = NSWidth(self.bounds) - inset - plusWidth;
    }
    self.plusButton.frame = plus;
    NSView *glass = objc_getAssociatedObject(self, "finderium.plusGlass");
    if (glass) glass.frame = plus;
}

- (void)layout {
    [super layout];
    [self layoutTabs];
}

- (void)closeTab:(NSButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.tabs.count) return;
    NSWindow *window = self.tabs[(NSUInteger)index].targetWindow;
    dispatch_async(dispatch_get_main_queue(), ^{ [window performClose:nil]; });
}

- (void)newTab:(id)sender {
    NSWindow *host = self.hostWindow;
    id controller = host.windowController;
    SEL selector = NSSelectorFromString(@"newWindowForTab:");
    if (controller && [controller respondsToSelector:selector]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [controller performSelector:selector withObject:nil];
#pragma clang diagnostic pop
        return;
    }
    [NSApp sendAction:selector to:nil from:self];
}

- (void)writeStatus {
    NSWindow *host = self.hostWindow;
    NSRect inWindow = self.window ? [self convertRect:self.bounds toView:nil] : NSZeroRect;
    NSRect frame = host ? host.frame : NSZeroRect;
    NSString *status = [NSString stringWithFormat:
        @"pid=%d version=%@ tabs=%lu dual=%d strip=%.0fx%.0f@%.0f,%.0f win=%.0fx%.0f tabbar=%d\n",
        getpid(), @"1.2", (unsigned long)self.tabs.count,
        [FinderiumDualMode isDualForWindow:host] ? 1 : 0,
        NSWidth(inWindow), NSHeight(inWindow), NSMinX(inWindow), NSMinY(inWindow),
        NSWidth(frame), NSHeight(frame), FIHiddenTabBarCount];
    status = [status stringByAppendingFormat:@"layout: %@\n", FIWindowLayoutReport(host)];
    [status writeToFile:FIStatusPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

@end
