#import "FinderiumTweak.h"
#import <objc/runtime.h>

/// Compact control row under the tabs: back, forward, folder name, view modes
/// and search. Every button uses Finder's own menu command, so behaviour stays
/// native (undo, history, selection).

static NSButton *FIChromeButton(NSString *symbol, NSString *tooltip, id target, SEL action) {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip];
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:FIGeometry().toolbarIconSize weight:NSFontWeightRegular];
    NSImage *small = [image imageWithSymbolConfiguration:config];
    NSButton *button = [NSButton buttonWithImage:small ?: image target:target action:action];
    button.bordered = YES;
    button.bezelStyle = NSBezelStyleGlass;
    button.imageScaling = NSImageScaleProportionallyDown;
    button.contentTintColor = NSColor.secondaryLabelColor;
    button.toolTip = tooltip;
    NSLayoutConstraint *width=[button.widthAnchor constraintEqualToConstant:FIGeometry().controlRadius*2];
    width.identifier=@"FinderiumChromeButtonWidth";
    width.active=YES;
    [button.heightAnchor constraintEqualToConstant:FIGeometry().controlHeight].active = YES;
    return button;
}

@interface FinderiumChromeBar ()
@property (nonatomic, weak) NSWindow *hostWindow;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSStackView *leftGroup;
@property (nonatomic, strong) NSStackView *rightGroup;
@end

@implementation FinderiumChromeBar

- (instancetype)initWithHostWindow:(NSWindow *)window {
    self = [super initWithFrame:NSMakeRect(0, 0, 400, FIGeometry().toolbarHeight)];
    if (self) {
        _hostWindow = window;

        NSVisualEffectView *background = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        background.material = NSVisualEffectMaterialHeaderView;
        background.blendingMode = NSVisualEffectBlendingModeWithinWindow;
        background.state = NSVisualEffectStateActive;
        background.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:background];

        NSButton *back = FIChromeButton(@"chevron.left", FIText(@"Back", @"Назад"), self, @selector(goBack:));
        NSButton *forward = FIChromeButton(@"chevron.right", FIText(@"Forward", @"Вперёд"), self, @selector(goForward:));
        _leftGroup = [NSStackView stackViewWithViews:@[back, forward]];
        _leftGroup.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _leftGroup.spacing = 2;
        _leftGroup.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_leftGroup];

        _titleLabel = [NSTextField labelWithString:@""];
        _titleLabel.font = [NSFont systemFontOfSize:FIGeometry().titleFontSize weight:NSFontWeightSemibold];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _titleLabel.maximumNumberOfLines = 1;
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                             forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:_titleLabel];

        NSButton *icons = FIChromeButton(@"square.grid.2x2", FIText(@"Icons", @"Значки"), self, @selector(viewIcons:));
        NSButton *list = FIChromeButton(@"list.bullet", FIText(@"List", @"Список"), self, @selector(viewList:));
        NSButton *columns = FIChromeButton(@"rectangle.split.3x1", FIText(@"Columns", @"Колонки"), self, @selector(viewColumns:));
        NSButton *gallery = FIChromeButton(@"rectangle.inset.filled", FIText(@"Gallery", @"Галерея"), self, @selector(viewGallery:));
        NSButton *search = FIChromeButton(@"magnifyingglass", FIText(@"Search", @"Поиск"), self, @selector(search:));
        _rightGroup = [NSStackView stackViewWithViews:@[icons, list, columns, gallery, search]];
        _rightGroup.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _rightGroup.spacing = 2;
        _rightGroup.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_rightGroup];

        [NSLayoutConstraint activateConstraints:@[
            [_leftGroup.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:FIGeometry().toolbarPadding],
            [_leftGroup.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_rightGroup.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-FIGeometry().toolbarPadding],
            [_rightGroup.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_titleLabel.leadingAnchor constraintEqualToAnchor:_leftGroup.trailingAnchor constant:FIGeometry().groupSpacing],
            [_titleLabel.firstBaselineAnchor constraintEqualToAnchor:self.centerYAnchor constant:-(_titleLabel.font.ascender+_titleLabel.font.descender)/2],
            [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_rightGroup.leadingAnchor
                                                                constant:-FIGeometry().groupSpacing]
        ]];
    }
    return self;
}

- (void)layout {
    CGFloat width=MIN(FIGeometry().controlHeight,MAX(24,(NSWidth(self.bounds)-80)/7));
    NSArray *buttons=[self.leftGroup.arrangedSubviews arrayByAddingObjectsFromArray:self.rightGroup.arrangedSubviews];
    for (NSView *button in buttons) for (NSLayoutConstraint *constraint in button.constraints)
        if ([constraint.identifier isEqual:@"FinderiumChromeButtonWidth"] && fabs(constraint.constant-width)>.1) constraint.constant=width;
    [super layout];
    FIApplyToolbarIconScale(self, FIToolbarIconScale());
}

- (void)refresh {
    FIApplyToolbarIconScale(self, FIToolbarIconScale());
    NSArray *titles = @[FIText(@"Back", @"Назад"), FIText(@"Forward", @"Вперёд"),
        FIText(@"Icons", @"Значки"), FIText(@"List", @"Список"), FIText(@"Columns", @"Колонки"),
        FIText(@"Gallery", @"Галерея"), FIText(@"Search", @"Поиск")];
    NSArray *buttons = [self.leftGroup.arrangedSubviews arrayByAddingObjectsFromArray:self.rightGroup.arrangedSubviews];
    for (NSUInteger index = 0; index < MIN(titles.count, buttons.count); index++) {
        NSButton *button = buttons[index];
        button.toolTip = titles[index];
        [button setAccessibilityLabel:titles[index]];
    }
    NSWindow *host = self.hostWindow;
    if (!host) return;
    NSString *title = host.title.length ? host.title : @"Finder";
    if (![self.titleLabel.stringValue isEqualToString:title]) self.titleLabel.stringValue = title;
}

- (void)goBack:(id)sender {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    if (!FIPerformMenuItemKey(@",") && !FIPerformMenuItemKey(@"[")) {
        FIPerformMenuItemKey(@"\u2190");
    }
}

- (void)goForward:(id)sender {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    if (!FIPerformMenuItemKey(@".") && !FIPerformMenuItemKey(@"]")) {
        FIPerformMenuItemKey(@"\u2192");
    }
}

- (void)viewIcons:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; FIPerformMenuItemKey(@"1"); }
- (void)viewList:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; FIPerformMenuItemKey(@"2"); }
- (void)viewColumns:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; FIPerformMenuItemKey(@"3"); }
- (void)viewGallery:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; FIPerformMenuItemKey(@"4"); }

- (void)search:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; FIPerformMenuItemKey(@"f"); }

@end
