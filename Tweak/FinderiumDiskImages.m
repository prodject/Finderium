#import "FinderiumDiskImages.h"
#import "FinderiumTweak.h"
#import <DiskArbitration/DiskArbitration.h>
#import <IOKit/IOKitLib.h>
#import <math.h>
#import <objc/runtime.h>

#ifdef FINDERIUM_CHROME_TESTING
static BOOL (^FITestImageClassifier)(NSURL *);
void FISetDiskImageClassifierForTesting(BOOL (^classifier)(NSURL *)) { FITestImageClassifier=[classifier copy]; }
#endif
static NSCache<NSURL *,NSNumber *> *FIImageURLCache(void) {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache=[NSCache new]; cache.countLimit=128; });
    return cache;
}
void FIObserveDiskImageMounts(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSNotificationName name in @[NSWorkspaceDidMountNotification,NSWorkspaceDidUnmountNotification])
            [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) { [FIImageURLCache() removeAllObjects]; }];
    });
}
BOOL FIIsDiskImageURL(NSURL *url) {
    if (!url.isFileURL) return NO;
#ifdef FINDERIUM_CHROME_TESTING
    if (FITestImageClassifier) return FITestImageClassifier(url);
#endif
    NSNumber *cached=[FIImageURLCache() objectForKey:url];
    if (cached) return cached.boolValue;
    NSURL *volume=nil;
    if (![url getResourceValue:&volume forKey:NSURLVolumeURLKey error:NULL] || !volume) return NO;
    static DASessionRef session; static dispatch_once_t once;
    dispatch_once(&once, ^{ session=DASessionCreate(NULL); });
    if (!session) return NO;
    DADiskRef disk=DADiskCreateFromVolumePath(NULL,session,(__bridge CFURLRef)volume);
    if (!disk) return NO;
    NSDictionary *description=CFBridgingRelease(DADiskCopyDescription(disk));
    BOOL image=[description[(__bridge NSString *)kDADiskDescriptionDeviceProtocolKey] isEqual:@"Disk Image"];
    // Synthesized APFS volumes can report Virtual Interface. Follow their actual
    // backing device instead of treating every virtual/read-only disk as a DMG.
    io_service_t media=image ? IO_OBJECT_NULL : DADiskCopyIOMedia(disk);
    for (NSUInteger depth=0; media && depth<32; depth++) {
        // DiskImages2 uses AppleDiskImageDevice instead of the legacy HDIX stack.
        if (IOObjectConformsTo(media,"IOHDIXController") ||
            IOObjectConformsTo(media,"AppleDiskImageDevice")) image=YES;
        io_registry_entry_t parent=IO_OBJECT_NULL;
        if (!image) IORegistryEntryGetParentEntry(media,kIOServicePlane,&parent);
        IOObjectRelease(media); media=parent;
    }
    if (media) IOObjectRelease(media);
    CFRelease(disk);
    [FIImageURLCache() setObject:@(image) forKey:url];
    return image;
}
static const void *FIImageWindowKey=&FIImageWindowKey;
BOOL FIIsDiskImageWindow(NSWindow *window) {
    if (!window || [window isKindOfClass:NSPanel.class] || window.sheetParent ||
        window.level!=NSNormalWindowLevel || !(window.styleMask & NSWindowStyleMaskTitled)) return NO;
    NSString *name=NSStringFromClass(window.class), *controller=NSStringFromClass(window.windowController.class);
    if ([name containsString:@"PhotoPicker"]) return NO;
    if (![name containsString:@"BrowserWindow"] && ![controller containsString:@"BrowserWindowController"]) return NO;
    if (objc_getAssociatedObject(window,FIImageWindowKey)) return YES;
    // A tab strip may already exist before Finder resolves the destination.
    // It is not evidence that this is a regular folder window.
    if ([FinderiumDualMode isBorrowedWindow:window]) return NO;
    if (!FIIsDiskImageURL(FIWindowFolderURL(window))) return NO;
    objc_setAssociatedObject(window,FIImageWindowKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

static BOOL FIValidImageSize(NSSize size) {
    return isfinite(size.width) && isfinite(size.height) && size.width>=160 && size.height>=100 &&
        size.width<=16384 && size.height<=16384;
}
NSValue *FIReadImageContentSize(NSURL *folder) {
    NSURL *file=[folder URLByAppendingPathComponent:@".DS_Store"];
    NSNumber *regular=nil,*symlink=nil;
    [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:NULL];
    [file getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:NULL];
    if (!regular.boolValue || symlink.boolValue) return nil;
    NSFileHandle *handle=[NSFileHandle fileHandleForReadingFromURL:file error:NULL];
    if (!handle) return nil;
    NSData *data=[handle readDataUpToLength:4*1024*1024+1 error:NULL];
    [handle closeAndReturnError:NULL];
    if (data.length<8 || data.length>4*1024*1024 ||
        memcmp(data.bytes,"\0\0\0\1Bud1",8)) return nil;
    NSMutableSet<NSValue *> *modern=[NSMutableSet set],*legacy=[NSMutableSet set];
    // Match only the root-directory (UTF-16 ".") window records. Accept a size
    // only when all matching records agree, avoiding ambiguous stale records.
    for (NSString *field in @[@"bwsp",@"fwi0"]) {
        NSMutableData *pattern=[NSMutableData dataWithBytes:"\0\0\0\1\0." length:6];
        [pattern appendData:[field dataUsingEncoding:NSASCIIStringEncoding]];
        [pattern appendBytes:"blob" length:4];
        NSUInteger start=8;
        while (start<data.length) {
            NSRange match=[data rangeOfData:pattern options:0 range:NSMakeRange(start,data.length-start)];
            if (match.location==NSNotFound) break;
            start=NSMaxRange(match);
            if (data.length-start<4) continue;
            uint32_t length=0; memcpy(&length,(const char *)data.bytes+start,4); length=CFSwapInt32BigToHost(length);
            NSUInteger payload=start+4;
            if (!length || length>1024*1024 || length>data.length-payload) continue;
            NSSize size=NSZeroSize;
            if ([field isEqual:@"bwsp"] && length>=8 && !memcmp((const char *)data.bytes+payload,"bplist00",8)) {
                id plist=[NSPropertyListSerialization propertyListWithData:[data subdataWithRange:NSMakeRange(payload,length)]
                    options:NSPropertyListImmutable format:NULL error:NULL];
                id bounds=[plist isKindOfClass:NSDictionary.class] ? plist[@"WindowBounds"] : nil;
                if ([bounds isKindOfClass:NSString.class]) size=NSRectFromString(bounds).size;
            } else if ([field isEqual:@"fwi0"] && length==16) {
                uint16_t edges[4]; memcpy(edges,(const char *)data.bytes+payload,8);
                NSInteger top=(int16_t)CFSwapInt16BigToHost(edges[0]), left=(int16_t)CFSwapInt16BigToHost(edges[1]);
                NSInteger bottom=(int16_t)CFSwapInt16BigToHost(edges[2]), right=(int16_t)CFSwapInt16BigToHost(edges[3]);
                size=NSMakeSize(right-left,bottom-top);
            }
            if (FIValidImageSize(size)) {
                NSMutableSet *sizes=[field isEqual:@"bwsp"] ? modern : legacy;
                [sizes addObject:[NSValue valueWithSize:size]];
            }
        }
    }
    NSSet *sizes=modern.count ? modern : legacy;
    return sizes.count==1 ? sizes.anyObject : nil;
}
static const void *FIImagePreparedKey=&FIImagePreparedKey;
void FIFinishDiskImagePresentation(NSWindow *window,NSValue *contentSize) {
    if (!contentSize || (window.styleMask & NSWindowStyleMaskFullScreen)) return;
    NSSize size=contentSize.sizeValue;
    NSRect frame=[window frameRectForContentRect:NSMakeRect(0,0,size.width,size.height)];
    NSRect available=(window.screen ?: NSScreen.mainScreen).visibleFrame;
    if (!NSIsEmptyRect(available)) {
        frame.size.width=MIN(NSWidth(frame),NSWidth(available));
        frame.size.height=MIN(NSHeight(frame),NSHeight(available));
    }
    frame.origin=NSMakePoint(NSMinX(window.frame),NSMaxY(window.frame)-NSHeight(frame));
    if (!NSIsEmptyRect(available)) {
        frame.origin.x=MAX(NSMinX(available),MIN(NSMinX(frame),NSMaxX(available)-NSWidth(frame)));
        frame.origin.y=MAX(NSMinY(available),MIN(NSMinY(frame),NSMaxY(available)-NSHeight(frame)));
    }
    if (!NSEqualRects(frame,window.frame)) [window setFrame:frame display:NO];
}
NSValue *FIPrepareDiskImageWindow(NSWindow *window) {
    if (!FIIsDiskImageWindow(window)) return nil;
    FIRestoreDiskImageChrome(window);
    if (window.tabbingMode!=NSWindowTabbingModeDisallowed) window.tabbingMode=NSWindowTabbingModeDisallowed;
    if (window.tabGroup.windows.count>1) [window.tabGroup removeWindow:window];
    if (objc_getAssociatedObject(window,FIImagePreparedKey)) return nil;
    objc_setAssociatedObject(window,FIImagePreparedKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSValue *size=FIReadImageContentSize(FIWindowFolderURL(window));
    FIFinishDiskImagePresentation(window,size);
    return size;
}
