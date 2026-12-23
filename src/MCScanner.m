#import "MCScanner.h"
#import <ApplicationServices/ApplicationServices.h>
#import "MCCommon.h"

static NSString *MCFriendlySystemName(NSString *rawName, NSString *fallback) {
    if ([rawName isEqualToString:@"81DBD7F3-006C-477B-896B-76315D255BDD"]) {
        return MCLocalized(@"录屏", @"Screen Recording");
    }
    if ([rawName isEqualToString:@"3BD264FC-0D3C-4140-BB54-2EE308229332"]) {
        return MCLocalized(@"截屏", @"Screenshot");
    }
    if ([rawName isEqualToString:@"com.apple.menuextra.vpn"]) return @"VPN";
    if ([rawName isEqualToString:@"Battery"] || [rawName isEqualToString:@"com.apple.menuextra.battery"]) {
        return MCLocalized(@"电池", @"Battery");
    }
    if ([rawName isEqualToString:@"WiFi"] || [rawName isEqualToString:@"com.apple.menuextra.wifi"]) {
        return @"Wi-Fi";
    }
    return (fallback.length > 0) ? fallback : rawName;
}

static NSImage *MCSystemSymbolForItem(NSString *ident, NSString *desc, NSString *title, NSString *accessibilityDesc) {
    NSString *joined = [NSString stringWithFormat:@"%@ %@ %@",
                        MCNormalizeMatchText(ident),
                        MCNormalizeMatchText(desc),
                        MCNormalizeMatchText(title)];
    NSString *symbolName = @"menubar.rectangle";
    if ([joined containsString:@"wi-fi"] || [joined containsString:@"wifi"] || [joined containsString:@"无线"]) {
        symbolName = @"wifi";
    } else if ([joined containsString:@"battery"] || [joined containsString:@"电池"]) {
        symbolName = @"battery.100";
    } else if ([joined containsString:@"vpn"]) {
        symbolName = @"network.badge.shield.half.filled";
    } else if ([joined containsString:@"录屏"] || [joined containsString:@"screenrecord"] || [joined containsString:@"screen record"] || [joined containsString:@"81dbd7f3"]) {
        symbolName = @"record.circle";
    } else if ([joined containsString:@"截屏"] || [joined containsString:@"screenshot"] || [joined containsString:@"3bd264fc"]) {
        symbolName = @"camera.viewfinder";
    } else if ([joined containsString:@"sound"] || [joined containsString:@"audio"] || [joined containsString:@"volume"] || [joined containsString:@"声音"] || [joined containsString:@"音量"]) {
        symbolName = @"speaker.wave.2";
    } else if ([joined containsString:@"focus"] || [joined containsString:@"dnd"] || [joined containsString:@"donotdisturb"] || [joined containsString:@"专注"] || [joined containsString:@"勿扰"]) {
        symbolName = @"moon.fill";
    } else if ([joined containsString:@"bluetooth"] || [joined containsString:@"蓝牙"]) {
        symbolName = @"wave.3.right";
    } else if ([joined containsString:@"airdrop"] || [joined containsString:@"隔空投送"]) {
        symbolName = @"antenna.radiowaves.left.and.right";
    } else if ([joined containsString:@"display"] || [joined containsString:@"显示器"] || [joined containsString:@"亮度"]) {
        symbolName = @"sun.max";
    } else if ([joined containsString:@"mirror"] || [joined containsString:@"airplay"] || [joined containsString:@"屏幕镜像"] || [joined containsString:@"隔空播放"]) {
        symbolName = @"rectangle.on.rectangle";
    } else if ([joined containsString:@"nowplaying"] || [joined containsString:@"正在播放"] || [joined containsString:@"播放"]) {
        symbolName = @"play.circle";
    } else if ([joined containsString:@"siri"]) {
        symbolName = @"waveform.circle";
    } else if ([joined containsString:@"keyboard"] || [joined containsString:@"键盘"]) {
        symbolName = @"keyboard";
    } else if ([joined containsString:@"mic"] || [joined containsString:@"麦克风"]) {
        symbolName = @"mic.fill";
    } else if ([joined containsString:@"accessibility"] || [joined containsString:@"辅助功能"]) {
        symbolName = @"accessibility";
    } else if ([joined containsString:@"timemachine"] || [joined containsString:@"时间机器"]) {
        symbolName = @"clock.arrow.circlepath";
    }

    NSImage *img = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:accessibilityDesc];
    if (!img) {
        img = [NSImage imageWithSystemSymbolName:@"menubar.rectangle" accessibilityDescription:accessibilityDesc];
    }
    img.template = YES;
    return img;
}

