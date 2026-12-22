#import "MCIconService.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

@interface MCIconService ()
@property (nonatomic, strong, readwrite) NSMutableDictionary<NSString *, NSImage *> *liveIconCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *appIconCache;
@end

@implementation MCIconService

- (instancetype)init {
    self = [super init];
    if (self) {
        _liveIconCache = [NSMutableDictionary dictionary];
        _appIconCache = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSImage *)cachedAppIconForBundleID:(NSString *)bundleID
                                  app:(nullable NSRunningApplication *)app
                         fallbackName:(NSString *)fallbackName
                          hasRealIcon:(nullable BOOL *)outHasReal {
    if (bundleID.length > 0) {
        NSImage *cached = self.appIconCache[bundleID];
        if (cached) {
            if (outHasReal) *outHasReal = YES;
            return cached;
        }
    }
    NSImage *realIcon = app.icon;
    if (!realIcon && app.bundleURL) {
        realIcon = [[NSWorkspace sharedWorkspace] iconForFile:app.bundleURL.path];
    }
    if (!realIcon && bundleID.length > 0) {
        NSURL *appURL = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:bundleID];
        if (appURL) realIcon = [[NSWorkspace sharedWorkspace] iconForFile:appURL.path];
    }
    if (realIcon) {
        if (bundleID.length > 0) self.appIconCache[bundleID] = realIcon;
        if (outHasReal) *outHasReal = YES;
        return realIcon;
    }
    if (outHasReal) *outHasReal = NO;
    return [NSImage imageWithSystemSymbolName:@"app.fill" accessibilityDescription:fallbackName];
}

- (NSArray<MCMenuBarItem *> *)itemsNeedingLiveCaptureFrom:(NSArray<MCMenuBarItem *> *)models
                                  preferColorfulAppIcons:(BOOL)preferColorful {
    NSMutableArray<MCMenuBarItem *> *needed = [NSMutableArray array];
    for (MCMenuBarItem *m in models) {
        if (m.windowID == 0) continue;
        if (preferColorful && m.hasRealAppIcon && m.frame.size.width <= 58.0) continue;
        [needed addObject:m];
    }
    return needed;
}

- (BOOL)isCGImageBlank:(CGImageRef)cgImg {
    size_t w = CGImageGetWidth(cgImg), h = CGImageGetHeight(cgImg);
    if (w == 0 || h == 0) return YES;
    size_t sw = MIN(w, (size_t)24), sh = MIN(h, (size_t)24);
    uint8_t *buf = calloc(sw * sh * 4, 1);
    if (!buf) return NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, sw, sh, 8, sw * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return NO; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, sw, sh), cgImg);
    CGContextRelease(ctx);
    BOOL hasVisiblePixel = NO;
    for (size_t i = 3; i < sw * sh * 4; i += 4) {
        if (buf[i] > 12) { hasVisiblePixel = YES; break; }
    }
    free(buf);
    return !hasVisiblePixel;
}

- (void)captureIconsForItems:(NSArray<MCMenuBarItem *> *)models
      preferColorfulAppIcons:(BOOL)preferColorful
                  completion:(void (^ _Nullable)(void))completion {
    if (!CGPreflightScreenCaptureAccess() || models.count == 0) {
        if (completion) completion();
        return;
    }

    NSArray<MCMenuBarItem *> *targets = [self itemsNeedingLiveCaptureFrom:models preferColorfulAppIcons:preferColorful];
    if (targets.count == 0) {
        if (completion) completion();
        return;
    }

    NSMutableDictionary<NSNumber *, NSString *> *widToKey = [NSMutableDictionary dictionaryWithCapacity:targets.count];
    for (MCMenuBarItem *m in targets) {
        widToKey[@(m.windowID)] = m.stableKey;
    }

    CGFloat mainScale = [NSScreen mainScreen].backingScaleFactor ?: 2.0;

    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                               onScreenWindowsOnly:NO
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        if (error || !content) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(); });
            return;
        }

        dispatch_group_t group = dispatch_group_create();
        for (SCWindow *scWin in content.windows) {
            NSString *stableKey = widToKey[@(scWin.windowID)];
            if (!stableKey) continue;

            dispatch_group_enter(group);
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:scWin];
            SCStreamConfiguration *cfg = [[SCStreamConfiguration alloc] init];
            cfg.width = MAX(1, (size_t)(scWin.frame.size.width * mainScale));
            cfg.height = MAX(1, (size_t)(scWin.frame.size.height * mainScale));
            cfg.showsCursor = NO;
            cfg.scalesToFit = YES;

            CGSize winSize = scWin.frame.size;
            __weak typeof(self) weakSelf = self;
            [SCScreenshotManager captureImageWithFilter:filter
                                          configuration:cfg
                                      completionHandler:^(CGImageRef _Nullable sampleBuffer, NSError * _Nullable capErr) {
                if (sampleBuffer && !capErr && ![self isCGImageBlank:sampleBuffer]) {
                    NSImage *img = [[NSImage alloc] initWithCGImage:sampleBuffer size:winSize];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        weakSelf.liveIconCache[stableKey] = img;
                    });
                }
                dispatch_group_leave(group);
            }];
        }

        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            if (completion) completion();
        });
    }];
}

- (void)applyCachedLiveIconsToItems:(NSArray<MCMenuBarItem *> *)items
             preferColorfulAppIcons:(BOOL)preferColorful {
    for (MCMenuBarItem *m in items) {
        if (!m.isLiveCaptured) {
            NSImage *cached = self.liveIconCache[m.stableKey];
            BOOL keepColorful = (preferColorful && m.hasRealAppIcon && m.frame.size.width <= 58.0);
            if (cached && !keepColorful) {
                m.iconImage = cached;
                m.isLiveCaptured = YES;
            }
        }
    }
}

@end
