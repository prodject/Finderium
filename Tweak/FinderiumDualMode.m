#import "FinderiumTweak.h"

/// Dual Mode keeps two real Finder browser views inside one window.
/// The second tab's content view moves into a split view and its window stays
/// alive but hidden. Restore puts both views back.

@interface FinderiumDualPair : NSObject
@property (nonatomic, weak) NSWindow *host;
@property (nonatomic, strong) NSWindow *second;
@property (nonatomic, strong) NSView *hostContent;
@property (nonatomic, strong) NSView *secondContent;
@property (nonatomic, strong) NSSplitView *splitView;
@property (nonatomic) NSRect secondFrame;
@property (nonatomic) BOOL wasTab;
@end

@implementation FinderiumDualPair
@end

static NSMapTable<NSWindow *, FinderiumDualPair *> *FIPairs(void) {
    static NSMapTable *pairs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pairs = [NSMapTable weakToStrongObjectsMapTable];
    });
    return pairs;
}

@implementation FinderiumDualMode

+ (NSWindow *)neighborForWindow:(NSWindow *)host {
    NSWindowTabGroup *group = host.tabGroup;
    NSArray<NSWindow *> *windows = group.windows;
    NSUInteger index = [windows indexOfObject:host];
    if (windows.count > 1 && index != NSNotFound) {
        if (index + 1 < windows.count) return windows[index + 1];
        if (index > 0) return windows[index - 1];
    }
    for (NSWindow *candidate in NSApp.windows) {
        if (candidate == host) continue;
        if (!FIIsFolderWindow(candidate) || !candidate.isVisible) continue;
        return candidate;
    }
    return nil;
}

+ (BOOL)isDualForWindow:(NSWindow *)window {
    return [FIPairs() objectForKey:window] != nil;
}

+ (BOOL)toggleForWindow:(NSWindow *)host {
    if (!FIIsFolderWindow(host)) return NO;
    FinderiumDualPair *existing = [FIPairs() objectForKey:host];
    if (existing) return [self restorePair:existing];
    return [self mergeHost:host];
}

+ (BOOL)mergeHost:(NSWindow *)host {
    if (!FIFlag(@"dualModeEnabled", YES)) return NO;
    NSWindow *second = [self neighborForWindow:host];
    if (!second || second == host) return NO;
    NSView *hostContent = host.contentView;
    NSView *secondContent = second.contentView;
    if (!hostContent || !secondContent) return NO;
    if (secondContent.window != second) return NO;

    FinderiumDualPair *pair = [FinderiumDualPair new];
    pair.host = host;
    pair.second = second;
    pair.hostContent = hostContent;
    pair.secondContent = secondContent;
    pair.secondFrame = second.frame;
    pair.wasTab = [host.tabGroup.windows containsObject:second];

    NSSplitView *split = [[NSSplitView alloc] initWithFrame:hostContent.frame];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    pair.splitView = split;

    @try {
        host.contentView = split;
        [split addArrangedSubview:hostContent];
        [split addArrangedSubview:secondContent];
    } @catch (NSException *exception) {
        host.contentView = hostContent;
        return NO;
    }

    hostContent.frame = NSMakeRect(0, 0, NSWidth(split.bounds) / 2.0 - 1.0, NSHeight(split.bounds));
    secondContent.frame = NSMakeRect(NSWidth(split.bounds) / 2.0 + 1.0, 0,
                                     NSWidth(split.bounds) / 2.0 - 1.0, NSHeight(split.bounds));
    if (pair.wasTab) [host.tabGroup removeWindow:second];
    [second orderOut:nil];

    [FIPairs() setObject:pair forKey:host];
    dispatch_async(dispatch_get_main_queue(), ^{
        [split setPosition:NSWidth(split.bounds) / 2.0 ofDividerAtIndex:0];
    });
    [FinderiumDualMode refreshAll];
    return YES;
}

+ (BOOL)restorePair:(FinderiumDualPair *)pair {
    NSWindow *host = pair.host;
    NSWindow *second = pair.second;
    if (!host || !second) {
        if (host) [FIPairs() removeObjectForKey:host];
        return NO;
    }

    [pair.secondContent removeFromSuperview];
    @try {
        second.contentView = pair.secondContent;
    } @catch (NSException *exception) {
        // Keep the view where it is. Finder stays usable.
    }
    @try {
        host.contentView = pair.hostContent;
    } @catch (NSException *exception) {
    }
    [pair.splitView removeFromSuperview];

    if (pair.wasTab) {
        @try {
            [host.tabGroup addWindow:second];
        } @catch (NSException *exception) {
        }
    }
    [second setFrame:pair.secondFrame display:YES];
    [second makeKeyAndOrderFront:nil];
    [FIPairs() removeObjectForKey:host];
    [FinderiumDualMode refreshAll];
    return YES;
}

+ (NSView *)firstFocusableInView:(NSView *)view {
    if ([view acceptsFirstResponder]) return view;
    for (NSView *subview in view.subviews) {
        NSView *found = [self firstFocusableInView:subview];
        if (found) return found;
    }
    return nil;
}

+ (BOOL)switchActivePaneInWindow:(NSWindow *)window {
    FinderiumDualPair *pair = [FIPairs() objectForKey:window];
    if (!pair) return NO;
    NSResponder *current = window.firstResponder;
    BOOL inSecond = NO;
    if ([current isKindOfClass:[NSView class]]) {
        inSecond = [(NSView *)current isDescendantOf:pair.secondContent];
    }
    NSView *target = inSecond ? pair.hostContent : pair.secondContent;
    NSView *focusable = [self firstFocusableInView:target] ?: target;
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:focusable];
    return YES;
}

+ (void)refreshAll {
    for (NSWindow *window in NSApp.windows) {
        FinderiumDualPair *pair = [FIPairs() objectForKey:window];
        if (pair) {
            [window.contentView setNeedsLayout:YES];
            [window.contentView setNeedsDisplay:YES];
        }
    }
}

+ (void)restoreAll {
    NSMutableArray<FinderiumDualPair *> *all = [NSMutableArray array];
    for (NSWindow *window in FIPairs()) {
        FinderiumDualPair *pair = [FIPairs() objectForKey:window];
        if (pair) [all addObject:pair];
    }
    for (FinderiumDualPair *pair in all) {
        [self restorePair:pair];
    }
}

@end