@interface MCScanner ()
@property (nonatomic, strong) MCPreferences *preferences;
@property (nonatomic, strong) MCIconService *iconService;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *knownMenuBarPIDs;
@property (nonatomic, assign) BOOL hasCompletedColdScan;
@property (nonatomic, assign) BOOL isScanning;
@property (nonatomic, assign) BOOL hasPendingScan;
@property (nonatomic, assign) BOOL pendingForceFullProbe;
@property (nonatomic, strong) NSMutableArray<void (^)(NSArray<MCMenuBarItem *> *)> *pendingCompletions;
@property (nonatomic, strong) dispatch_queue_t scanQueue;
@end

@implementation MCScanner

- (instancetype)initWithPreferences:(MCPreferences *)preferences iconService:(MCIconService *)iconService {
    self = [super init];
    if (self) {
        _preferences = preferences;
        _iconService = iconService;
        _knownMenuBarPIDs = [NSMutableSet set];
        _pendingCompletions = [NSMutableArray array];
        _scanQueue = dispatch_queue_create("com.menucenter.scan", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)registerKnownPID:(pid_t)pid {
    [self.knownMenuBarPIDs addObject:@(pid)];
}

- (void)removeKnownPID:(pid_t)pid {
    [self.knownMenuBarPIDs removeObject:@(pid)];
}

- (void)probeLaunchedPID:(pid_t)pid onDetected:(void (^)(void))onDetected {
    dispatch_async(self.scanQueue, ^{
        AXUIElementRef axApp = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(axApp, 0.12f);
        CFTypeRef bar = NULL;
        BOOL hasMenuBar = NO;
        if (AXUIElementCopyAttributeValue(axApp, CFSTR("AXExtrasMenuBar"), &bar) == kAXErrorSuccess && bar) {
            AXUIElementSetMessagingTimeout((AXUIElementRef)bar, 0.12f);
            CFTypeRef ch = NULL;
            if (AXUIElementCopyAttributeValue((AXUIElementRef)bar, kAXChildrenAttribute, &ch) == kAXErrorSuccess && ch) {
                NSArray *arr = (__bridge_transfer NSArray *)ch;
                hasMenuBar = (arr.count > 0);
            }
            CFRelease(bar);
        }
        CFRelease(axApp);
        if (!hasMenuBar) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self registerKnownPID:pid];
            if (onDetected) onDetected();
        });
    });
}

