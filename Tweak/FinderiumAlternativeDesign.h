#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
BOOL FIAlternativeAppearance(void);
BOOL FIAlternativeDesignDark(NSString *theme);
NSColor *FIAlternativeDesignAccent(NSString *theme, NSUInteger index);
void FIApplyAlternativeWindowDesign(NSWindow *window, BOOL enabled);
void FIDrawAlternativeTab(NSView *view, NSString *theme, BOOL selected, BOOL hovered, BOOL paired, NSBezierPath *outline, NSUInteger index);
NSColor *FIModernToolbarTintColor(NSWindow *window, CGFloat position);
void FIDrawModernToolbarTint(NSWindow *window, NSRect bounds);
NS_ASSUME_NONNULL_END
