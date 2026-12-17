#import "FinderiumTweak.h"

// URLs are captured from Finder's freshly written file clipboard, not from
// accessibility rows or an older clipboard entry. No file operation occurs here.
static NSArray<NSURL *> *FICutURLs;
static NSInteger FICutChangeCount = -1;

static NSMapTable<NSView *, NSNumber *> *FICutViewAlphas;
static NSTimer *FICutAppearanceTimer;
static id FICutScrollObserver;
static BOOL FICutRefreshQueued;
static const CGFloat FICutOpacity = 0.45;

static void FIRestoreCutAppearance(void) {
    for (NSView *view in FICutViewAlphas) {
        CGFloat original = [[FICutViewAlphas objectForKey:view] doubleValue];
        // Do not overwrite an opacity change made by Finder or another extension.
        if (fabs(view.alphaValue - original * FICutOpacity) < 0.001) view.alphaValue = original;
    }
    [FICutViewAlphas removeAllObjects];
}

static NSString *FICutDisplayPath(NSURL *url) {
    // Resolve parent aliases (/tmp vs /private/tmp), preserving a symlink file
    // itself: cutting a link must not dim its unrelated target.
    return [[[url.URLByDeletingLastPathComponent URLByResolvingSymlinksInPath]
        URLByAppendingPathComponent:url.lastPathComponent] path];
}

void FIRefreshCutAppearance(void) {
    FIRestoreCutAppearance();
    if (!FICutItemCount()) return;
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    NSMutableSet<NSString *> *paths = [NSMutableSet set];
    for (NSURL *url in FICutURLs) {
        [names addObject:url.lastPathComponent];
        [paths addObject:FICutDisplayPath(url)];
    }
    NSHashTable<NSView *> *targets = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (NSWindow *window in NSApp.windows) {
        if (!window.isVisible || !FIIsFolderWindow(window) || !window.contentView) continue;
        if (window.tabGroup.windows.count > 1 && window.tabGroup.selectedWindow != window) continue;
        NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObject:[FinderiumDualMode browserRootForWindow:window]];
        while (views.count) {
            NSView *view = views.lastObject;
            [views removeLastObject];
            // Favorites are navigation shortcuts, not cut file items.
            if (view.isHiddenOrHasHiddenAncestor || NSIsEmptyRect(view.visibleRect) ||
                [NSStringFromClass(view.class) containsString:@"Sidebar"]) continue;
            [views addObjectsFromArray:view.subviews];
            if (![view respondsToSelector:@selector(accessibilityURL)]) continue;
            NSURL *url = view.accessibilityURL;
            if (![url isKindOfClass:NSURL.class] || !url.isFileURL ||
                ![names containsObject:url.lastPathComponent] || ![paths containsObject:FICutDisplayPath(url)]) continue;
            NSView *target = view;
            // Finder exposes the file URL on its name field. Fade the containing
            // cell so both its filename and icon change, preserving row selection.
            for (NSView *ancestor = view; ancestor; ancestor = ancestor.superview) {
                if ([ancestor isKindOfClass:NSTableCellView.class]) { target = ancestor; break; }
                if ([ancestor isKindOfClass:NSTableView.class] || [ancestor isKindOfClass:NSScrollView.class]) break;
            }
            [targets addObject:target];
        }
    }
    if (!FICutViewAlphas) FICutViewAlphas = [NSMapTable weakToStrongObjectsMapTable];
    for (NSView *view in targets) {
        BOOL ancestorFades = NO;
        for (NSView *parent = view.superview; parent; parent = parent.superview) {
            if ([targets containsObject:parent]) { ancestorFades = YES; break; }
        }
        if (ancestorFades) continue;
        [FICutViewAlphas setObject:@(view.alphaValue) forKey:view];
        view.alphaValue *= FICutOpacity;
    }
}