- (void)scanAsyncOnScreen:(nullable NSScreen *)activeScreen
           forceFullProbe:(BOOL)forceFullProbe
               completion:(void (^)(NSArray<MCMenuBarItem *> *items))completion {
    if (self.isScanning) {
        self.hasPendingScan = YES;
        self.pendingForceFullProbe = (self.pendingForceFullProbe || forceFullProbe);
        if (completion) {
            [self.pendingCompletions addObject:[completion copy]];
        }
        return;
    }
    self.isScanning = YES;

    pid_t myPID = [[NSProcessInfo processInfo] processIdentifier];
    CGFloat screenMinX = activeScreen ? activeScreen.frame.origin.x : 0.0;
    CGFloat screenMaxX = activeScreen ? NSMaxX(activeScreen.frame) : 1440.0;
    NSRect auxLeft = activeScreen ? activeScreen.auxiliaryTopLeftArea : NSZeroRect;
    NSRect auxRight = activeScreen ? activeScreen.auxiliaryTopRightArea : NSZeroRect;
    BOOL hasAX = AXIsProcessTrusted();
    BOOL doFullProbe = (forceFullProbe || !self.hasCompletedColdScan || (hasAX && self.knownMenuBarPIDs.count == 0));

    NSSet<NSNumber *> *knownSnapshot = [self.knownMenuBarPIDs copy];
    NSSet<NSString *> *ignoredSnapshot = [self.preferences.ignoredKeys copy];
    NSSet<NSString *> *pinnedSnapshot = [self.preferences.pinnedKeys copy];
    NSArray<NSString *> *customOrderSnapshot = [self.preferences.customOrder copy];
    NSDictionary<NSString *, NSString *> *iconOverridesSnapshot = [self.preferences.iconOverrides copy];
    NSDictionary<NSString *, NSImage *> *iconCacheSnapshot = [self.iconService.liveIconCache copy];
    BOOL preferColorful = self.preferences.preferColorfulAppIcons;

    NSArray<NSRunningApplication *> *rawApps = [[NSWorkspace sharedWorkspace] runningApplications];
    NSMutableArray<NSRunningApplication *> *candidates = [NSMutableArray array];
    for (NSRunningApplication *app in rawApps) {
        if (!MCIsAppCandidateForMenuBar(app, myPID)) continue;
        NSString *bid = app.bundleIdentifier ?: @"";
        if (!doFullProbe && !MCIsSystemMenuHostBundleID(bid) && ![knownSnapshot containsObject:@(app.processIdentifier)]) {
            continue;
        }
        [candidates addObject:app];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.scanQueue, ^{
        // 1. Collect CGWindow layer-25 windows indexed by rounded (x, w) slot
        NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *cgSlots = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *cgSlotOrder = [NSMutableArray array];
        CFArrayRef windowList = CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID);
        if (windowList) {
            NSArray *windows = (__bridge_transfer NSArray *)windowList;
            for (NSDictionary *info in windows) {
                if ([info[(id)kCGWindowLayer] integerValue] != 25) continue;
                if ([info[(id)kCGWindowOwnerPID] intValue] == myPID) continue;
                NSDictionary *bd = info[(id)kCGWindowBounds];
                CGRect r = CGRectZero;
                if (!bd || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bd, &r)) continue;
                if (r.origin.y > 5.0 || r.size.width < 12.0 || r.size.width > 360.0 || r.size.height < 18.0 || r.size.height > 48.0) continue;
                BOOL onScr = [info[(id)kCGWindowIsOnscreen] boolValue];
                NSString *wName = info[(id)kCGWindowName] ?: @"";
                if (!onScr && (fabs(r.origin.x) <= 0.5 || wName.length == 0)) continue;
                NSString *owner = info[(id)kCGWindowOwnerName] ?: @"";
                if ([owner isEqualToString:@"Window Server"]) continue;

                NSString *slotKey = [NSString stringWithFormat:@"%d_%d", (int)llround(r.origin.x), (int)llround(r.size.width)];
                NSMutableArray *arr = cgSlots[slotKey];
                if (!arr) { arr = [NSMutableArray array]; cgSlots[slotKey] = arr; [cgSlotOrder addObject:slotKey]; }
                [arr addObject:info];
            }
        }

        // 2. Parallel AXExtrasMenuBar probe with 120ms IPC timeout per app
        NSMutableArray<NSDictionary *> *rawAXEntries = [NSMutableArray array];
        NSMutableSet<NSNumber *> *discoveredPIDs = [NSMutableSet set];

        if (hasAX && candidates.count > 0) {
            dispatch_queue_t parallelQ = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
            NSObject *lock = [[NSObject alloc] init];

            dispatch_apply(candidates.count, parallelQ, ^(size_t i) {
                NSRunningApplication *app = candidates[i];
                pid_t pid = app.processIdentifier;
                NSString *bundleID = app.bundleIdentifier ?: @"";
                NSString *localizedName = app.localizedName ?: bundleID;

                AXUIElementRef axApp = AXUIElementCreateApplication(pid);
                AXUIElementSetMessagingTimeout(axApp, 0.12f);
                CFTypeRef extrasBar = NULL;
                if (AXUIElementCopyAttributeValue(axApp, CFSTR("AXExtrasMenuBar"), &extrasBar) == kAXErrorSuccess && extrasBar) {
                    AXUIElementSetMessagingTimeout((AXUIElementRef)extrasBar, 0.12f);
                    CFTypeRef children = NULL;
                    if (AXUIElementCopyAttributeValue((AXUIElementRef)extrasBar, kAXChildrenAttribute, &children) == kAXErrorSuccess && children) {
                        NSArray *axItems = (__bridge_transfer NSArray *)children;
                        if (axItems.count > 0) {
                            NSMutableArray<NSMutableDictionary *> *appEntries = [NSMutableArray arrayWithCapacity:axItems.count];
                            for (NSUInteger idx = 0; idx < axItems.count; idx++) {
                                AXUIElementRef axItem = (__bridge AXUIElementRef)axItems[idx];
                                AXUIElementSetMessagingTimeout(axItem, 0.12f);
                                CGRect axFrame = CGRectZero;
                                if (!MCAXCopyFrame(axItem, &axFrame)) continue;
                                if (axFrame.size.width < 10.0 || axFrame.size.width > 360.0 || axFrame.size.height < 14.0 || axFrame.size.height > 52.0) continue;
                                [appEntries addObject:[@{
                                    @"app": app,
                                    @"pid": @(pid),
                                    @"bundleID": bundleID,
                                    @"ownerName": localizedName,
                                    @"itemCount": @(0),
                                    @"idx": @(idx),
                                    @"frame": [NSValue valueWithRect:axFrame],
                                    @"title": MCAXCopyStringAttr(axItem, kAXTitleAttribute) ?: @"",
                                    @"desc":  MCAXCopyStringAttr(axItem, kAXDescriptionAttribute) ?: @"",
                                    @"ident": MCAXCopyStringAttr(axItem, CFSTR("AXIdentifier")) ?: @"",
                                    @"axElement": (__bridge id)axItem
                                } mutableCopy]];
                            }
                            if (appEntries.count > 0) {
                                NSNumber *validCount = @(appEntries.count);
                                for (NSMutableDictionary *entry in appEntries) {
                                    entry[@"itemCount"] = validCount;
                                }
                                @synchronized(lock) {
                                    [discoveredPIDs addObject:@(pid)];
                                    [rawAXEntries addObjectsFromArray:appEntries];
                                }
                            }
                        }
                    }
                    CFRelease(extrasBar);
                }
                CFRelease(axApp);
            });
        }

        [rawAXEntries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSString *ba = a[@"bundleID"], *bb = b[@"bundleID"];
            BOOL aSys = ([ba isEqualToString:@"com.apple.controlcenter"] || [ba isEqualToString:@"com.apple.systemuiserver"]);
            BOOL bSys = ([bb isEqualToString:@"com.apple.controlcenter"] || [bb isEqualToString:@"com.apple.systemuiserver"]);
            if (aSys != bSys) return aSys ? NSOrderedDescending : NSOrderedAscending;
            CGRect ra = [a[@"frame"] rectValue], rb = [b[@"frame"] rectValue];
            if (ra.origin.x < rb.origin.x) return NSOrderedAscending;
            if (ra.origin.x > rb.origin.x) return NSOrderedDescending;
            NSComparisonResult byBid = [ba compare:bb];
            if (byBid != NSOrderedSame) return byBid;
            NSUInteger ia = [a[@"idx"] unsignedIntegerValue], ib = [b[@"idx"] unsignedIntegerValue];
            if (ia < ib) return NSOrderedAscending;
            if (ia > ib) return NSOrderedDescending;
            return NSOrderedSame;
        }];

        BOOL (^inNotch)(CGRect) = ^BOOL(CGRect b) {
            if (NSIsEmptyRect(auxLeft) || NSIsEmptyRect(auxRight)) return NO;
            CGFloat nMin = NSMaxX(auxLeft), nMax = NSMinX(auxRight);
            return (nMax > nMin) && (CGRectGetMaxX(b) > nMin + 1.0 && CGRectGetMinX(b) < nMax - 1.0);
        };

        dispatch_async(dispatch_get_main_queue(), ^{
            MCScanner *strongSelf = weakSelf;
            if (!strongSelf) return;

            if (hasAX) {
                if (doFullProbe) {
                    [strongSelf.knownMenuBarPIDs removeAllObjects];
                    strongSelf.hasCompletedColdScan = YES;
                }
                [strongSelf.knownMenuBarPIDs unionSet:discoveredPIDs];
            }

            NSMutableArray<MCMenuBarItem *> *results = [NSMutableArray array];
            NSMutableSet<NSString *> *claimedSlots = [NSMutableSet set];
            NSMutableSet<NSString *> *seenStableKeys = [NSMutableSet set];
            NSMutableArray<NSValue *> *claimedAXRects = [NSMutableArray array];
            BOOL axScannedAny = NO;

            for (NSDictionary *entry in rawAXEntries) {
                CGRect axFrame = [entry[@"frame"] rectValue];
                NSString *bundleID = entry[@"bundleID"];
                NSString *ownerName = entry[@"ownerName"];
                NSString *axTitle = entry[@"title"];
                NSString *axDesc = entry[@"desc"];
                NSString *axIdent = entry[@"ident"];
                NSUInteger idx = [entry[@"idx"] unsignedIntegerValue];
                NSUInteger itemCount = [entry[@"itemCount"] unsignedIntegerValue];
                pid_t pid = [entry[@"pid"] intValue];
                NSRunningApplication *app = entry[@"app"];

                if ([axIdent hasPrefix:@"com.menucenter."] ||
                    [axIdent isEqualToString:@"Clock"] || [axDesc isEqualToString:@"时钟"] || [axDesc isEqualToString:@"Clock"] ||
                    [axIdent hasPrefix:@"BentoBox"] || [axDesc isEqualToString:@"控制中心"] || [axDesc isEqualToString:@"Control Center"]) {
                    continue;
                }
                if (axFrame.origin.x > screenMaxX - 175.0 && axFrame.size.width > 130.0) continue;

                if (fabs(axFrame.origin.x) > 0.5) {
                    BOOL overlaps = NO;
                    for (NSValue *rv in claimedAXRects) {
                        CGRect er = [rv rectValue];
                        if (MCRectsOverlapHorizontally(er, axFrame, 0.70)) {
                            overlaps = YES; break;
                        }
                    }
                    if (overlaps) continue;
                }

                NSString *matchedSlot = nil;
                CGRect matchedCGRect = CGRectZero;
                CGWindowID matchedWID = 0;
                BOOL matchedOnScr = NO;
                NSInteger bestSlotScore = NSIntegerMin;
                CGFloat bestCenterDist = CGFLOAT_MAX;
                CGFloat axMidX = CGRectGetMidX(axFrame);
                for (NSString *sk in cgSlotOrder) {
                    NSArray<NSDictionary *> *grp = cgSlots[sk];
                    CGRect cgR = CGRectZero;
                    CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)grp.firstObject[(id)kCGWindowBounds], &cgR);
                    CGFloat centerDist = fabs(axMidX - CGRectGetMidX(cgR));
                    BOOL containedWithSlack = (CGRectGetMinX(axFrame) >= CGRectGetMinX(cgR) - 4.0 &&
                                               CGRectGetMaxX(axFrame) <= CGRectGetMaxX(cgR) + 4.0);
                    if (centerDist <= 10.0 && containedWithSlack && MCRectsOverlapHorizontally(axFrame, cgR, 0.70)) {
                        NSDictionary *bestWin = nil;
                        NSInteger grpScore = NSIntegerMin;
                        for (NSDictionary *w in grp) {
                            NSString *wn = w[(id)kCGWindowName] ?: @"";
                            BOOL isProxy = MCLooksLikeBundleID(wn) && ![wn hasSuffix:@".statusItem"] && ![wn hasPrefix:@"com.apple.menuextra."];
                            if (isProxy) continue;
                            BOOL wOnScr = [w[(id)kCGWindowIsOnscreen] boolValue];
                            NSInteger score = (wOnScr ? 50 : 0) + (wn.length > 0 ? 20 : 0) + ((wn.length > 0 && ![wn hasPrefix:@"Item-"]) ? 10 : 0);
                            if (score > grpScore) {
                                grpScore = score;
                                bestWin = w;
                            }
                        }
                        if (!bestWin) continue;
                        if (grpScore > bestSlotScore || (grpScore == bestSlotScore && centerDist < bestCenterDist)) {
                            bestSlotScore = grpScore;
                            bestCenterDist = centerDist;
                            matchedSlot = sk;
                            CGRect winR = CGRectZero;
                            if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bestWin[(id)kCGWindowBounds], &winR)) {
                                matchedCGRect = winR;
                            } else {
                                matchedCGRect = cgR;
                            }
                            matchedWID = (CGWindowID)[bestWin[(id)kCGWindowNumber] unsignedIntValue];
                            matchedOnScr = [bestWin[(id)kCGWindowIsOnscreen] boolValue];
                        }
                    }
                }
                if (matchedSlot) {
                    if ([claimedSlots containsObject:matchedSlot]) continue;
                    [claimedSlots addObject:matchedSlot];
                }

                BOOL isSystemHost = ([bundleID isEqualToString:@"com.apple.controlcenter"] || [bundleID isEqualToString:@"com.apple.systemuiserver"]);
                if (isSystemHost && axIdent.length == 0 && axDesc.length == 0 && axTitle.length == 0 && !matchedSlot) {
                    continue;
                }
                axScannedAny = YES;

                NSString *stableKey = nil;
                if (isSystemHost) {
                    NSString *subKey = axIdent.length > 0 ? axIdent : (axDesc.length > 0 ? axDesc : (axTitle.length > 0 ? axTitle : [NSString stringWithFormat:@"%lu", (unsigned long)idx]));
                    stableKey = [NSString stringWithFormat:@"%@::%@", bundleID, subKey];
                    stableKey = MCNormalizeLegacyKey(stableKey) ?: stableKey;
                } else if (bundleID.length > 0) {
                    stableKey = (itemCount > 1) ? [NSString stringWithFormat:@"%@#%lu", bundleID, (unsigned long)idx] : bundleID;
                } else {
                    stableKey = [NSString stringWithFormat:@"pid%d#%lu", pid, (unsigned long)idx];
                }

                if ([ignoredSnapshot containsObject:stableKey] || [seenStableKeys containsObject:stableKey]) continue;
                [seenStableKeys addObject:stableKey];

                CGRect resolvedFrame = matchedSlot ? matchedCGRect : axFrame;
                if (fabs(resolvedFrame.origin.x) > 0.5) {
                    [claimedAXRects addObject:[NSValue valueWithRect:resolvedFrame]];
                }
                MCMenuBarItem *model = [[MCMenuBarItem alloc] init];
                model.windowID = matchedWID;
                model.ownerPID = pid;
                model.ownerName = ownerName;
                model.bundleID = bundleID;
                model.stableKey = stableKey;
                model.frame = resolvedFrame;
                model.isOnScreen = (matchedOnScr && !inNotch(resolvedFrame) && resolvedFrame.origin.x >= screenMinX && CGRectGetMaxX(resolvedFrame) <= screenMaxX);
                model.isOffscreen = !model.isOnScreen;
                model.isPinned = [pinnedSnapshot containsObject:stableKey];
                model.axElement = entry[@"axElement"];

                if (isSystemHost) {
                    NSString *rawDisplay = axDesc.length > 0 ? axDesc : (axTitle.length > 0 ? axTitle : (axIdent.length > 0 ? axIdent : ownerName));
                    model.displayName = MCFriendlySystemName(axIdent, rawDisplay);
                    model.iconImage = MCSystemSymbolForItem(axIdent, axDesc, axTitle, model.displayName);
                } else if ([bundleID isEqualToString:@"com.apple.TextInputMenuAgent"]) {
                    model.displayName = MCLocalized(@"输入法", @"Input Source");
                    model.iconImage = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:@"Input"];
                    model.iconImage.template = YES;
                } else {
                    model.displayName = ownerName.length > 0 ? ownerName : (axDesc.length > 0 ? axDesc : bundleID);
                    BOOL hasReal = NO;
                    model.iconImage = [strongSelf.iconService cachedAppIconForBundleID:bundleID app:app fallbackName:model.displayName hasRealIcon:&hasReal];
                    model.hasRealAppIcon = hasReal;
                }

                BOOL keepColorful = [strongSelf.iconService shouldKeepColorfulIconForItem:model preferColorfulAppIcons:preferColorful iconOverrides:iconOverridesSnapshot];
                if (!keepColorful) {
                    NSImage *cached = iconCacheSnapshot[model.stableKey];
                    if (cached) { model.iconImage = cached; model.isLiveCaptured = YES; }
                }
                [results addObject:model];
            }

            // Hybrid CGWindow fallback
            for (NSString *slotKey in cgSlotOrder) {
                if ([claimedSlots containsObject:slotKey]) continue;
                NSArray<NSDictionary *> *group = cgSlots[slotKey];
                if (group.count == 0) continue;

                BOOL skipSlot = NO;
                NSDictionary *visualWin = nil;
                NSString *detectedBundleID = nil;
                NSString *specificName = nil;
                for (NSDictionary *info in group) {
                    NSString *name = info[(id)kCGWindowName] ?: @"";
                    if ([name hasPrefix:@"com.menucenter."] || [name isEqualToString:@"Clock"] || [name hasPrefix:@"BentoBox"]) {
                        skipSlot = YES; break;
                    }
                    if (MCLooksLikeBundleID(name)) {
                        if (!detectedBundleID || name.length < detectedBundleID.length) detectedBundleID = name;
                    } else if (name.length > 0 && ![name hasPrefix:@"Item-"]) {
                        specificName = name;
                    }
                    BOOL isProxy = MCLooksLikeBundleID(name) && ![name hasSuffix:@".statusItem"] && ![name hasPrefix:@"com.apple.menuextra."];
                    if (!isProxy && (!visualWin || [info[(id)kCGWindowIsOnscreen] boolValue])) visualWin = info;
                }
                if (skipSlot) continue;
                if (axScannedAny && !detectedBundleID && !specificName) continue;
                if (!specificName && MCIsSystemMenuHostBundleID(detectedBundleID ?: @"")) continue;

                NSDictionary *chosen = visualWin ?: group.firstObject;
                CGRect bounds = CGRectZero;
                CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)chosen[(id)kCGWindowBounds], &bounds);
                BOOL cgOnScr = [chosen[(id)kCGWindowIsOnscreen] boolValue];
                if (fabs(bounds.origin.x) <= 0.5 && !cgOnScr) continue;
                if (bounds.origin.x > screenMaxX - 175.0 && bounds.size.width > 130.0) continue;

                if (axScannedAny) {
                    BOOL nearAX = NO;
                    for (NSValue *rv in claimedAXRects) {
                        CGRect er = [rv rectValue];
                        if (MCRectsOverlapHorizontally(er, bounds, 0.65)) {
                            nearAX = YES; break;
                        }
                    }
                    if (nearAX) continue;
                }

                CGWindowID wid = visualWin ? (CGWindowID)[visualWin[(id)kCGWindowNumber] unsignedIntValue] : 0;
                NSString *rawKey = (specificName.length > 0 && (!detectedBundleID || MCIsSystemMenuHostBundleID(detectedBundleID))) ? specificName : (detectedBundleID ?: [NSString stringWithFormat:@"wid-%u", (unsigned int)[chosen[(id)kCGWindowNumber] unsignedIntValue]]);
                NSString *stableKey = MCNormalizeLegacyKey(rawKey) ?: rawKey;
                if ([ignoredSnapshot containsObject:stableKey] || [seenStableKeys containsObject:stableKey]) continue;
                [seenStableKeys addObject:stableKey];

                MCMenuBarItem *model = [[MCMenuBarItem alloc] init];
                model.windowID = wid;
                model.ownerPID = (pid_t)[chosen[(id)kCGWindowOwnerPID] intValue];
                model.ownerName = chosen[(id)kCGWindowOwnerName] ?: @"App";
                model.bundleID = detectedBundleID;
                model.stableKey = stableKey;
                model.frame = bounds;
                model.isOnScreen = (cgOnScr && !inNotch(bounds) && bounds.origin.x >= screenMinX && CGRectGetMaxX(bounds) <= screenMaxX);
                model.isOffscreen = !model.isOnScreen;
                model.isPinned = [pinnedSnapshot containsObject:stableKey];

                BOOL isCanonicalSys = ([stableKey hasPrefix:@"com.apple.controlcenter::"] || [stableKey hasPrefix:@"com.apple.systemuiserver::"]);
                if (detectedBundleID.length > 0 && !isCanonicalSys) {
                    BOOL hasReal = NO;
                    NSURL *appURL = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:detectedBundleID];
                    if (appURL) {
                        NSString *appName = [[NSFileManager defaultManager] displayNameAtPath:appURL.path];
                        if ([appName hasSuffix:@".app"]) appName = [appName substringToIndex:appName.length - 4];
                        model.displayName = appName ?: detectedBundleID;
                    }
                    model.iconImage = [strongSelf.iconService cachedAppIconForBundleID:detectedBundleID app:nil fallbackName:(model.displayName ?: detectedBundleID) hasRealIcon:&hasReal];
                    model.hasRealAppIcon = hasReal;
                }
                if (!model.displayName) {
                    model.displayName = MCFriendlySystemName(rawKey, specificName ?: model.ownerName);
                }
                if (!model.iconImage) {
                    model.iconImage = MCSystemSymbolForItem(rawKey, model.displayName, @"", model.displayName);
                }
                BOOL keepColorful = [strongSelf.iconService shouldKeepColorfulIconForItem:model preferColorfulAppIcons:preferColorful iconOverrides:iconOverridesSnapshot];
                if (!keepColorful) {
                    NSImage *cached = iconCacheSnapshot[model.stableKey];
                    if (cached) { model.iconImage = cached; model.isLiveCaptured = YES; }
                }
                [results addObject:model];
            }

            MCSortItems(results, customOrderSnapshot);
            strongSelf.isScanning = NO;
            if (completion) completion(results);

            if (strongSelf.hasPendingScan) {
                NSArray<void (^)(NSArray<MCMenuBarItem *> *)> *queued = [strongSelf.pendingCompletions copy];
                [strongSelf.pendingCompletions removeAllObjects];
                BOOL nextFull = strongSelf.pendingForceFullProbe;
                strongSelf.hasPendingScan = NO;
                strongSelf.pendingForceFullProbe = NO;
                NSScreen *nextScreen = strongSelf.activeScreenProvider ? strongSelf.activeScreenProvider() : [NSScreen mainScreen];
                [strongSelf scanAsyncOnScreen:nextScreen forceFullProbe:nextFull completion:^(NSArray<MCMenuBarItem *> *nextItems) {
                    for (void (^cb)(NSArray<MCMenuBarItem *> *) in queued) {
                        cb(nextItems);
                    }
                }];
            }
        });
    });
}

@end
