#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Preferences domain. The app writes it, the tweak reads it.
extern NSString *const FIFinderiumPreferencesSuite;
/// Set by the tweak on every window event. The app reads it as install proof.
extern NSString *const FIStatusPath;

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
