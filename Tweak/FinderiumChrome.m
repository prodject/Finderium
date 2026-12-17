#import "FinderiumTweak.h"
#import <objc/runtime.h>

static NSMenuItem *FIHistoryMenuItem(NSMenu *menu, SEL action) {
    [menu update];
    for (NSMenuItem *item in menu.itemArray) {
        if (item.isHidden) continue;
        if (item.action==action && item.isEnabled) return item;
        if (item.submenu) {
            NSMenuItem *found=FIHistoryMenuItem(item.submenu,action);
            if (found) return found;
        }
    }
    return nil;
}

// Pane-local Finder controls, grouped in the same native glass capsules as
// the single-window toolbar. Original controls remain owned by AppKit.
@interface FinderiumPaneToolbarButton : NSButton
@end
@implementation FinderiumPaneToolbarButton
- (void)drawRect:(NSRect)dirtyRect {
    if (self.state==NSControlStateValueOn || self.highlighted) {
        [[NSColor.labelColor colorWithAlphaComponent:.12] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,1,2)
            xRadius:FIGeometry().controlRadius-2 yRadius:FIGeometry().controlRadius-2] fill];
    }
    [super drawRect:dirtyRect];
}
@end

static NSButton *FIChromeButton(NSString *symbol, NSString *tooltip, id target, SEL action) {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip];
    NSImageSymbolConfiguration *config =
        [NSImageSymbolConfiguration configurationWithPointSize:FIGeometry().toolbarIconSize weight:NSFontWeightRegular];
    NSImage *small = [image imageWithSymbolConfiguration:config];
    NSButton *button = [FinderiumPaneToolbarButton buttonWithImage:small ?: image target:target action:action];
    button.translatesAutoresizingMaskIntoConstraints=NO;
    button.bordered = NO;
    button.bezelStyle = NSBezelStyleGlass;
    button.imageScaling = NSImageScaleProportionallyDown;
    button.contentTintColor = NSColor.labelColor;
    button.toolTip = tooltip;
    NSLayoutConstraint *width=[button.widthAnchor constraintEqualToConstant:FIGeometry().controlRadius*2];
    width.identifier=@"FinderiumChromeButtonWidth";
    width.active=YES;
    [button.heightAnchor constraintEqualToConstant:FIGeometry().controlHeight].active = YES;
    return button;
}

// A hidden overflow item must not leave NSStackView's detached-view sizing
// behind when it returns. Lay out this small, variable group explicitly.
@interface FinderiumPaneActionGroup : NSView
@property (nonatomic, copy) NSArray<NSButton *> *arrangedSubviews;
@end
@implementation FinderiumPaneActionGroup
- (void)layout {
    [super layout];
    NSMutableArray<NSButton *> *visible=[NSMutableArray array];
    for (NSButton *button in self.arrangedSubviews) if (!button.hidden) [visible addObject:button];
    CGFloat width=visible.count ? MAX(0,(NSWidth(self.bounds)-8-2*(visible.count-1))/visible.count) : 0;
    CGFloat x=4;
    for (NSButton *button in visible) {
        button.frame=NSMakeRect(x,0,width,NSHeight(self.bounds)); x+=width+2;
    }
}
@end

@interface FinderiumChromeBar () <NSSearchFieldDelegate>
@property (nonatomic, weak) NSWindow *hostWindow;
@property (nonatomic, strong) NSArray<NSToolbarItem *> *nativeItems;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSStackView *leftGroup;
@property (nonatomic, strong) NSStackView *rightGroup;
@property (nonatomic, strong) NSGlassEffectView *navigationGlass;
@property (nonatomic, strong) NSGlassEffectView *toolsGlass;
@property (nonatomic, strong) NSGlassEffectView *actionsGlass;
@property (nonatomic, strong) FinderiumPaneActionGroup *actionsGroup;
@property (nonatomic, strong) NSMapTable<NSButton *, NSToolbarItem *> *nativeActions;
@property (nonatomic, strong) NSSearchField *searchField;
@property (nonatomic, strong) NSButton *searchButton;
@property (nonatomic, strong) NSButton *overflowButton;
@property (nonatomic) BOOL searching;
@end

@implementation FinderiumChromeBar

