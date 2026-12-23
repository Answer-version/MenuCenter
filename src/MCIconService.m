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

- (NSImage *)downsampledIconFromImage:(NSImage *)source {
    NSSize targetPt = NSMakeSize(32.0, 32.0);
    size_t px = 64;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)px
                                                                    pixelsHigh:(NSInteger)px
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    if (!rep) return source;
    rep.size = targetPt;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext setCurrentContext:ctx];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [source drawInRect:NSMakeRect(0, 0, targetPt.width, targetPt.height)
              fromRect:NSZeroRect
             operation:NSCompositingOperationCopy
              fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    NSImage *small = [[NSImage alloc] initWithSize:targetPt];
    [small addRepresentation:rep];
    return small;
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
        NSImage *compact = [self downsampledIconFromImage:realIcon];
        if (bundleID.length > 0) self.appIconCache[bundleID] = compact;
        if (outHasReal) *outHasReal = YES;
        return compact;
    }
    if (outHasReal) *outHasReal = NO;
    return [NSImage imageWithSystemSymbolName:@"app.fill" accessibilityDescription:fallbackName];
}

- (BOOL)shouldKeepColorfulIconForItem:(MCMenuBarItem *)item
               preferColorfulAppIcons:(BOOL)preferColorful
                        iconOverrides:(nullable NSDictionary<NSString *, NSString *> *)iconOverrides {
    NSString *overrideMode = iconOverrides ? iconOverrides[item.stableKey] : nil;
    if ([overrideMode isEqualToString:@"app"] && item.hasRealAppIcon) return YES;
    if ([overrideMode isEqualToString:@"live"]) return NO;
    return (preferColorful && item.hasRealAppIcon && item.frame.size.width <= 58.0);
}

- (NSArray<MCMenuBarItem *> *)itemsNeedingLiveCaptureFrom:(NSArray<MCMenuBarItem *> *)models
                                   preferColorfulAppIcons:(BOOL)preferColorful
                                            iconOverrides:(nullable NSDictionary<NSString *, NSString *> *)iconOverrides {
    NSMutableArray<MCMenuBarItem *> *needed = [NSMutableArray array];
    for (MCMenuBarItem *m in models) {
        if (m.windowID == 0) continue;
        if ([self shouldKeepColorfulIconForItem:m preferColorfulAppIcons:preferColorful iconOverrides:iconOverrides]) continue;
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

- (BOOL)isMonochromeDarkOnTransparent:(CGImageRef)cgImg {
    size_t w = CGImageGetWidth(cgImg), h = CGImageGetHeight(cgImg);
    if (w == 0 || h == 0) return NO;
    size_t sw = MIN(w, (size_t)48), sh = MIN(h, (size_t)24);
    uint8_t *buf = calloc(sw * sh * 4, 1);
    if (!buf) return NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, sw, sh, 8, sw * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return NO; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, sw, sh), cgImg);
    CGContextRelease(ctx);

    NSUInteger total = sw * sh;
    NSUInteger transparentCount = 0;
    NSUInteger opaqueCount = 0;
    NSUInteger chromaticCount = 0;
    double weightedLumaSum = 0.0;
    double weightSum = 0.0;

    for (NSUInteger i = 0; i < total; i++) {
        uint8_t a8 = buf[i * 4 + 3];
        if (a8 < 16) {
            transparentCount++;
            continue;
        }
        if (a8 < 40) continue;
        double a = (double)a8 / 255.0;
        double r = MIN(1.0, ((double)buf[i * 4 + 0] / 255.0) / a);
        double g = MIN(1.0, ((double)buf[i * 4 + 1] / 255.0) / a);
        double b = MIN(1.0, ((double)buf[i * 4 + 2] / 255.0) / a);
        double maxC = MAX(r, MAX(g, b));
        double minC = MIN(r, MIN(g, b));
        if ((maxC - minC) > 0.22) chromaticCount++;
        double luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        weightedLumaSum += luma * a;
        weightSum += a;
        opaqueCount++;
    }
    free(buf);

    if (opaqueCount == 0 || weightSum <= 0.0) return NO;
    if (transparentCount * 4 < total) return NO;
    if (chromaticCount * 100 > opaqueCount * 6) return NO;
    return (weightedLumaSum / weightSum) < 0.38;
}

- (void)captureIconsForItems:(NSArray<MCMenuBarItem *> *)models
      preferColorfulAppIcons:(BOOL)preferColorful
               iconOverrides:(nullable NSDictionary<NSString *, NSString *> *)iconOverrides
                  completion:(void (^ _Nullable)(void))completion {
    [self captureIconsForItems:models preferColorfulAppIcons:preferColorful iconOverrides:iconOverrides retriesLeft:1 completion:completion];
}

