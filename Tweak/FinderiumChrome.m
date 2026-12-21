#import "FinderiumTweak.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

#ifdef FINDERIUM_CHROME_TESTING
static void (^FIAddressNavigationHandler)(NSWindow *, NSURL *, void (^)(BOOL));
static void (^FIAddressFolderResolver)(NSWindow *, void (^)(NSURL *));
void FISetAddressNavigationHandlerForTesting(void (^handler)(NSWindow *, NSURL *, void (^)(BOOL))) {
    FIAddressNavigationHandler = [handler copy];
}
void FISetAddressFolderResolverForTesting(void (^handler)(NSWindow *, void (^)(NSURL *))) {
    FIAddressFolderResolver = [handler copy];
}
#endif

BOOL FINavigateToFolder(NSWindow *source, NSURL *url, void (^completion)(BOOL)) {
    if (!FIIsFolderWindow(source) || !url.isFileURL || source.attachedSheet) return NO;
    [FinderiumDualMode activatePaneForSourceWindow:source];
#ifdef FINDERIUM_CHROME_TESTING
    if (FIAddressNavigationHandler) { FIAddressNavigationHandler(source,url,completion); return YES; }
    return NO; // Tests never send Apple events to the user's Finder.
#else
    // Address a particular Finder window, never whichever window is frontmost.
    // Finder performs navigation/history itself; paths remain argv data.
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[@"-e", @"on run argv\n tell application \"Finder\"\n set target of Finder window id (item 1 of argv as integer) to (POSIX file (item 2 of argv) as alias)\n end tell\nend run",
        [NSString stringWithFormat:@"%ld",(long)source.windowNumber], url.path];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.terminationHandler = ^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(finished.terminationStatus == 0); });
    };
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) { task.terminationHandler = nil; return NO; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (task.running) [task terminate];
    });
    return YES;
#endif
}

static void FIResolveAddressFolder(NSWindow *source, void (^completion)(NSURL *)) {
    NSURL *url = [FinderiumDualMode folderURLForSourceWindow:source];
    if (url) { completion(url); return; }
#ifdef FINDERIUM_CHROME_TESTING
    if (FIAddressFolderResolver) FIAddressFolderResolver(source,completion);
    else completion(nil);
#else
    if (!FIIsFolderWindow(source)) { completion(nil); return; }
    [FinderiumDualMode activatePaneForSourceWindow:source];
    NSTask *task = [NSTask new];
    NSPipe *output = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[@"-e", @"on run argv\n tell application \"Finder\" to return POSIX path of (target of Finder window id (item 1 of argv as integer) as alias)\nend run",
        [NSString stringWithFormat:@"%ld",(long)source.windowNumber]];
    task.standardOutput = output;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.terminationHandler = ^(NSTask *finished) {
        NSData *bytes = [output.fileHandleForReading readDataToEndOfFile];
        NSString *path = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
        if ([path hasSuffix:@"\n"]) path = [path substringToIndex:path.length-1];
        NSURL *resolved = finished.terminationStatus==0 && path.isAbsolutePath ? [NSURL fileURLWithPath:path isDirectory:YES] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(resolved); });
    };
    if (![task launchAndReturnError:NULL]) { task.terminationHandler = nil; completion(nil); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if (task.running) [task terminate];
    });
#endif
}

// Glass is a background, not the owner of the input hierarchy. Its private
// content layout is deferred and must not determine control frames or hits.
@interface FinderiumAddressGlass : NSGlassEffectView
@end
@implementation FinderiumAddressGlass
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@interface FinderiumAddressBar ()
@property (nonatomic, strong) NSGlassEffectView *surface;
@property (nonatomic, strong) NSImageView *icon;
@property (nonatomic, strong) NSTextField *field;
@property (nonatomic, strong) NSButton *pathButton;
@property (nonatomic, copy) NSURL *folderURL;
@property (nonatomic) BOOL navigating;
@property (nonatomic) BOOL editing;
@property (nonatomic, strong) NSMutableArray<NSButton *> *crumbs;
@property (nonatomic, strong) NSButton *overflowButton;
- (void)beginEditing;
- (void)navigateToURL:(NSURL *)url;
- (void)layoutBreadcrumbs;
@end