- (instancetype)initWithHostWindow:(NSWindow *)window {
    self = [super initWithFrame:NSMakeRect(0, 0, 400, FIGeometry().toolbarHeight)];
    if (self) {
        _hostWindow = window;
        _nativeItems=[window.toolbar.items copy];

        NSButton *back = FIChromeButton(@"chevron.left", FIText(@"Back", @"Назад"), self, @selector(goBack:));
        NSButton *forward = FIChromeButton(@"chevron.right", FIText(@"Forward", @"Вперёд"), self, @selector(goForward:));
        back.identifier=@"FinderiumPaneBack"; forward.identifier=@"FinderiumPaneForward";
        _leftGroup = [NSStackView stackViewWithViews:@[back, forward]];
        _leftGroup.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _leftGroup.spacing = 2;
        _leftGroup.translatesAutoresizingMaskIntoConstraints = YES;
        _navigationGlass=[NSGlassEffectView new];
        _navigationGlass.cornerRadius=FIGeometry().controlRadius;
        _navigationGlass.effectIsInteractive=YES;
        _navigationGlass.contentView=_leftGroup;
        [self addSubview:_navigationGlass];

        _titleLabel = [NSTextField labelWithString:@""];
        _titleLabel.font = [NSFont systemFontOfSize:FIGeometry().titleFontSize weight:NSFontWeightSemibold];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _titleLabel.maximumNumberOfLines = 1;
        _titleLabel.translatesAutoresizingMaskIntoConstraints = YES;
        [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                             forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:_titleLabel];

        NSButton *icons = FIChromeButton(@"square.grid.2x2", FIText(@"Icons", @"Значки"), self, @selector(viewIcons:));
        NSButton *list = FIChromeButton(@"list.bullet", FIText(@"List", @"Список"), self, @selector(viewList:));
        NSButton *columns = FIChromeButton(@"rectangle.split.3x1", FIText(@"Columns", @"Колонки"), self, @selector(viewColumns:));
        NSButton *gallery = FIChromeButton(@"rectangle.inset.filled", FIText(@"Gallery", @"Галерея"), self, @selector(viewGallery:));
        NSButton *search = FIChromeButton(@"magnifyingglass", FIText(@"Search", @"Поиск"), self, @selector(search:));
        _searchButton=search;
        [NSLayoutConstraint deactivateConstraints:search.constraints];
        search.translatesAutoresizingMaskIntoConstraints=YES;
        [self addSubview:search];
        for (NSButton *button in @[icons,list,columns,gallery]) [button setButtonType:NSButtonTypeToggle];
        _rightGroup = [NSStackView stackViewWithViews:@[icons, list, columns, gallery]];
        _rightGroup.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _rightGroup.spacing = 2;
        _rightGroup.translatesAutoresizingMaskIntoConstraints = YES;
        _toolsGlass=[NSGlassEffectView new];
        _toolsGlass.cornerRadius=FIGeometry().controlRadius;
        _toolsGlass.effectIsInteractive=YES;
        _toolsGlass.contentView=_rightGroup;
        [self addSubview:_toolsGlass];
        _searchField=[[NSSearchField alloc] initWithFrame:NSZeroRect];
        _searchField.placeholderString=FIText(@"Search",@"Поиск");
        _searchField.delegate=self;
        _searchField.target=self; _searchField.action=@selector(searchChanged:);
        _searchField.sendsSearchStringImmediately=YES;
        _searchField.hidden=YES;
        [self addSubview:_searchField];
        _nativeActions=[NSMapTable strongToStrongObjectsMapTable];
        NSMutableArray *actions=[NSMutableArray array];
        for (NSToolbarItem *item in self.nativeItems) {
            NSString *identifier=item.itemIdentifier;
            if ([identifier isEqual:@"com.apple.finder.BACK"] || [identifier isEqual:@"com.apple.finder.SWCH"] ||
                [identifier isEqual:@"views"] || [identifier isEqual:@"folder"] || [identifier isEqual:@"com.apple.finder.TITLE"] ||
                [identifier hasPrefix:@"NSToolbar"] || [item isKindOfClass:NSSearchToolbarItem.class]) continue;
            NSControl *control=[self nativeControl:item.view];
            if (!control || [control isKindOfClass:NSTextField.class]) continue;
            NSImage *image=[control isKindOfClass:NSButton.class] ? ((NSButton *)control).image ?: item.image : item.image;
            if ([control isKindOfClass:NSSegmentedControl.class] && ((NSSegmentedControl *)control).segmentCount)
                image=[(NSSegmentedControl *)control imageForSegment:0] ?: image;
            // Finder Sync extensions can leave an anonymous empty popup in
            // the toolbar. A fallback ellipsis would advertise a dead action
            // and duplicate Finder's real Action menu (also in overflow).
            if (!image && !item.label.length) continue;
            NSMenu *menu=[control isKindOfClass:NSPopUpButton.class] ? ((NSPopUpButton *)control).menu : control.menu;
            if (!control.action && !menu) continue;
            NSButton *button=FIChromeButton(@"ellipsis",item.label,self,@selector(nativeAction:));
            if (image) button.image=image;
            [actions addObject:button]; [_nativeActions setObject:item forKey:button];
        }
        _overflowButton=FIChromeButton(@"ellipsis",FIText(@"More",@"Ещё"),self,@selector(showOverflow:));
        if (actions.count) [actions addObject:_overflowButton];
        _actionsGroup=[FinderiumPaneActionGroup new];
        _actionsGroup.arrangedSubviews=actions;
        for (NSButton *button in actions) {
            [NSLayoutConstraint deactivateConstraints:button.constraints];
            button.translatesAutoresizingMaskIntoConstraints=YES;
            button.autoresizingMask=NSViewNotSizable;
            [_actionsGroup addSubview:button];
        }
        _actionsGlass=[NSGlassEffectView new];
        _actionsGlass.cornerRadius=FIGeometry().controlRadius;
        _actionsGlass.effectIsInteractive=YES;
        _actionsGlass.contentView=_actionsGroup;
        [self addSubview:_actionsGlass];


    }
    return self;
}

