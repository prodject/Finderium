#import <Cocoa/Cocoa.h>

FOUNDATION_EXPORT NSString *const FIFinderiumPreferencesSuite;

// All values are AppKit points. Density is independent of palette and tab shape.
typedef struct {
    CGFloat tabBarHeight, toolbarHeight, tabHeight, tabTopInset;
    CGFloat upperRadius, shoulderRadius, tabPadding, iconTitleGap;
    CGFloat trafficLeadingInset, trafficTabGap, trafficBlendWidth, trafficCornerRadius, sidebarTopSpacing;
    CGFloat folderIconSize, tabFontSize, closeSymbolSize, closeHitSize;
    CGFloat addButtonSize, addSymbolSize, controlHeight, controlRadius;
    CGFloat toolbarPadding, groupSpacing, toolbarIconSize, titleFontSize, searchFontSize;
} FIInterfaceGeometry;

static inline FIInterfaceGeometry FIGeometry(void) {
    id density = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("interfaceDensity"), (__bridge CFStringRef)FIFinderiumPreferencesSuite));
    CGFloat tabs = 42, toolbar = 48;
    if ([density isEqual:@"compact"]) { tabs = 34; toolbar = 40; }
    else if ([density isEqual:@"comfortable"]) { tabs = 46; toolbar = 56; }
    return (FIInterfaceGeometry){
        .tabBarHeight=tabs, .toolbarHeight=toolbar, .tabHeight=tabs-6, .tabTopInset=6,
        .upperRadius=13, .shoulderRadius=9, .tabPadding=14, .iconTitleGap=8,
        .trafficLeadingInset=20, .trafficTabGap=26, .trafficBlendWidth=56, .trafficCornerRadius=16, .sidebarTopSpacing=6,
        .folderIconSize=16, .tabFontSize=13, .closeSymbolSize=11, .closeHitSize=24,
        .addButtonSize=28, .addSymbolSize=14, .controlHeight=32, .controlRadius=16,
        .toolbarPadding=12, .groupSpacing=9, .toolbarIconSize=18, .titleFontSize=14, .searchFontSize=13
    };
}

// Align the glyph em box, rather than the field's extra cell padding, to the icon.
static inline NSRect FICenteredLabelFrame(NSTextField *label, CGFloat x, CGFloat center, CGFloat width) {
    NSFont *font = label.font;
    CGFloat height = ceil(font.ascender - font.descender + font.leading);
    NSRect frame = NSMakeRect(x, 0, MAX(0, width), MAX(height, label.intrinsicContentSize.height));
    NSRect text = [label.cell drawingRectForBounds:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    CGFloat baseline = NSMaxY(text) - font.ascender;
    frame.origin.y = center - (baseline + (font.ascender + font.descender) / 2);
    return frame;
}