@interface FinderiumAddressCrumb : NSButton
@property (nonatomic, copy) NSURL *folderURL;
@property (nonatomic, strong) NSTrackingArea *hoverTracking;
@property (nonatomic) BOOL hovered;
@end
@implementation FinderiumAddressCrumb
- (void)updateHoverAnimated:(BOOL)animated {
    self.wantsLayer=YES;
    self.layer.cornerRadius=6;
    NSColor *color=[NSColor.controlAccentColor colorWithAlphaComponent:self.hovered && self.enabled ? .14 : 0];
    CGColorRef previous=((CALayer *)self.layer.presentationLayer).backgroundColor ?: self.layer.backgroundColor;
    if (animated && previous && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        CABasicAnimation *fade=[CABasicAnimation animationWithKeyPath:@"backgroundColor"];
        fade.fromValue=(__bridge id)previous;
        fade.toValue=(__bridge id)color.CGColor;
        fade.duration=.14;
        fade.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [self.layer addAnimation:fade forKey:@"FinderiumBreadcrumbHover"];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.backgroundColor=color.CGColor;
    [CATransaction commit];
    self.needsDisplay=YES;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverTracking) [self removeTrackingArea:self.hoverTracking];
    self.hoverTracking=[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:self.hoverTracking];
    self.hovered=self.window.isKeyWindow && !self.hidden && NSMouseInRect(
        [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil],self.bounds,self.isFlipped);
    [self updateHoverAnimated:NO];
}
- (void)mouseEntered:(NSEvent *)event { self.hovered=YES; [self updateHoverAnimated:YES]; }
- (void)mouseExited:(NSEvent *)event { self.hovered=NO; [self updateHoverAnimated:YES]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self updateHoverAnimated:NO]; }

// Match a continuous path: native button cells add horizontal title padding.
- (NSSize)intrinsicContentSize {
    return NSMakeSize(ceil([self.title sizeWithAttributes:@{NSFontAttributeName:self.font}].width),26);
}
- (void)drawRect:(NSRect)dirtyRect {
    if (self.highlighted && self.enabled) {
        [[NSColor.controlAccentColor colorWithAlphaComponent:.22] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:6 yRadius:6] fill];
    }
    NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];
    paragraph.lineBreakMode=NSLineBreakByTruncatingMiddle;
    NSColor *color=self.enabled ? (self.highlighted ? NSColor.controlAccentColor : NSColor.labelColor) : NSColor.disabledControlTextColor;
    NSDictionary *attributes=@{NSFontAttributeName:self.font, NSForegroundColorAttributeName:color,
        NSParagraphStyleAttributeName:paragraph};
    CGFloat height=ceil([self.title sizeWithAttributes:attributes].height);
    [self.title drawInRect:NSMakeRect(0,floor((NSHeight(self.bounds)-height)/2),NSWidth(self.bounds),height)
        withAttributes:attributes];
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor]; }
@end

