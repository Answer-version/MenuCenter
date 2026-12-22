#import "MCScanner.h"
#import <ApplicationServices/ApplicationServices.h>
#import "MCCommon.h"

@interface MCScanner ()
@property (nonatomic, strong) MCPreferences *preferences;
@property (nonatomic, strong) MCIconService *iconService;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *knownMenuBarPIDs;
@property (nonatomic, assign) BOOL hasCompletedColdScan;
@property (nonatomic, assign) BOOL isScanning;
@property (nonatomic, assign) BOOL pendingFollowUpScan;
@property (nonatomic, strong) dispatch_queue_t scanQueue;
@end

@implementation MCScanner

- (instancetype)initWithPreferences:(MCPreferences *)preferences iconService:(MCIconService *)iconService {
    self = [super init];
    if (self) {
        _preferences = preferences;
        _iconService = iconService;
        _knownMenuBarPIDs = [NSMutableSet set];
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
        if (completion) {
            self.pendingFollowUpScan = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!weakSelf) return;
                [weakSelf scanAsyncOnScreen:activeScreen forceFullProbe:NO completion:completion];
            });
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
    BOOL doFullProbe = (forceFullProbe || !self.hasCompletedColdScan || self.knownMenuBarPIDs.count == 0);

    NSSet<NSNumber *> *knownSnapshot = [self.knownMenuBarPIDs copy];
    NSSet<NSString *> *ignoredSnapshot = [self.preferences.ignoredKeys copy];
    NSSet<NSString *> *pinnedSnapshot = [self.preferences.pinnedKeys copy];
    NSArray<NSString *> *customOrderSnapshot = [self.preferences.customOrder copy];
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
                    CFTypeRef children = NULL;
                    if (AXUIElementCopyAttributeValue((AXUIElementRef)extrasBar, kAXChildrenAttribute, &children) == kAXErrorSuccess && children) {
                        NSArray *axItems = (__bridge_transfer NSArray *)children;
                        if (axItems.count > 0) {
                            NSMutableArray<NSDictionary *> *appEntries = [NSMutableArray arrayWithCapacity:axItems.count];
                            for (NSUInteger idx = 0; idx < axItems.count; idx++) {
                                AXUIElementRef axItem = (__bridge AXUIElementRef)axItems[idx];
                                CGRect axFrame = CGRectZero;
                                if (!MCAXCopyFrame(axItem, &axFrame)) continue;
                                if (axFrame.size.width < 10.0 || axFrame.size.width > 360.0 || axFrame.size.height < 14.0 || axFrame.size.height > 52.0) continue;
                                [appEntries addObject:@{
                                    @"app": app,
                                    @"pid": @(pid),
                                    @"bundleID": bundleID,
                                    @"ownerName": localizedName,
                                    @"itemCount": @(axItems.count),
                                    @"idx": @(idx),
                                    @"frame": [NSValue valueWithRect:axFrame],
                                    @"title": MCAXCopyStringAttr(axItem, kAXTitleAttribute) ?: @"",
                                    @"desc":  MCAXCopyStringAttr(axItem, kAXDescriptionAttribute) ?: @"",
                                    @"ident": MCAXCopyStringAttr(axItem, CFSTR("AXIdentifier")) ?: @"",
                                    @"axElement": (__bridge id)axItem
                                }];
                            }
                            if (appEntries.count > 0) {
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
            return (ra.origin.x < rb.origin.x) ? NSOrderedAscending : NSOrderedDescending;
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
                        if (fabs(er.origin.x - axFrame.origin.x) <= 5.0 && fabs(er.size.width - axFrame.size.width) <= 5.0) {
                            overlaps = YES; break;
                        }
                    }
                    if (overlaps) continue;
                    [claimedAXRects addObject:[NSValue valueWithRect:axFrame]];
                }

                NSString *matchedSlot = nil;
                CGWindowID matchedWID = 0;
                BOOL matchedOnScr = NO;
                for (NSString *sk in cgSlotOrder) {
                    NSArray<NSDictionary *> *grp = cgSlots[sk];
                    CGRect cgR = CGRectZero;
                    CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)grp.firstObject[(id)kCGWindowBounds], &cgR);
                    if (fabs(cgR.origin.x - axFrame.origin.x) <= 6.0 && fabs(cgR.size.width - axFrame.size.width) <= 6.0) {
                        matchedSlot = sk;
                        for (NSDictionary *w in grp) {
                            NSString *wn = w[(id)kCGWindowName] ?: @"";
                            BOOL isProxy = MCLooksLikeBundleID(wn) && ![wn hasSuffix:@".statusItem"] && ![wn hasPrefix:@"com.apple.menuextra."];
                            if (!isProxy) {
                                matchedWID = (CGWindowID)[w[(id)kCGWindowNumber] unsignedIntValue];
                                matchedOnScr = [w[(id)kCGWindowIsOnscreen] boolValue];
                                break;
                            }
                        }
                        if (matchedWID == 0) {
                            matchedWID = (CGWindowID)[grp.firstObject[(id)kCGWindowNumber] unsignedIntValue];
                            matchedOnScr = [grp.firstObject[(id)kCGWindowIsOnscreen] boolValue];
                        }
                        break;
                    }
                }
                if (matchedSlot) {
                    if ([claimedSlots containsObject:matchedSlot]) continue;
                    [claimedSlots addObject:matchedSlot];
                }

                axScannedAny = YES;

                BOOL isSystemHost = ([bundleID isEqualToString:@"com.apple.controlcenter"] || [bundleID isEqualToString:@"com.apple.systemuiserver"]);
                NSString *stableKey = nil;
                if (isSystemHost) {
                    NSString *subKey = axIdent.length > 0 ? axIdent : (axDesc.length > 0 ? axDesc : (axTitle.length > 0 ? axTitle : [NSString stringWithFormat:@"%lu", (unsigned long)idx]));
                    stableKey = [NSString stringWithFormat:@"%@::%@", bundleID, subKey];
                } else if (bundleID.length > 0) {
                    stableKey = (itemCount > 1) ? [NSString stringWithFormat:@"%@#%lu", bundleID, (unsigned long)idx] : bundleID;
                } else {
                    stableKey = [NSString stringWithFormat:@"pid%d#%lu", pid, (unsigned long)idx];
                }

                if ([ignoredSnapshot containsObject:stableKey] || [seenStableKeys containsObject:stableKey]) continue;
                [seenStableKeys addObject:stableKey];

                MCMenuBarItem *model = [[MCMenuBarItem alloc] init];
                model.windowID = matchedWID;
                model.ownerPID = pid;
                model.ownerName = ownerName;
                model.bundleID = bundleID;
                model.stableKey = stableKey;
                model.frame = axFrame;
                model.isOnScreen = (matchedOnScr && !inNotch(axFrame) && axFrame.origin.x >= screenMinX && CGRectGetMaxX(axFrame) <= screenMaxX);
                model.isOffscreen = !model.isOnScreen;
                model.isPinned = [pinnedSnapshot containsObject:stableKey];
                model.axElement = entry[@"axElement"];

                if (isSystemHost) {
                    model.displayName = axDesc.length > 0 ? axDesc : (axTitle.length > 0 ? axTitle : (axIdent.length > 0 ? axIdent : ownerName));
                    if ([axIdent containsString:@"WiFi"] || [axDesc containsString:@"Wi-Fi"] || [axDesc containsString:@"无线"]) {
                        model.iconImage = [NSImage imageWithSystemSymbolName:@"wifi" accessibilityDescription:@"Wi-Fi"];
                    } else if ([axIdent containsString:@"Battery"] || [axDesc containsString:@"电池"] || [axDesc containsString:@"Battery"]) {
                        model.iconImage = [NSImage imageWithSystemSymbolName:@"battery.100" accessibilityDescription:@"Battery"];
                    } else if ([axIdent containsString:@"vpn"] || [axDesc containsString:@"VPN"]) {
                        model.iconImage = [NSImage imageWithSystemSymbolName:@"network.badge.shield.half.filled" accessibilityDescription:@"VPN"];
                    } else {
                        model.iconImage = [NSImage imageWithSystemSymbolName:@"menubar.rectangle" accessibilityDescription:model.displayName];
                    }
                    model.iconImage.template = YES;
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

                BOOL keepColorful = (preferColorful && model.hasRealAppIcon && axFrame.size.width <= 58.0);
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

                NSDictionary *chosen = visualWin ?: group.firstObject;
                CGRect bounds = CGRectZero;
                CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)chosen[(id)kCGWindowBounds], &bounds);
                if (bounds.origin.x > screenMaxX - 175.0 && bounds.size.width > 130.0) continue;

                if (axScannedAny) {
                    BOOL nearAX = NO;
                    for (NSValue *rv in claimedAXRects) {
                        CGRect er = [rv rectValue];
                        if (fabs(er.origin.x - bounds.origin.x) <= 10.0 && fabs(er.size.width - bounds.size.width) <= 6.0) {
                            nearAX = YES; break;
                        }
                    }
                    if (nearAX) continue;
                }

                CGWindowID wid = (CGWindowID)[chosen[(id)kCGWindowNumber] unsignedIntValue];
                NSString *stableKey = detectedBundleID ?: (specificName ?: [NSString stringWithFormat:@"wid-%u", wid]);
                if ([ignoredSnapshot containsObject:stableKey] || [seenStableKeys containsObject:stableKey]) continue;
                [seenStableKeys addObject:stableKey];

                MCMenuBarItem *model = [[MCMenuBarItem alloc] init];
                model.windowID = wid;
                model.ownerPID = (pid_t)[chosen[(id)kCGWindowOwnerPID] intValue];
                model.ownerName = chosen[(id)kCGWindowOwnerName] ?: @"App";
                model.bundleID = detectedBundleID;
                model.stableKey = stableKey;
                model.frame = bounds;
                BOOL cgOnScr = [chosen[(id)kCGWindowIsOnscreen] boolValue];
                model.isOnScreen = (cgOnScr && !inNotch(bounds) && bounds.origin.x >= screenMinX && CGRectGetMaxX(bounds) <= screenMaxX);
                model.isOffscreen = !model.isOnScreen;
                model.isPinned = [pinnedSnapshot containsObject:stableKey];

                if (detectedBundleID.length > 0) {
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
                if (!model.displayName) model.displayName = specificName ?: model.ownerName;
                if (!model.iconImage) {
                    model.iconImage = [NSImage imageWithSystemSymbolName:@"menubar.rectangle" accessibilityDescription:model.displayName];
                    model.iconImage.template = YES;
                }
                BOOL keepColorful = (preferColorful && model.hasRealAppIcon && bounds.size.width <= 58.0);
                if (!keepColorful) {
                    NSImage *cached = iconCacheSnapshot[model.stableKey];
                    if (cached) { model.iconImage = cached; model.isLiveCaptured = YES; }
                }
                [results addObject:model];
            }

            MCSortItems(results, customOrderSnapshot);
            strongSelf.isScanning = NO;
            if (completion) completion(results);

            if (strongSelf.pendingFollowUpScan) {
                strongSelf.pendingFollowUpScan = NO;
                [strongSelf scanAsyncOnScreen:activeScreen forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> * __unused unused) {}];
            }
        });
    });
}

@end