- (void)drawRect:(NSRect)dirtyRect { FIDrawToolbarSurface(self); }

- (void)layout {
    [super layout];
    CGFloat padding=FIGeometry().toolbarPadding;
    CGFloat width=MIN(36,MAX(24,(NSWidth(self.bounds)-100)/(self.nativeActions.count ? 8 : 7)));
    CGFloat height=FIGeometry().controlHeight;
    CGFloat y=(NSHeight(self.bounds)-height)/2;
    NSArray *buttons=[[self.leftGroup.arrangedSubviews arrayByAddingObjectsFromArray:self.rightGroup.arrangedSubviews] arrayByAddingObjectsFromArray:self.actionsGroup.arrangedSubviews];
    for (NSView *button in buttons) for (NSLayoutConstraint *constraint in button.constraints)
        if ([constraint.identifier isEqual:@"FinderiumChromeButtonWidth"]) constraint.constant=width;
    CGFloat leftWidth=width*2+10, rightWidth=width*4+14;
    BOOL wide=NSWidth(self.bounds)>=620;
    BOOL field=wide || self.searching;
    self.searchField.hidden=!field; self.searchButton.hidden=field;
    CGFloat searchWidth=field ? (wide ? MIN(170,NSWidth(self.bounds)*.23) : MAX(100,NSWidth(self.bounds)-leftWidth-padding*3)) : 32;
    CGFloat searchX=NSWidth(self.bounds)-padding-searchWidth;
    self.searchField.frame=NSMakeRect(searchX,y,searchWidth,height);
    self.searchButton.frame=NSMakeRect(searchX,y,32,height);
    NSUInteger actionCount=self.nativeActions.count;
    CGFloat actionWidth=actionCount ? actionCount*(width+2)+6 : 0;
    BOOL overflow=actionCount && (!wide || actionWidth>searchX-padding-leftWidth-rightWidth-32);
    for (NSButton *button in self.nativeActions) button.hidden=overflow;
    self.overflowButton.hidden=!overflow;
    if (overflow) actionWidth=width+8;
    self.actionsGlass.hidden=actionCount==0 || (self.searching && !wide);
    self.actionsGlass.frame=NSMakeRect(searchX-actionWidth-8,y,actionWidth,height);
    self.actionsGroup.frame=self.actionsGlass.bounds;
    self.actionsGroup.needsLayout=YES;
    [self.actionsGroup layoutSubtreeIfNeeded];
    self.navigationGlass.frame=NSMakeRect(padding,y,leftWidth,height);
    self.toolsGlass.hidden=self.searching && !wide;
    self.toolsGlass.frame=NSMakeRect(MAX(padding+leftWidth+4,searchX-actionWidth-(actionWidth ? 16 : 8)-rightWidth),y,rightWidth,height);
    self.leftGroup.frame=NSInsetRect(self.navigationGlass.bounds,4,0);
    self.rightGroup.frame=NSInsetRect(self.toolsGlass.bounds,4,0);
    CGFloat titleX=NSMaxX(self.navigationGlass.frame)+8;
    self.titleLabel.frame=FICenteredLabelFrame(self.titleLabel,titleX,NSMidY(self.bounds),
        MAX(0,NSMinX(self.toolsGlass.frame)-titleX-8));
    self.titleLabel.hidden=self.searching && !wide;
    FIApplyToolbarIconScale(self, FIToolbarIconScale());
}

