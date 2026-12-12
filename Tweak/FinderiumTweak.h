#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Preferences domain. The app writes it, the tweak reads it.
extern NSString *const FIFinderiumPreferencesSuite;
/// Set by the tweak on every window event. The app reads it as install proof.
extern NSString *const FIStatusPath;

// Shared identifiers mirror FinderiumDesign in the settings application.
static inline NSString *FIDesign(NSString *key) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
        (__bridge CFStringRef)FIFinderiumPreferencesSuite);
    id result = CFBridgingRelease(value);
    NSArray *known = @[@"chromium", @"glacier", @"pearl", @"obsidian", @"candy", @"mist", @"aurora", @"twilight", @"spectrum"];
    return [result isKindOfClass:NSString.class] && [known containsObject:result] ? result : @"chromium";
}
static inline BOOL FIDesignDark(NSString *theme) {
    return [@[@"obsidian", @"aurora", @"twilight", @"spectrum", @"glacier"] containsObject:theme];
}
static inline NSColor *FIDesignAccent(NSString *theme, NSUInteger index) {
    if ([theme isEqualToString:@"candy"] || [theme isEqualToString:@"spectrum"])
        return [NSColor colorWithCalibratedHue:fmod(0.60 + index * 0.19, 1.0) saturation:0.65 brightness:0.95 alpha:1];
    if ([theme isEqualToString:@"aurora"] || [theme isEqualToString:@"twilight"])
        return [NSColor colorWithCalibratedRed:0.55 green:0.27 blue:0.95 alpha:1];
    return [NSColor colorWithCalibratedRed:0.25 green:0.62 blue:1 alpha:1];
}
void FIApplyPreferences(void);
BOOL FIFlag(NSString *key, BOOL fallback);
BOOL FIIsFolderWindow(NSWindow *window);
NSWindow *_Nullable FIActiveFolderWindow(void);

@interface FinderiumTabStrip : NSView
- (instancetype)initWithHostWindow:(NSWindow *)window;
- (void)refresh;
@property (nonatomic, weak) NSWindow *hostWindow;
@end

@interface FinderiumChromeBar : NSView
- (instancetype)initWithHostWindow:(NSWindow *)window;
- (void)refresh;
@end

@interface FinderiumDualMode : NSObject
+ (BOOL)isDualForWindow:(NSWindow *)window;
+ (NSArray<NSString *> *)pairedTabTitlesForWindow:(NSWindow *)window;
+ (BOOL)isBorrowedWindow:(NSWindow *)window;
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
NSString *FIShortcutKeyForEvent(NSEvent *event);
NSEvent *_Nullable FIHandleKeyEvent(NSEvent *event, NSWindow *window);
void FIClearCutIntent(void);
BOOL FICutSelection(NSWindow *window);
BOOL FIPasteCutSelection(NSWindow *window);
NSUInteger FICutItemCount(void);
void FIRefreshCutAppearance(void);

NS_ASSUME_NONNULL_END
