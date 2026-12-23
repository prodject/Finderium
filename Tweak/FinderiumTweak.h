#import <Cocoa/Cocoa.h>
#import "FinderiumPalettes.generated.h"
#import "FinderiumGeometry.h"

#ifndef FINDERIUM_RELEASE_VERSION
#define FINDERIUM_RELEASE_VERSION "development"
#endif
#ifndef FINDERIUM_RELEASE_BUILD
#define FINDERIUM_RELEASE_BUILD "development"
#endif

NS_ASSUME_NONNULL_BEGIN

/// Preferences domain. The app writes it, the tweak reads it.
extern NSString *const FIFinderiumPreferencesSuite;
/// Set by the tweak on every window event. The app reads it as install proof.
extern NSString *const FIStatusPath;

/// Finderium controls follow the app language; Finder's own UI keeps its system language.
static inline NSString *FIText(NSString *english, NSString *russian) {
    id language = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("appLanguage"),
        (__bridge CFStringRef)FIFinderiumPreferencesSuite));
    return [language isKindOfClass:NSString.class] && [language isEqualToString:@"ru"] ? russian : english;
}

static inline NSString *FIDesign(NSString *key) {
    id result = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
        (__bridge CFStringRef)FIFinderiumPreferencesSuite));
    return [result isKindOfClass:NSString.class] && [FIDesignIdentifiers() containsObject:result] ? result : @"chromium";
}
BOOL FIFlag(NSString *key, BOOL fallback);
static inline NSString *FITabShape(void) {
    id value=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("tabShape"),(__bridge CFStringRef)FIFinderiumPreferencesSuite));
    if ([value isKindOfClass:NSString.class] && [@[@"chromium",@"compact",@"capsule",@"slanted",@"rounded"] containsObject:value]) return value;
    NSString *theme=FIDesign(@"tabDesign");
    if ([@[@"mist",@"minimalList"] containsObject:theme]) return @"capsule";
    if ([@[@"spectrum",@"colorRibbon"] containsObject:theme]) return @"slanted";
    if ([@[@"obsidian",@"charcoalDarkRU",@"midnightBlue"] containsObject:theme]) return @"compact";
    return @"chromium";
}
static inline BOOL FITransparentBackground(void) {
    return FIFlag(@"clearGlassEnabled",NO) && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
}
static inline CGFloat FIBackgroundOpacity(void) {
    if (!FITransparentBackground()) return FIFlag(@"liquidGlassEnabled",NO) && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency ? .82 : 1;
    id value=CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("transparencyPercent"),(__bridge CFStringRef)FIFinderiumPreferencesSuite));
    CGFloat percent=[value isKindOfClass:NSNumber.class] ? [value doubleValue] : 60;
    return 1-MIN(100,MAX(0,percent))/200;
}
static inline BOOL FIDesignDark(NSString *theme) {
    NSColor *color = [FIPaletteColor(theme, @"Content") colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return color.redComponent*.2126 + color.greenComponent*.7152 + color.blueComponent*.0722 < .5;
}
static inline NSColor *FIDesignAccent(NSString *theme, NSUInteger index) {
    if (FIPaletteHasRole(theme,@"Accent")) return FIPaletteColor(theme,@"Accent");
    return [NSColor colorWithCalibratedHue:fmod(.60 + index*.137, 1) saturation:.60 brightness:.88 alpha:1];
}
static inline NSColor *FIWindowPalette(NSWindow *window, NSString *theme, NSString *role) {
    return FIPaletteColor(theme, role);
}
static inline NSColor *FIChromeColor(NSWindow *window) {
    return FIWindowPalette(window, FIDesign(@"finderDesign"), @"Toolbar");
}
/// Scale only toolbar images, preserving native control layout and input handling.
CGFloat FIToolbarIconScale(void);
NSView *_Nullable FINativeToolbarView(NSWindow *window);
void FIApplyToolbarIconScale(NSView *root, CGFloat scale);
void FIApplyPreferences(void);
void FIRefreshTableSelection(NSTableView *table);
void FIHandleWindowPresentation(NSWindow *window);
void FIUpdateFinderApplicationIcon(NSImage *_Nullable replacement, BOOL enabled);
void FIDrawToolbarSurface(NSView *view);
void FIDrawSidebarSurface(NSView *view, NSString *theme);
BOOL FIFlag(NSString *key, BOOL fallback);
BOOL FIIsFolderWindow(NSWindow *window);
NSWindow *_Nullable FIActiveFolderWindow(void);
NSURL *_Nullable FIWindowFolderURL(NSWindow *window);
BOOL FINavigateToFolder(NSWindow *source, NSURL *url, void (^completion)(BOOL));
static inline CGFloat FIAddressBarHeight(void) { return FIFlag(@"addressBarEnabled",NO) ? 40 : 0; }

@interface FinderiumAddressBar : NSView <NSTextFieldDelegate>
- (instancetype)initWithHostWindow:(NSWindow *)window;
- (void)refresh;
@property (nonatomic, weak) NSWindow *sourceWindow;
@end

@interface FinderiumTabStrip : NSView
- (instancetype)initWithHostWindow:(NSWindow *)window;
- (void)refresh;
- (void)invalidateContent;
- (BOOL)moveTabWindow:(NSWindow *)window toIndex:(NSUInteger)index;
@property (nonatomic, readonly) BOOL reordering;
@property (nonatomic, weak) NSWindow *hostWindow;
@end

FinderiumTabStrip *_Nullable FIWindowTabStrip(NSWindow *window);

@interface FinderiumChromeBar : NSView
- (instancetype)initWithHostWindow:(NSWindow *)window;
- (void)refresh;
@end

@interface FinderiumDualMode : NSObject
+ (BOOL)isDualForWindow:(NSWindow *)window;
+ (NSView *)browserRootForWindow:(NSWindow *)window;
+ (NSURL *_Nullable)folderURLForSourceWindow:(NSWindow *)window;
+ (NSArray<NSString *> *)pairedFolderPathsForWindow:(NSWindow *)window;
+ (NSArray<NSString *> *)pairedTabTitlesForWindow:(NSWindow *)window;
+ (BOOL)isBorrowedWindow:(NSWindow *)window;
+ (BOOL)redirectPresentationForBorrowedWindow:(NSWindow *)window;
+ (void)activatePaneForSourceWindow:(NSWindow *)window;
+ (void)restoreForClosingWindow:(NSWindow *)window;
+ (NSString *)layoutReportForWindow:(NSWindow *)window;
+ (BOOL)toggleForWindow:(NSWindow *)window;
+ (BOOL)switchActivePaneInWindow:(NSWindow *)window;
+ (void)refreshAll;
+ (void)restoreAll;
@end

void FIAttachTabStrip(NSWindow *window);
void FIHideNativeTabBar(NSWindow *window);
extern int FIHiddenTabBarCount;
NSString *FIWindowLayoutReport(NSWindow *window);
BOOL FIPerformMenuItemKey(NSString *key);
BOOL FIOpenNewTab(NSWindow *window);
void FIRememberClosedTab(NSWindow *window);
#ifdef FINDERIUM_CHROME_TESTING
void FIHandleChromeWindowEventForTesting(NSWindow *window);
void FISetReopenHandlerForTesting(void (^_Nullable handler)(NSURL *, void (^)(BOOL)));
void FISetAddressNavigationHandlerForTesting(void (^_Nullable handler)(NSWindow *, NSURL *, void (^)(BOOL)));
void FISetAddressFolderResolverForTesting(void (^_Nullable handler)(NSWindow *, void (^)(NSURL *_Nullable)));
#endif
NSString *FIShortcutKeyForEvent(NSEvent *event);
NSEvent *_Nullable FIHandleKeyEvent(NSEvent *event, NSWindow *window);
void FIClearCutIntent(void);
BOOL FICutSelection(NSWindow *window);
BOOL FIPasteCutSelection(NSWindow *window);
NSUInteger FICutItemCount(void);
void FIRefreshCutAppearance(void);

NS_ASSUME_NONNULL_END

// Remove any chrome installed before a mounted image destination resolved.
void FIRestoreDiskImageChrome(NSWindow *_Nonnull window);