// Dispatch the original Finder control with its original sender and target.
// A key-equivalent lookup is unsafe here: Command-comma opens Settings.
- (BOOL)invokeNativeItem:(NSArray<NSString *> *)identifiers segment:(NSInteger)segment {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    for (NSToolbarItem *item in self.nativeItems) {
        if (![identifiers containsObject:item.itemIdentifier]) continue;
        NSMutableArray<NSView *> *views=[NSMutableArray array];
        if (item.view) [views addObject:item.view];
        while (views.count) {
            NSView *view=views.lastObject; [views removeLastObject];
            if ([view isKindOfClass:NSSegmentedControl.class]) {
                NSSegmentedControl *control=(NSSegmentedControl *)view;
                if (segment>=0 && segment<control.segmentCount && control.action &&
                    control.enabled && [control isEnabledForSegment:segment]) {
                    NSSegmentedCell *cell=(NSSegmentedCell *)control.cell;
                    NSSegmentSwitchTracking tracking=cell.trackingMode;
                    NSInteger selected=control.selectedSegment;
                    // Momentary cells report -1 outside mouse tracking. Expose
                    // the requested segment for the synchronous native action.
                    if (tracking==NSSegmentSwitchTrackingMomentary) cell.trackingMode=NSSegmentSwitchTrackingSelectOne;
                    @try {
                        control.selectedSegment=segment;
                        return [control sendAction:control.action to:control.target];
                    } @finally {
                        if (tracking==NSSegmentSwitchTrackingMomentary) {
                            control.selectedSegment=selected;
                            cell.trackingMode=tracking;
                        }
                    }
                }
            } else if ([view isKindOfClass:NSButton.class] && segment<=0) {
                NSButton *button=(NSButton *)view;
                if (button.enabled && button.action) return [button sendAction:button.action to:button.target];
            }
            [views addObjectsFromArray:view.subviews];
        }
    }
    return NO;
}

- (void)refresh {
    self.needsDisplay=YES;
    self.needsLayout=YES;
    FIApplyToolbarIconScale(self, FIToolbarIconScale());
    NSArray *titles = @[FIText(@"Back", @"Назад"), FIText(@"Forward", @"Вперёд"),
        FIText(@"Icons", @"Значки"), FIText(@"List", @"Список"), FIText(@"Columns", @"Колонки"),
        FIText(@"Gallery", @"Галерея"), FIText(@"Search", @"Поиск")];
    NSArray *buttons = [[self.leftGroup.arrangedSubviews arrayByAddingObjectsFromArray:self.rightGroup.arrangedSubviews] arrayByAddingObject:self.searchButton];
    for (NSUInteger index = 0; index < MIN(titles.count, buttons.count); index++) {
        NSButton *button = buttons[index];
        button.toolTip = titles[index];
        [button setAccessibilityLabel:titles[index]];
    }
    NSWindow *host = self.hostWindow;
    if (!host) return;
    for (NSToolbarItem *item in self.nativeItems) {
        NSControl *source=[self nativeControl:item.view];
        if (([item.itemIdentifier isEqual:@"com.apple.finder.SWCH"] || [item.itemIdentifier isEqual:@"views"]) && [source isKindOfClass:NSSegmentedControl.class]) {
            NSInteger selected=((NSSegmentedControl *)source).selectedSegment;
            for (NSUInteger i=0;i<self.rightGroup.arrangedSubviews.count;i++)
                ((NSButton *)self.rightGroup.arrangedSubviews[i]).state=(NSInteger)i==selected ? NSControlStateValueOn : NSControlStateValueOff;
        }
    }
    NSString *title = host.title.length ? host.title : @"Finder";
    if (![self.titleLabel.stringValue isEqualToString:title]) self.titleLabel.stringValue = title;
}