static void FIStartCutAppearance(void) {
    FIRefreshCutAppearance();
    if (!FICutURLs.count) return;
    if (!FICutAppearanceTimer) {
        FICutAppearanceTimer = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
            FIRefreshCutAppearance();
        }];
        [NSRunLoop.mainRunLoop addTimer:FICutAppearanceTimer forMode:NSRunLoopCommonModes];
    }
    if (!FICutScrollObserver) {
        FICutScrollObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSViewBoundsDidChangeNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                if (!FICutURLs.count || FICutRefreshQueued) return;
                FICutRefreshQueued = YES;
                dispatch_async(dispatch_get_main_queue(), ^{
                    FICutRefreshQueued = NO;
                    FIRefreshCutAppearance();
                });
            }];
    }
}

static NSPasteboard *FICutPasteboard(void) {
#ifdef FINDERIUM_CHROME_TESTING
    return [NSPasteboard pasteboardWithName:@"com.finderium.chrome-tests.cut"];
#else
    return NSPasteboard.generalPasteboard;
#endif
}

void FIClearCutIntent(void) {
    FIRestoreCutAppearance();
    [FICutAppearanceTimer invalidate];
    FICutAppearanceTimer = nil;
    if (FICutScrollObserver) [NSNotificationCenter.defaultCenter removeObserver:FICutScrollObserver];
    FICutScrollObserver = nil;
    FICutURLs = nil;
    FICutChangeCount = -1;
}

static NSArray<NSURL *> *FIClipboardFiles(void) {
    NSArray<NSURL *> *urls = [FICutPasteboard() readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    NSMutableArray *files = [NSMutableArray array];
    for (NSURL *url in urls) {
        if (!url.isFileURL || !url.path.length) return @[];
        [files addObject:url.standardizedURL];
    }
    return files;
}

NSUInteger FICutItemCount(void) {
    if (!FICutURLs.count) return 0;
    if (!FIFlag(@"cutPasteEnabled", YES) || FICutPasteboard().changeCount != FICutChangeCount ||
        ![FIClipboardFiles() isEqualToArray:FICutURLs]) {
        FIClearCutIntent();
    }
    return FICutURLs.count;
}

BOOL FICutSelection(NSWindow *window) {
    FIClearCutIntent();
    if (!FIFlag(@"cutPasteEnabled", YES) || !FIIsFolderWindow(window) || window.attachedSheet) return NO;
    NSInteger before = FICutPasteboard().changeCount;
    if (!FIPerformMenuItemKey(@"c")) return NO;
    // Copy must replace the clipboard. A successful but empty/no-op copy must
    // never turn the user's previous clipboard files into a pending move.
    NSInteger after = FICutPasteboard().changeCount;
    if (after != before) {
        NSArray<NSURL *> *files = FIClipboardFiles();
        if (files.count) {
            FICutURLs = files;
            FICutChangeCount = after;
            FIStartCutAppearance();
        }
    }
    return YES;
}

static NSMenuItem *FIMoveCommand(NSMenu *menu) {
    [menu update];
    NSEventModifierFlags modifiers = NSEventModifierFlagCommand | NSEventModifierFlagOption |
        NSEventModifierFlagControl | NSEventModifierFlagShift;
    for (NSMenuItem *item in menu.itemArray) {
        // Finder's alternate Move command can be hidden until Option is held.
        if ([item.keyEquivalent.lowercaseString isEqualToString:@"v"] &&
            (item.keyEquivalentModifierMask & modifiers) == (NSEventModifierFlagCommand | NSEventModifierFlagOption) &&
            item.action && item.isEnabled) return item;
        if (item.submenu) {
            NSMenuItem *found = FIMoveCommand(item.submenu);
            if (found) return found;
        }
    }
    return nil;
}

BOOL FIPasteCutSelection(NSWindow *window) {
    if (!FIIsFolderWindow(window) || window.attachedSheet || !FICutItemCount()) return NO;
    NSMenuItem *item = FIMoveCommand(NSApp.mainMenu);
    if (!item || ![NSApp targetForAction:item.action to:item.target from:item]) {
        // Keep the intent for another destination. Do not silently downgrade a
        // pending move to Copy when this folder cannot accept the operation.
        NSBeep();
        return YES;
    }
    // Consume before dispatch: native dialogs/undo remain Finder's and a second
    // paste cannot dispatch the same pending move again, including reentrancy.
    FIClearCutIntent();
    if (![NSApp sendAction:item.action to:item.target from:item]) NSBeep();
    return YES;
}
