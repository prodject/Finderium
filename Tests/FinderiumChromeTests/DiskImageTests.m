#import "FinderiumDiskImages.h"
#import "FinderiumTweak.h"

NSURL *FIWindowFolderURL(NSWindow *window) { return window.representedURL; }
void FIRestoreDiskImageChrome(NSWindow *window) {}
// Only this class method is needed by the isolated classifier fixture.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation FinderiumDualMode
+ (BOOL)isBorrowedWindow:(NSWindow *)window { return NO; }
@end
#pragma clang diagnostic pop
@interface FIDiskImageBrowserWindow : NSWindow
@end
@implementation FIDiskImageBrowserWindow
@end
static void Check(BOOL value,NSString *message) {
    if (!value) @throw [NSException exceptionWithName:@"ImageTest" reason:message userInfo:nil];
}
static NSMutableData *Store(void) {
    const uint8_t header[]={0,0,0,1,'B','u','d','1'};
    return [NSMutableData dataWithBytes:header length:sizeof(header)];
}
static void Record(NSMutableData *data,NSString *file,NSString *field,NSData *payload) {
    uint32_t length=CFSwapInt32HostToBig((uint32_t)file.length);
    [data appendBytes:&length length:4];
    for (NSUInteger i=0;i<file.length;i++) {
        uint16_t c=CFSwapInt16HostToBig([file characterAtIndex:i]); [data appendBytes:&c length:2];
    }
    [data appendData:[field dataUsingEncoding:NSASCIIStringEncoding]];
    [data appendBytes:"blob" length:4];
    length=CFSwapInt32HostToBig((uint32_t)payload.length);
    [data appendBytes:&length length:4]; [data appendData:payload];
}
static NSData *Modern(NSString *bounds) {
    return [NSPropertyListSerialization dataWithPropertyList:@{@"WindowBounds":bounds}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}
static NSData *Legacy(void) {
    uint16_t edges[]={CFSwapInt16HostToBig(120),CFSwapInt16HostToBig(200),
        CFSwapInt16HostToBig(632),CFSwapInt16HostToBig(968)};
    NSMutableData *data=[NSMutableData dataWithBytes:edges length:8];
    [data appendBytes:"icnv\0\0\0\0" length:8];return data;
}
int main(int argc,char **argv) { @autoreleasepool {
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory]; [NSApp finishLaunching];
    NSURL *root=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:NULL];
    NSURL *file=[root URLByAppendingPathComponent:@".DS_Store"];
    FIDiskImageBrowserWindow *window=nil,*host=nil;
    @try {
        Check(!FIIsDiskImageURL(nil) && !FIIsDiskImageURL([NSURL URLWithString:@"FilesystemPlaceholder"]),@"Virtual URLs treated as disk images");
        Check(!FIIsDiskImageURL([NSURL fileURLWithPath:@"/Volumes/Data"]),@"Physical APFS volume treated as a disk image");
        if (argc>1) {
            NSURL *mounted=[NSURL fileURLWithPath:@(argv[1])];
            Check(FIIsDiskImageURL(mounted),@"Real APFS disk image backing device was not recognized");
            Check(FIReadImageContentSize(mounted)!=nil,@"Authored size could not be read from the existing image");
        }
        Check(!FIReadImageContentSize(root),@"Missing metadata invented a window size");
        NSMutableData *data=Store();Record(data,@".",@"fwi0",Legacy());[data writeToURL:file atomically:YES];
        Check(NSEqualSizes(FIReadImageContentSize(root).sizeValue,NSMakeSize(768,512)),@"Legacy installer size was not preserved");
        Record(data,@".",@"bwsp",Modern(@"{{200, 120}, {640, 480}}"));[data writeToURL:file atomically:YES];
        Check(NSEqualSizes(FIReadImageContentSize(root).sizeValue,NSMakeSize(640,480)),@"Modern bounds did not override legacy bounds");
        NSMutableData *arbitrary=Store();Record(arbitrary,@".",@"bwsp",Modern(@"{{200, 120}, {830, 600}}"));
        [arbitrary writeToURL:file atomically:YES];
        Check(NSEqualSizes(FIReadImageContentSize(root).sizeValue,NSMakeSize(830,600)),@"Installer size was hardcoded instead of read from the image");
        Record(data,@".",@"bwsp",Modern(@"{{200, 120}, {800, 600}}"));[data writeToURL:file atomically:YES];
        Check(!FIReadImageContentSize(root),@"Ambiguous stale records were used to resize a window");
        data=Store();Record(data,@"child",@"bwsp",Modern(@"{{0, 0}, {800, 600}}"));[data writeToURL:file atomically:YES];
        Check(!FIReadImageContentSize(root),@"Child folder metadata resized the root window");
        data=Store();Record(data,@".",@"bwsp",Modern(@"{{0, 0}, {999999, 600}}"));[data writeToURL:file atomically:YES];
        Check(!FIReadImageContentSize(root),@"Invalid authored geometry was accepted");
        [@"broken metadata" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        Check(!FIReadImageContentSize(root),@"Malformed metadata invented bounds");
        data=Store();Record(data,@".",@"fwi0",Legacy());[data writeToURL:file atomically:YES];
        FISetDiskImageClassifierForTesting(^BOOL(NSURL *url) { return [url isEqual:root]; });
        window=[[FIDiskImageBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,1300,750)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed=NO;window.representedURL=root;
        NSView *content=window.contentView;
        host=[[FIDiskImageBrowserWindow alloc] initWithContentRect:NSMakeRect(100,100,1000,700)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        host.releasedWhenClosed=NO;
        [host addTabbedWindow:window ordered:NSWindowAbove];
        Check([host.tabGroup.windows containsObject:window],@"Native pre-grouping fixture was not created");
        NSValue *size=FIPrepareDiskImageWindow(window);
        Check(![host.tabGroup.windows containsObject:window],@"An automatically grouped image was not detached");
        Check(size && NSEqualSizes(content.bounds.size,NSMakeSize(768,512)),@"Oversized native installer did not recover its authored content size");
        [window setFrame:NSMakeRect(100,100,1300,750) display:NO];
        FIFinishDiskImagePresentation(window,size);
        Check(NSEqualSizes(content.bounds.size,NSMakeSize(768,512)),@"Native ordering stretched the installer again");
        Check(window.contentView==content && !window.toolbar && window.tabbingMode==NSWindowTabbingModeDisallowed,
            @"Standalone image changed its native contents or toolbar");
        [window setFrame:NSMakeRect(120,120,900,650) display:NO];NSRect manual=window.frame;
        Check(!FIPrepareDiskImageWindow(window) && NSEqualRects(window.frame,manual),@"Later presentation overwrote a user's manual resize");
        NSLog(@"PASS: APFS image identification, native standalone mode, authored legacy/modern sizes, invalid metadata and manual resize preservation");
    } @catch(NSException *e) { NSLog(@"FAIL: %@",e.reason);return 1; }
    @finally { FISetDiskImageClassifierForTesting(nil);[window close];[host close];[NSFileManager.defaultManager removeItemAtURL:root error:NULL]; }
} return 0; }