- (void)goBack:(id)sender {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    // Finder's cmdBack: responder command is pane-aware. Replaying a hidden
    // TToolbarController's backForwardClicked: can mutate the source window.
    NSMenuItem *item=FIHistoryMenuItem(NSApp.mainMenu,NSSelectorFromString(@"cmdBack:"));
    if (item) [NSApp sendAction:item.action to:item.target from:item];
}

- (void)goForward:(id)sender {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    NSMenuItem *item=FIHistoryMenuItem(NSApp.mainMenu,NSSelectorFromString(@"cmdForward:"));
    if (item) [NSApp sendAction:item.action to:item.target from:item];
}

- (void)viewIcons:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; if (![self invokeNativeItem:@[@"com.apple.finder.SWCH",@"views"] segment:0]) FIPerformMenuItemKey(@"1"); }
- (void)viewList:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; if (![self invokeNativeItem:@[@"com.apple.finder.SWCH",@"views"] segment:1]) FIPerformMenuItemKey(@"2"); }
- (void)viewColumns:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; if (![self invokeNativeItem:@[@"com.apple.finder.SWCH",@"views"] segment:2]) FIPerformMenuItemKey(@"3"); }
- (void)viewGallery:(id)sender { [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow]; if (![self invokeNativeItem:@[@"com.apple.finder.SWCH",@"views"] segment:3]) FIPerformMenuItemKey(@"4"); }

- (NSControl *)nativeControl:(NSView *)view {
    if ([view isKindOfClass:NSControl.class]) return (NSControl *)view;
    for (NSView *child in view.subviews) {
        NSControl *control=[self nativeControl:child];
        if (control) return control;
    }
    return nil;
}
- (void)showOverflow:(NSButton *)sender {
    NSMenu *menu=[NSMenu new];
    for (NSButton *button in self.actionsGroup.arrangedSubviews) {
        NSToolbarItem *native=[self.nativeActions objectForKey:button];
        if (!native) continue;
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:native.label ?: @"" action:@selector(overflowAction:) keyEquivalent:@""];
        item.target=self; item.image=button.image; item.representedObject=native;
        [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,NSHeight(sender.bounds)) inView:sender];
}
- (void)overflowAction:(NSMenuItem *)sender {
    [self invokeNativeActionItem:sender.representedObject anchor:self.overflowButton];
}
- (void)nativeAction:(NSButton *)sender {
    [self invokeNativeActionItem:[self.nativeActions objectForKey:sender] anchor:sender];
}
- (void)invokeNativeActionItem:(NSToolbarItem *)item anchor:(NSButton *)sender {

    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    NSControl *control=[self nativeControl:item.view];
    NSMenu *menu=[control isKindOfClass:NSPopUpButton.class] ? ((NSPopUpButton *)control).menu : control.menu;
    if (menu) {
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,NSHeight(sender.bounds)) inView:sender];
    } else if (control.enabled && control.action) {
        // Popovers must anchor to the visible pane button, not the hidden toolbar.
        if ([control isKindOfClass:NSSegmentedControl.class])
            [self invokeNativeItem:@[item.itemIdentifier] segment:0];
        else [NSApp sendAction:control.action to:control.target from:sender];
    }
}
- (void)search:(id)sender {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    self.searching=YES; self.needsLayout=YES;
    [self layoutSubtreeIfNeeded];
    [self.window makeFirstResponder:self.searchField];
}
- (void)controlTextDidBeginEditing:(NSNotification *)notification {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    [self.window makeFirstResponder:self.searchField];
}
- (void)searchChanged:(NSSearchField *)sender {
    [FinderiumDualMode activatePaneForSourceWindow:self.hostWindow];
    for (NSToolbarItem *item in self.nativeItems) {
        NSSearchField *field=[item isKindOfClass:NSSearchToolbarItem.class] ? ((NSSearchToolbarItem *)item).searchField : nil;
        if (!field) {
            NSControl *control=[self nativeControl:item.view];
            if ([control isKindOfClass:NSSearchField.class]) field=(NSSearchField *)control;
        }
        if (!field) continue;
        field.stringValue=sender.stringValue;
        if (field.action) [field sendAction:field.action to:field.target];
        break;
    }
    [self.window makeFirstResponder:sender];
    if (!sender.stringValue.length) { self.searching=NO; self.needsLayout=YES; }
}

@end
