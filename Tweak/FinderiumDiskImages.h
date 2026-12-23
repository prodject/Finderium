#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
BOOL FIIsDiskImageURL(NSURL *_Nullable url);
BOOL FIIsDiskImageWindow(NSWindow *window);
NSValue *_Nullable FIReadImageContentSize(NSURL *folder);
NSValue *_Nullable FIPrepareDiskImageWindow(NSWindow *window);
void FIFinishDiskImagePresentation(NSWindow *window, NSValue *_Nullable contentSize);
void FIObserveDiskImageMounts(void);
#ifdef FINDERIUM_CHROME_TESTING
void FISetDiskImageClassifierForTesting(BOOL (^_Nullable classifier)(NSURL *));
#endif
NS_ASSUME_NONNULL_END