- (void)captureIconsForItems:(NSArray<MCMenuBarItem *> *)models
      preferColorfulAppIcons:(BOOL)preferColorful
               iconOverrides:(nullable NSDictionary<NSString *, NSString *> *)iconOverrides
                 retriesLeft:(NSInteger)retriesLeft
                  completion:(void (^ _Nullable)(void))completion {
    if (!CGPreflightScreenCaptureAccess() || models.count == 0) {
        if (completion) completion();
        return;
    }

    NSArray<MCMenuBarItem *> *targets = [self itemsNeedingLiveCaptureFrom:models preferColorfulAppIcons:preferColorful iconOverrides:iconOverrides];
    if (targets.count == 0) {
        if (completion) completion();
        return;
    }

    NSMutableDictionary<NSNumber *, NSString *> *widToKey = [NSMutableDictionary dictionaryWithCapacity:targets.count];
    for (MCMenuBarItem *m in targets) {
        widToKey[@(m.windowID)] = m.stableKey;
    }

    CGFloat mainScale = [NSScreen mainScreen].backingScaleFactor ?: 2.0;

    __weak typeof(self) weakOuter = self;
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                               onScreenWindowsOnly:NO
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        if (error || !content) {
            if (retriesLeft > 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(weakOuter) strongOuter = weakOuter;
                    if (!strongOuter) { if (completion) completion(); return; }
                    [strongOuter captureIconsForItems:models preferColorfulAppIcons:preferColorful iconOverrides:iconOverrides retriesLeft:(retriesLeft - 1) completion:completion];
                });
                return;
            }
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(); });
            return;
        }

        dispatch_group_t group = dispatch_group_create();
        for (SCWindow *scWin in content.windows) {
            NSString *stableKey = widToKey[@(scWin.windowID)];
            if (!stableKey) continue;
            if (scWin.frame.size.width < 1.0 || scWin.frame.size.height < 1.0) continue;

            dispatch_group_enter(group);
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:scWin];
            SCStreamConfiguration *cfg = [[SCStreamConfiguration alloc] init];
            cfg.width = MAX(1, (size_t)(scWin.frame.size.width * mainScale));
            cfg.height = MAX(1, (size_t)(scWin.frame.size.height * mainScale));
            cfg.showsCursor = NO;
            cfg.scalesToFit = YES;

            CGSize winSize = scWin.frame.size;
            [SCScreenshotManager captureImageWithFilter:filter
                                          configuration:cfg
                                      completionHandler:^(CGImageRef _Nullable sampleBuffer, NSError * _Nullable capErr) {
                __strong typeof(weakOuter) strongSelf = weakOuter;
                if (strongSelf && sampleBuffer && !capErr && ![strongSelf isCGImageBlank:sampleBuffer]) {
                    NSImage *img = [[NSImage alloc] initWithCGImage:sampleBuffer size:winSize];
                    if ([strongSelf isMonochromeDarkOnTransparent:sampleBuffer]) {
                        img.template = YES;
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{
                        __strong typeof(weakOuter) s2 = weakOuter;
                        if (s2) s2.liveIconCache[stableKey] = img;
                        dispatch_group_leave(group);
                    });
                } else {
                    dispatch_group_leave(group);
                }
            }];
        }

        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            if (completion) completion();
        });
    }];
}

- (void)applyCachedLiveIconsToItems:(NSArray<MCMenuBarItem *> *)items
             preferColorfulAppIcons:(BOOL)preferColorful
                      iconOverrides:(nullable NSDictionary<NSString *, NSString *> *)iconOverrides {
    for (MCMenuBarItem *m in items) {
        BOOL keepColorful = [self shouldKeepColorfulIconForItem:m preferColorfulAppIcons:preferColorful iconOverrides:iconOverrides];
        if (keepColorful) {
            if (m.isLiveCaptured && m.hasRealAppIcon) {
                m.iconImage = [self cachedAppIconForBundleID:(m.bundleID ?: @"") app:nil fallbackName:m.displayName hasRealIcon:NULL];
                m.isLiveCaptured = NO;
            }
            continue;
        }
        NSImage *cached = self.liveIconCache[m.stableKey];
        if (cached) {
            m.iconImage = cached;
            m.isLiveCaptured = YES;
        }
    }
}

- (void)evictCacheForBundleID:(nullable NSString *)bundleID {
    if (bundleID.length == 0) return;
    [self.appIconCache removeObjectForKey:bundleID];
    NSString *prefix = [bundleID stringByAppendingString:@"#"];
    NSMutableArray<NSString *> *toRemove = [NSMutableArray array];
    for (NSString *key in self.liveIconCache) {
        if ([key isEqualToString:bundleID] || [key hasPrefix:prefix]) {
            [toRemove addObject:key];
        }
    }
    [self.liveIconCache removeObjectsForKeys:toRemove];
}

@end