@implementation FinderiumAddressBar
- (instancetype)initWithHostWindow:(NSWindow *)window {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    self.sourceWindow = window;
    self.surface = [[FinderiumAddressGlass alloc] initWithFrame:NSZeroRect];
    self.surface.style = NSGlassEffectViewStyleRegular;
    self.surface.cornerRadius = 11;
    [self addSubview:self.surface];
    self.icon = [NSImageView new];
    self.icon.image = [NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil];
    self.icon.contentTintColor = NSColor.controlAccentColor;
    [self addSubview:self.icon];
    self.field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.field.bordered = NO;
    self.field.bezeled = NO;
    self.field.drawsBackground = NO;
    self.field.focusRingType = NSFocusRingTypeNone;
    self.field.font = [NSFont systemFontOfSize:13];
    self.field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.field.usesSingleLineMode = YES;
    self.field.delegate = self;
    self.field.target = self;
    self.field.action = @selector(navigate:);
    [self addSubview:self.field];
    self.crumbs = [NSMutableArray array];
    self.overflowButton = [NSButton buttonWithTitle:@"…" target:self action:@selector(showAncestors:)];
    self.overflowButton.bordered = NO;
    self.overflowButton.font = self.field.font;
    self.overflowButton.hidden = YES;
    self.overflowButton.toolTip = FIText(@"Parent folders",@"Родительские папки");
    [self addSubview:self.overflowButton];
    self.pathButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"doc.on.doc" accessibilityDescription:nil]
        target:self action:@selector(copyPath:)];
    self.pathButton.bordered = NO;
    self.pathButton.contentTintColor = NSColor.secondaryLabelColor;
    [self addSubview:self.pathButton];
    [self refresh];
    return self;
}
- (void)layout {
    [super layout];
    self.surface.frame = NSMakeRect(8,5,MAX(0,NSWidth(self.bounds)-16),30);
    self.icon.frame = NSMakeRect(18,12,16,16);
    self.pathButton.frame = NSMakeRect(MAX(8,NSWidth(self.bounds)-38),8,26,24);
    self.field.frame = FICenteredLabelFrame(self.field,42,20,MAX(0,NSWidth(self.bounds)-84));
    [self layoutBreadcrumbs];
}
- (void)layoutBreadcrumbs {
    BOOL browsing = !self.editing && self.folderURL.isFileURL;
    self.field.hidden = browsing;
    CGFloat available = MAX(0,NSWidth(self.bounds)-84), total = 0;
    for (NSButton *button in self.crumbs) total += button.intrinsicContentSize.width;
    BOOL overflow = browsing && total > available;
    self.overflowButton.hidden = !overflow;
    self.overflowButton.enabled = !self.navigating;
    self.overflowButton.frame = NSMakeRect(42,7,MIN(24,available),26);
    CGFloat remaining = MAX(0,available-(overflow ? 26 : 0));
    NSInteger start = self.crumbs.count-1;
    CGFloat used = 0;
    for (NSInteger i=self.crumbs.count-1; i>=0; i--) {
        CGFloat width = self.crumbs[i].intrinsicContentSize.width;
        if (i<((NSInteger)self.crumbs.count-1) && used+width>remaining) break;
        start=i; used+=width;
    }
    CGFloat x=42+(overflow ? 26 : 0);
    for (NSUInteger i=0; i<self.crumbs.count; i++) {
        NSButton *button=self.crumbs[i];
        button.hidden = !browsing || (overflow && (NSInteger)i<start);
        button.enabled = !self.navigating;
        if (button.hidden) continue;
        CGFloat width=MIN(button.intrinsicContentSize.width,MAX(0,42+available-x));
        button.frame=NSMakeRect(x,7,width,26);
        x+=width;
    }
}
- (void)beginEditing {
    if (self.navigating || self.editing) return;
    self.editing=YES;
    [self layoutBreadcrumbs];
    [self.window makeFirstResponder:self.field];
    [self.field selectText:nil];
    self.editing=YES;
    [self layoutBreadcrumbs];
}
- (void)mouseDown:(NSEvent *)event { [self beginEditing]; }
- (void)controlTextDidBeginEditing:(NSNotification *)notification {
    self.editing=YES; [self layoutBreadcrumbs];
}
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)editor {
    self.editing=NO;
    __weak FinderiumAddressBar *weakSelf=self;
    dispatch_async(dispatch_get_main_queue(), ^{
        FinderiumAddressBar *bar=weakSelf;
        if (bar && !bar.field.currentEditor) [bar refresh];
    });
    return YES;
}
- (void)controlTextDidEndEditing:(NSNotification *)notification {
    self.editing=NO; [self refresh];
}
- (void)openCrumb:(FinderiumAddressCrumb *)sender { [self navigateToURL:sender.folderURL]; }
- (void)openAncestor:(NSMenuItem *)sender { [self navigateToURL:sender.representedObject]; }
- (void)showAncestors:(id)sender {
    NSMenu *menu=[NSMenu new];
    for (FinderiumAddressCrumb *button in self.crumbs) {
        if (!button.hidden) continue;
        NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:button.folderURL.path action:@selector(openAncestor:) keyEquivalent:@""];
        item.target=self; item.representedObject=button.folderURL;
        [menu addItem:item];
    }
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,0) inView:self.overflowButton];
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)drawRect:(NSRect)dirtyRect { FIDrawToolbarSurface(self); }
- (void)refresh {
    if (!self.field.currentEditor) self.editing=NO;
    NSURL *url = [FinderiumDualMode folderURLForSourceWindow:self.sourceWindow];
    if (![self.folderURL isEqual:url]) {
        for (NSButton *button in self.crumbs) [button removeFromSuperview];
        [self.crumbs removeAllObjects];
        NSURL *prefix=[NSURL fileURLWithPath:@"/" isDirectory:YES];
        NSArray<NSString *> *parts=url.path.pathComponents;
        for (NSUInteger i=0; i<parts.count; i++) {
            if (i) prefix=[prefix URLByAppendingPathComponent:parts[i] isDirectory:YES];
            NSString *title=i && i+1<parts.count ? [parts[i] stringByAppendingString:@"/"] : parts[i];
            FinderiumAddressCrumb *button=[FinderiumAddressCrumb buttonWithTitle:title target:self action:@selector(openCrumb:)];
            button.folderURL=prefix;
            button.bordered=NO;
            button.font=[NSFont systemFontOfSize:13 weight:i+1==parts.count ? NSFontWeightMedium : NSFontWeightRegular];
            button.lineBreakMode=NSLineBreakByTruncatingMiddle;
            button.toolTip=prefix.path;
            [button setAccessibilityLabel:prefix.path];
            [self.crumbs addObject:button]; [self addSubview:button];
        }
    }
    self.folderURL = url;
    [self layoutBreadcrumbs];
    self.field.editable = !self.navigating;
    self.field.selectable = YES;
    self.pathButton.enabled = self.sourceWindow != nil;
    self.pathButton.toolTip = FIText(@"Copy folder path",@"Скопировать путь к папке");
    [self.pathButton setAccessibilityLabel:self.pathButton.toolTip];
    [self.field setAccessibilityLabel:FIText(@"Folder path",@"Путь к папке")];
    self.field.placeholderString = FIText(@"Folder path",@"Путь к папке");
    self.field.toolTip = url.path;
    // Polling/navigation must not overwrite an unfinished edit or its selection.
    if (!self.field.currentEditor) {
        NSString *text = url ? url.path.stringByAbbreviatingWithTildeInPath : (self.sourceWindow.title ?: @"");
        if (![self.field.stringValue isEqualToString:text]) self.field.stringValue = text;
    }
}
- (void)copyPath:(id)sender {
    __weak FinderiumAddressBar *weakSelf = self;
    FIResolveAddressFolder(self.sourceWindow, ^(NSURL *url) {
        FinderiumAddressBar *bar = weakSelf;
        if (!bar) return;
        if (!url) { NSBeep(); return; }
        bar.folderURL = url;
        if (!bar.field.currentEditor) bar.field.stringValue = url.path.stringByAbbreviatingWithTildeInPath;
#ifdef FINDERIUM_CHROME_TESTING
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.address"];
#else
    NSPasteboard *board = NSPasteboard.generalPasteboard;
#endif
    [board clearContents];
        [board setString:url.path forType:NSPasteboardTypeString];
    });
}
- (void)navigate:(id)sender {
    if (self.navigating) return;
    NSString *input = self.field.currentEditor ? self.field.currentEditor.string : self.field.stringValue;
    NSString *text = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return;
    NSURL *url = nil;
    if ([text hasPrefix:@"file://"]) url = [NSURL URLWithString:text];
    else {
        NSString *path = text.stringByExpandingTildeInPath;
        if (!path.isAbsolutePath) {
            if (!self.folderURL) { NSBeep(); return; }
            path = [self.folderURL.path stringByAppendingPathComponent:path];
        }
        url = [NSURL fileURLWithPath:path.stringByStandardizingPath isDirectory:YES];
    }
    if (!url.isFileURL || ([text containsString:@"://"] && ![text hasPrefix:@"file://"])) { NSBeep(); return; }
    [self navigateToURL:url];
}
- (void)navigateToURL:(NSURL *)url {
    if (self.navigating || !url.isFileURL) return;
    [self.window makeFirstResponder:nil];
    self.editing=NO;
    self.navigating = YES;
    [self layoutBreadcrumbs];
    self.field.editable = NO;
    __weak FinderiumAddressBar *weakSelf = self;
    BOOL started = FINavigateToFolder(self.sourceWindow,url,^(BOOL success) {
        FinderiumAddressBar *bar = weakSelf;
        if (!bar) return;
        bar.navigating = NO;
        [bar refresh];
        if (!success) {
            bar.field.toolTip = FIText(@"Could not open this folder. Check the path and access permissions.",@"Не удалось открыть папку. Проверьте путь и права доступа.");
            NSBeep();
        }
        NSWindow *host = bar.window;
        if (host) FIAttachTabStrip(host);
    });
    if (!started) { self.navigating = NO; [self refresh]; NSBeep(); }
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (selector == @selector(insertNewline:)) { [self navigate:control]; return YES; }
    if (selector != @selector(cancelOperation:)) return NO;
    [self.window makeFirstResponder:nil];
    [self refresh];
    return YES;
}
@end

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
