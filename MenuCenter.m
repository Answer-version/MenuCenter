#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ServiceManagement/ServiceManagement.h>

static NSString * const kIgnoredItemsKey = @"com.menucenter.ignoredKeys";

// MARK: - Model
@interface MenuBarItemModel : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, copy) NSString *ownerName;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *stableKey;
@property (nonatomic, assign) CGRect frame;
@property (nonatomic, assign) BOOL isOffscreen;
@property (nonatomic, strong, nullable) NSImage *iconImage;
@end

@implementation MenuBarItemModel
@end

// MARK: - Glass Pill Button (Hover Scale + Press Feedback + Right Click)
@interface GlassPillButton : NSView
@property (nonatomic, copy, nullable) void (^onClick)(void);
@property (nonatomic, copy, nullable) void (^onRightClick)(NSEvent *event);
@property (nonatomic, assign) BOOL isHovering;
@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) BOOL isActive;
@property (nonatomic, assign) CGFloat pillRadius;
@end

@implementation GlassPillButton

- (instancetype)initWithFrame:(NSRect)frameRect radius:(CGFloat)radius {
    self = [super initWithFrame:frameRect];
    if (self) {
        _pillRadius = radius;
        self.wantsLayer = YES;
        self.layer.cornerRadius = radius;
        self.layer.masksToBounds = YES;
        [self updateAppearanceAnimated:NO];
    }
    return self;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) {
        [self removeTrackingArea:area];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event {
    self.isHovering = YES;
    [self updateAppearanceAnimated:YES];
}

- (void)mouseExited:(NSEvent *)event {
    self.isHovering = NO;
    self.isPressed = NO;
    [self updateAppearanceAnimated:YES];
}

- (void)mouseDown:(NSEvent *)event {
    self.isPressed = YES;
    [self updateAppearanceAnimated:YES];
}

- (void)mouseUp:(NSEvent *)event {
    self.isPressed = NO;
    [self updateAppearanceAnimated:YES];
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(pt, self.bounds) && self.onClick) {
        self.onClick();
    }
}

- (void)rightMouseUp:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(pt, self.bounds) && self.onRightClick) {
        self.onRightClick(event);
    }
}

- (void)setIsActive:(BOOL)isActive {
    _isActive = isActive;
    [self updateAppearanceAnimated:NO];
}

- (void)updateAppearanceAnimated:(BOOL)animated {
    CGFloat bgAlpha = self.isPressed ? 0.28 : ((self.isHovering || self.isActive) ? 0.20 : 0.10);
    CGFloat borderAlpha = (self.isHovering || self.isActive) ? 0.45 : 0.22;
    CGFloat scale = self.isPressed ? 0.96 : (self.isHovering ? 1.025 : 1.0);

    void (^apply)(void) = ^{
        self.layer.backgroundColor = [[NSColor labelColor] colorWithAlphaComponent:bgAlpha].CGColor;
        self.layer.borderColor = [[NSColor whiteColor] colorWithAlphaComponent:borderAlpha].CGColor;
        self.layer.borderWidth = 0.85;

        // Center-anchored scale transform
        CGFloat w = self.bounds.size.width;
        CGFloat h = self.bounds.size.height;
        CATransform3D t = CATransform3DIdentity;
        t = CATransform3DTranslate(t, w / 2.0, h / 2.0, 0);
        t = CATransform3DScale(t, scale, scale, 1.0);
        t = CATransform3DTranslate(t, -w / 2.0, -h / 2.0, 0);
        self.layer.transform = t;
    };

    if (animated) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.12;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            apply();
        } completionHandler:nil];
    } else {
        apply();
    }
}

@end

// MARK: - Flipped Clip View
@interface FlippedView : NSView
@end
@implementation FlippedView
- (BOOL)isFlipped { return YES; }
@end

// MARK: - Floating Non-Activating Panel with Esc Support
@interface FloatingControlPanel : NSPanel
@property (nonatomic, copy, nullable) void (^onEscape)(void);
@end
@implementation FloatingControlPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)cancelOperation:(id)sender {
    if (self.onEscape) self.onEscape();
}
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53 && self.onEscape) { // Esc
        self.onEscape();
        return;
    }
    [super keyDown:event];
}
@end

// MARK: - AppDelegate
@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSStatusItem *triggerItem;
@property (nonatomic, strong) NSStatusItem *spacerItem;
@property (nonatomic, strong) FloatingControlPanel *panel;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id rehideClickMonitor;
@property (nonatomic, assign) BOOL isHidingEnabled;
@property (nonatomic, assign) BOOL showHiddenOnly;
@property (nonatomic, strong) NSArray<MenuBarItemModel *> *items;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSImage *> *iconCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *ignoredKeys;
@property (nonatomic, strong, nullable) dispatch_block_t autoRehideFallback;
@property (nonatomic, assign) EventHotKeyRef hotKeyRef;
- (void)togglePanel;
@end

static OSStatus HotKeyHandler(EventHandlerCallRef nextHandler, EventRef theEvent, void *userData) {
    AppDelegate *delegate = (__bridge AppDelegate *)userData;
    dispatch_async(dispatch_get_main_queue(), ^{
        [delegate togglePanel];
    });
    return noErr;
}

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.isHidingEnabled = YES;
    self.showHiddenOnly = NO;
    self.iconCache = [NSMutableDictionary dictionary];

    NSArray *savedIgnored = [[NSUserDefaults standardUserDefaults] arrayForKey:kIgnoredItemsKey] ?: @[];
    self.ignoredKeys = [NSMutableSet setWithArray:savedIgnored];

    // Only set initial preferred positions on first launch so user's custom '/' position is preserved
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (![defaults objectForKey:@"NSStatusItem Preferred Position com.menucenter.trigger"]) {
        [defaults setDouble:1.0 forKey:@"NSStatusItem Preferred Position com.menucenter.trigger"];
    }
    if (![defaults objectForKey:@"NSStatusItem Preferred Position com.menucenter.spacer"]) {
        [defaults setDouble:2.0 forKey:@"NSStatusItem Preferred Position com.menucenter.spacer"];
    }
    [defaults synchronize];

    [self setupTriggerItem];
    [self setupSpacerItem];
    [self registerGlobalHotKey];

    // Auto-refresh icon cache when Light/Dark mode changes
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(themeDidChange:)
                                                            name:@"AppleInterfaceThemeChangedNotification"
                                                          object:nil];

    // Auto-detect newly launched apps and capture their menu bar icons
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(appDidLaunch:)
                                                               name:NSWorkspaceDidLaunchApplicationNotification
                                                             object:nil];

    [self captureAllIconsWhileVisibleAndOpenPanel:YES];
}

- (void)appDidLaunch:(NSNotification *)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshItems];
        NSMutableArray<MenuBarItemModel *> *missing = [NSMutableArray array];
        for (MenuBarItemModel *m in self.items) {
            if (!self.iconCache[@(m.windowID)]) {
                [missing addObject:m];
            }
        }
        if (missing.count > 0) {
            [self captureIconsWithScreenCaptureKitForItems:missing completion:nil];
        }
    });
}

- (void)themeDidChange:(NSNotification *)note {
    [self.iconCache removeAllObjects];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self captureAllIconsWhileVisibleAndOpenPanel:NO];
    });
}

- (void)registerGlobalHotKey {
    EventTypeSpec eventType;
    eventType.eventClass = kEventClassKeyboard;
    eventType.eventKind = kEventHotKeyPressed;
    InstallApplicationEventHandler(&HotKeyHandler, 1, &eventType, (__bridge void *)self, NULL);

    EventHotKeyID hotKeyID;
    hotKeyID.signature = 'MCTR';
    hotKeyID.id = 1;
    // Option + M (kVK_ANSI_M = 46)
    RegisterEventHotKey(kVK_ANSI_M, optionKey, hotKeyID, GetApplicationEventTarget(), 0, &_hotKeyRef);
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [self openPanel];
    return YES;
}

- (void)setupTriggerItem {
    self.triggerItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    self.triggerItem.autosaveName = @"com.menucenter.trigger";
    NSStatusBarButton *btn = self.triggerItem.button;
    if (btn) {
        NSImage *img = [NSImage imageWithSystemSymbolName:@"square.grid.2x2.fill" accessibilityDescription:@"MenuCenter"];
        img.template = YES;
        btn.image = img;
        btn.target = self;
        btn.action = @selector(togglePanel);
        btn.toolTip = @"MenuCenter (⌥M)";
    }
}

- (void)setupSpacerItem {
    self.spacerItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    self.spacerItem.autosaveName = @"com.menucenter.spacer";
    NSStatusBarButton *btn = self.spacerItem.button;
    if (btn) {
        NSImage *img = [NSImage imageWithSystemSymbolName:@"line.diagonal" accessibilityDescription:@"MenuCenter Separator"];
        img.template = YES;
        btn.image = img;
        btn.alphaValue = 0.45;
        btn.toolTip = @"按住 Command 将图标拖到此分隔符左侧即可收纳";
    }
    [self updateSpacerLength];
}

- (void)updateSpacerLength {
    if (!self.spacerItem) return;
    self.spacerItem.length = self.isHidingEnabled ? 10000.0 : 18.0;
}

- (void)captureAllIconsWhileVisibleAndOpenPanel:(BOOL)shouldOpen {
    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) {
        self.spacerItem.length = 18.0;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshItems];
        [self captureIconsWithScreenCaptureKitForItems:self.items completion:^{
            if (restoreHiding) {
                self.spacerItem.length = 10000.0;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (shouldOpen || (self.panel && self.panel.isVisible)) {
                    [self openPanel];
                }
            });
        }];
    });
}

- (void)captureIconsWithScreenCaptureKitForItems:(NSArray<MenuBarItemModel *> *)models completion:(void (^)(void))completion {
    if (!CGPreflightScreenCaptureAccess() || models.count == 0) {
        if (completion) completion();
        return;
    }

    NSMutableDictionary<NSNumber *, MenuBarItemModel *> *modelMap = [NSMutableDictionary dictionary];
    for (MenuBarItemModel *m in models) {
        modelMap[@(m.windowID)] = m;
    }

    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                               onScreenWindowsOnly:NO
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        if (error || !content) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion();
            });
            return;
        }

        dispatch_group_t group = dispatch_group_create();
        for (SCWindow *scWin in content.windows) {
            MenuBarItemModel *model = modelMap[@(scWin.windowID)];
            if (!model) continue;

            dispatch_group_enter(group);
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:scWin];
            SCStreamConfiguration *cfg = [[SCStreamConfiguration alloc] init];
            CGFloat scale = [NSScreen mainScreen].backingScaleFactor ?: 2.0;
            cfg.width = MAX(1, (size_t)(scWin.frame.size.width * scale));
            cfg.height = MAX(1, (size_t)(scWin.frame.size.height * scale));
            cfg.showsCursor = NO;
            cfg.scalesToFit = YES;

            [SCScreenshotManager captureImageWithFilter:filter
                                          configuration:cfg
                                      completionHandler:^(CGImageRef _Nullable sampleBuffer, NSError * _Nullable capErr) {
                if (sampleBuffer && !capErr) {
                    NSImage *img = [[NSImage alloc] initWithCGImage:sampleBuffer size:scWin.frame.size];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        model.iconImage = img;
                        self.iconCache[@(model.windowID)] = img;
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

- (NSScreen *)activeMenuBarScreen {
    if (self.triggerItem.button.window.screen) {
        return self.triggerItem.button.window.screen;
    }
    return [NSScreen mainScreen];
}

- (NSArray<MenuBarItemModel *> *)scanMenuBarWindows {
    CFArrayRef windowList = CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID);
    if (!windowList) return @[];

    pid_t myPID = [[NSProcessInfo processInfo] processIdentifier];
    NSScreen *activeScreen = [self activeMenuBarScreen];
    CGFloat screenMinX = activeScreen ? activeScreen.frame.origin.x : 0.0;
    CGFloat screenMaxX = activeScreen ? NSMaxX(activeScreen.frame) : 1440.0;

    NSMutableArray<MenuBarItemModel *> *results = [NSMutableArray array];
    NSMutableSet<NSString *> *seenKeys = [NSMutableSet set];

    NSArray *windows = (__bridge_transfer NSArray *)windowList;
    for (NSDictionary *info in windows) {
        NSNumber *layerNum = info[(id)kCGWindowLayer];
        if (!layerNum || layerNum.integerValue != 25) continue;

        NSNumber *pidNum = info[(id)kCGWindowOwnerPID];
        if (!pidNum || pidNum.intValue == myPID) continue;

        NSNumber *widNum = info[(id)kCGWindowNumber];
        NSDictionary *boundsDict = info[(id)kCGWindowBounds];
        if (!widNum || !boundsDict) continue;

        CGRect bounds = CGRectZero;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)boundsDict, &bounds)) continue;

        if (bounds.origin.y > 5.0 || bounds.size.width < 12.0 || bounds.size.height < 18.0 || bounds.size.height > 48.0) continue;

        NSString *ownerName = info[(id)kCGWindowOwnerName] ?: @"App";
        if ([ownerName isEqualToString:@"Window Server"]) continue;
        // Skip only the far-right macOS system clock strip
        if (bounds.origin.x > screenMaxX - 175.0 && bounds.size.width > 130.0) continue;

        NSString *key = [NSString stringWithFormat:@"%u", widNum.unsignedIntValue];
        if ([seenKeys containsObject:key]) continue;
        [seenKeys addObject:key];

        NSString *title = info[(id)kCGWindowName] ?: @"";
        NSString *display = (title.length > 0 && ![title hasPrefix:@"Item-"]) ? title : ownerName;
        NSString *stableKey = [NSString stringWithFormat:@"%@-%d-%d", ownerName, (int)bounds.size.width, widNum.unsignedIntValue];

        if ([self.ignoredKeys containsObject:stableKey]) continue;

        MenuBarItemModel *model = [[MenuBarItemModel alloc] init];
        model.windowID = (CGWindowID)widNum.unsignedIntValue;
        model.ownerPID = (pid_t)pidNum.intValue;
        model.ownerName = ownerName;
        model.displayName = display;
        model.stableKey = stableKey;
        model.frame = bounds;
        model.isOffscreen = (CGRectGetMaxX(bounds) <= screenMinX || bounds.origin.x < screenMinX || bounds.origin.x > screenMaxX);

        NSImage *cached = self.iconCache[@(model.windowID)];
        if (cached) {
            model.iconImage = cached;
        } else {
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:model.ownerPID];
            model.iconImage = app.icon;
        }

        [results addObject:model];
    }

    [results sortUsingComparator:^NSComparisonResult(MenuBarItemModel *a, MenuBarItemModel *b) {
        if (a.isOffscreen != b.isOffscreen) {
            return a.isOffscreen ? NSOrderedAscending : NSOrderedDescending;
        }
        return (a.frame.origin.x < b.frame.origin.x) ? NSOrderedAscending : NSOrderedDescending;
    }];

    return results;
}

- (void)refreshItems {
    self.items = [self scanMenuBarWindows];
}

- (void)togglePanel {
    if (self.panel && self.panel.isVisible) {
        [self closePanel];
    } else {
        [self openPanel];
    }
}

- (void)closePanel {
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
        self.globalClickMonitor = nil;
    }
    if (!self.panel || !self.panel.isVisible) return;
    __weak typeof(self) weakSelf = self;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.11;
        weakSelf.panel.animator.alphaValue = 0.0;
    } completionHandler:^{
        [weakSelf.panel orderOut:nil];
        weakSelf.panel.alphaValue = 1.0;
    }];
}

- (void)openPanel {
    [self refreshItems];

    CGFloat panelWidth = 344.0;
    NSView *content = [self buildControlCenterContentWithWidth:panelWidth];
    CGFloat panelHeight = content.frame.size.height;

    __weak typeof(self) weakSelf = self;
    BOOL wasVisible = (self.panel && self.panel.isVisible);
    if (!self.panel) {
        self.panel = [[FloatingControlPanel alloc] initWithContentRect:NSMakeRect(0, 0, panelWidth, panelHeight)
                                                             styleMask:(NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskBorderless)
                                                               backing:NSBackingStoreBuffered
                                                                 defer:NO];
        self.panel.floatingPanel = YES;
        self.panel.level = NSStatusWindowLevel;
        self.panel.backgroundColor = [NSColor clearColor];
        self.panel.opaque = NO;
        self.panel.hasShadow = YES;
        self.panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary);
        self.panel.onEscape = ^{
            [weakSelf closePanel];
        };
    }

    self.panel.contentView = content;
    [self.panel setContentSize:NSMakeSize(panelWidth, panelHeight)];
    [self positionPanel];

    if (!wasVisible) {
        self.panel.alphaValue = 0.0;
        [self.panel makeKeyAndOrderFront:nil];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.13;
            weakSelf.panel.animator.alphaValue = 1.0;
        } completionHandler:nil];
    } else {
        self.panel.alphaValue = 1.0;
        [self.panel makeKeyAndOrderFront:nil];
    }

    // Incremental capture: only capture icons missing from cache to eliminate flicker
    NSMutableArray<MenuBarItemModel *> *missing = [NSMutableArray array];
    for (MenuBarItemModel *m in self.items) {
        if (!self.iconCache[@(m.windowID)]) {
            [missing addObject:m];
        }
    }
    if (missing.count > 0) {
        [self captureIconsWithScreenCaptureKitForItems:missing completion:^{
            if (weakSelf.panel && weakSelf.panel.isVisible) {
                NSView *updated = [weakSelf buildControlCenterContentWithWidth:panelWidth];
                weakSelf.panel.contentView = updated;
            }
        }];
    }

    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
    }
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent *event) {
        [weakSelf closePanel];
    }];
}

- (void)positionPanel {
    NSStatusBarButton *btn = self.triggerItem.button;
    if (!btn || !btn.window) return;

    NSRect btnFrame = btn.window.frame;
    NSRect screenFrame = btn.window.screen ? btn.window.screen.visibleFrame : [NSScreen mainScreen].visibleFrame;

    CGFloat x = NSMaxX(btnFrame) - self.panel.frame.size.width;
    CGFloat y = NSMinY(btnFrame) - self.panel.frame.size.height - 8.0;

    if (x < NSMinX(screenFrame) + 8.0) x = NSMinX(screenFrame) + 8.0;
    if (x + self.panel.frame.size.width > NSMaxX(screenFrame) - 8.0) {
        x = NSMaxX(screenFrame) - self.panel.frame.size.width - 8.0;
    }

    [self.panel setFrameOrigin:NSMakePoint(x, y)];
}

static NSImage *RoundedMaskImage(CGFloat radius) {
    CGFloat edge = radius * 2.0 + 2.0;
    NSImage *mask = [NSImage imageWithSize:NSMakeSize(edge, edge) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        [[NSColor blackColor] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:dstRect xRadius:radius yRadius:radius] fill];
        return YES;
    }];
    mask.capInsets = NSEdgeInsetsMake(radius, radius, radius, radius);
    mask.resizingMode = NSImageResizingModeStretch;
    return mask;
}

- (NSView *)buildControlCenterContentWithWidth:(CGFloat)width {
    CGFloat pad = 14.0;
    CGFloat innerW = width - pad * 2;
    BOOL hasAX = AXIsProcessTrusted();
    BOOL hasScreenCap = CGPreflightScreenCaptureAccess();

    NSMutableArray<MenuBarItemModel *> *displayItems = [NSMutableArray array];
    for (MenuBarItemModel *item in self.items) {
        if (self.showHiddenOnly && !item.isOffscreen) continue;
        [displayItems addObject:item];
    }

    CGFloat headerH = 50.0;
    CGFloat permCount = (hasAX ? 0 : 1) + (hasScreenCap ? 0 : 1);
    CGFloat permAreaH = permCount > 0 ? (permCount * 36.0 + (permCount - 1) * 8.0 + 10.0) : 0.0;

    // 4-column Control Center bento grid
    NSInteger cols = 4;
    CGFloat tileGap = 10.0;
    CGFloat tileW = (innerW - tileGap * (cols - 1)) / cols;
    CGFloat tileH = 54.0;

    NSMutableArray<NSValue *> *tileRects = [NSMutableArray arrayWithCapacity:displayItems.count];
    NSInteger curCol = 0;
    NSInteger curRow = 0;
    for (MenuBarItemModel *item in displayItems) {
        NSInteger span = (item.frame.size.width > 58.0) ? 2 : 1;
        if (curCol + span > cols) {
            curCol = 0;
            curRow++;
        }
        CGFloat tx = curCol * (tileW + tileGap);
        CGFloat ty = curRow * (tileH + tileGap);
        CGFloat tw = (span == 2) ? (tileW * 2.0 + tileGap) : tileW;
        [tileRects addObject:[NSValue valueWithRect:NSMakeRect(tx, ty, tw, tileH)]];
        curCol += span;
        if (curCol >= cols) {
            curCol = 0;
            curRow++;
        }
    }
    NSInteger totalRows = (displayItems.count == 0) ? 0 : (curCol > 0 ? curRow + 1 : curRow);
    CGFloat gridContentH = totalRows > 0 ? (totalRows * tileH + (totalRows - 1) * tileGap) : 84.0;
    CGFloat scrollH = MIN(gridContentH, 340.0);

    CGFloat footerH = 30.0;
    CGFloat totalH = pad + headerH + 12.0 + permAreaH + scrollH + 12.0 + footerH + pad;

    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, totalH)];
    root.material = NSVisualEffectMaterialHUDWindow;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;
    root.maskImage = RoundedMaskImage(26.0);
    root.wantsLayer = YES;
    root.layer.cornerRadius = 26.0;
    root.layer.masksToBounds = YES;
    root.layer.borderColor = [[NSColor whiteColor] colorWithAlphaComponent:0.30].CGColor;
    root.layer.borderWidth = 1.0;

    CGFloat y = totalH - pad;
    __weak typeof(self) weakSelf = self;

    // 1. Header Row
    y -= headerH;
    CGFloat refreshW = 48.0;
    CGFloat filterW = 54.0;
    CGFloat toggleW = innerW - refreshW - filterW - 16.0;

    GlassPillButton *togglePill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad, y, toggleW, headerH) radius:24.0];
    togglePill.onClick = ^{
        weakSelf.isHidingEnabled = !weakSelf.isHidingEnabled;
        [weakSelf updateSpacerLength];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf openPanel];
        });
    };

    NSView *circleBadge = [[NSView alloc] initWithFrame:NSMakeRect(9, 9, 32, 32)];
    circleBadge.wantsLayer = YES;
    circleBadge.layer.cornerRadius = 16.0;
    circleBadge.layer.backgroundColor = self.isHidingEnabled
        ? [NSColor controlAccentColor].CGColor
        : [[NSColor labelColor] colorWithAlphaComponent:0.14].CGColor;
    NSImageView *eyeIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(7, 7, 18, 18)];
    eyeIcon.image = [NSImage imageWithSystemSymbolName:(self.isHidingEnabled ? @"eye.slash.fill" : @"eye.fill") accessibilityDescription:nil];
    eyeIcon.contentTintColor = self.isHidingEnabled ? [NSColor whiteColor] : [NSColor labelColor];
    [circleBadge addSubview:eyeIcon];
    [togglePill addSubview:circleBadge];

    NSTextField *tTitle = [NSTextField labelWithString:@"菜单栏收纳"];
    tTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    tTitle.frame = NSMakeRect(48, 25, toggleW - 56, 17);
    [togglePill addSubview:tTitle];

    NSTextField *tSub = [NSTextField labelWithString:(self.isHidingEnabled ? @"已自动隐藏 · ⌥M" : @"全部展开 · ⌥M")];
    tSub.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
    tSub.textColor = [NSColor secondaryLabelColor];
    tSub.frame = NSMakeRect(48, 8, toggleW - 56, 15);
    [togglePill addSubview:tSub];
    [root addSubview:togglePill];

    GlassPillButton *filterPill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad + toggleW + 8, y, filterW, headerH) radius:24.0];
    filterPill.isActive = self.showHiddenOnly;
    filterPill.onClick = ^{
        weakSelf.showHiddenOnly = !weakSelf.showHiddenOnly;
        [weakSelf openPanel];
    };
    NSImageView *fIcon = [[NSImageView alloc] initWithFrame:NSMakeRect((filterW - 18)/2, 22, 18, 18)];
    fIcon.image = [NSImage imageWithSystemSymbolName:(self.showHiddenOnly ? @"line.3.horizontal.decrease.circle.fill" : @"square.grid.2x2") accessibilityDescription:nil];
    fIcon.contentTintColor = self.showHiddenOnly ? [NSColor controlAccentColor] : [NSColor labelColor];
    [filterPill addSubview:fIcon];
    NSTextField *fLabel = [NSTextField labelWithString:(self.showHiddenOnly ? @"仅隐藏" : @"全部")];
    fLabel.font = [NSFont systemFontOfSize:10 weight:NSFontWeightMedium];
    fLabel.textColor = [NSColor secondaryLabelColor];
    fLabel.alignment = NSTextAlignmentCenter;
    fLabel.frame = NSMakeRect(2, 6, filterW - 4, 14);
    [filterPill addSubview:fLabel];
    [root addSubview:filterPill];

    GlassPillButton *refreshPill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad + toggleW + 8 + filterW + 8, y, refreshW, headerH) radius:24.0];
    refreshPill.toolTip = @"刷新全部小图标";
    refreshPill.onClick = ^{
        [weakSelf captureAllIconsWhileVisibleAndOpenPanel:YES];
    };
    NSImageView *rIcon = [[NSImageView alloc] initWithFrame:NSMakeRect((refreshW - 18)/2, (headerH - 18)/2, 18, 18)];
    rIcon.image = [NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"];
    rIcon.contentTintColor = [NSColor labelColor];
    [refreshPill addSubview:rIcon];
    [root addSubview:refreshPill];

    // 2. Permission Banners
    if (!hasScreenCap) {
        y -= (10.0 + 36.0);
        GlassPillButton *scBanner = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad, y, innerW, 36.0) radius:16.0];
        scBanner.layer.backgroundColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.20].CGColor;
        scBanner.onClick = ^{
            CGRequestScreenCaptureAccess();
            NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"];
            [[NSWorkspace sharedWorkspace] openURL:url];
            [weakSelf closePanel];
        };
        NSTextField *scText = [NSTextField labelWithString:@"📷 点此开启「录屏权限」以显示真实小图标"];
        scText.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
        scText.frame = NSMakeRect(12, 9, innerW - 24, 18);
        [scBanner addSubview:scText];
        [root addSubview:scBanner];
    }

    if (!hasAX) {
        y -= ((hasScreenCap ? 10.0 : 8.0) + 36.0);
        GlassPillButton *axBanner = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad, y, innerW, 36.0) radius:16.0];
        axBanner.layer.backgroundColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.20].CGColor;
        axBanner.onClick = ^{
            NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
            [[NSWorkspace sharedWorkspace] openURL:url];
            [weakSelf closePanel];
        };
        NSTextField *axText = [NSTextField labelWithString:@"⚠️ 点此开启「辅助功能」权限以点击触发图标"];
        axText.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
        axText.frame = NSMakeRect(12, 9, innerW - 24, 18);
        [axBanner addSubview:axText];
        [root addSubview:axBanner];
    }

    // 3. Bento Grid
    y -= (12.0 + scrollH);
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(pad, y, innerW, scrollH)];
    scrollView.drawsBackground = NO;
    scrollView.hasVerticalScroller = NO;
    scrollView.borderType = NSNoBorder;

    FlippedView *docView = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, innerW, gridContentH)];

    if (displayItems.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:(self.showHiddenOnly ? @"暂无已收纳图标" : @"未检测到菜单栏图标")];
        empty.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        empty.textColor = [NSColor secondaryLabelColor];
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(0, 30, innerW, 24);
        [docView addSubview:empty];
    } else {
        for (NSUInteger i = 0; i < displayItems.count; i++) {
            MenuBarItemModel *item = displayItems[i];
            NSRect tileFrame = [tileRects[i] rectValue];

            GlassPillButton *tile = [[GlassPillButton alloc] initWithFrame:tileFrame radius:20.0];
            tile.toolTip = [NSString stringWithFormat:@"%@（左键触发 / 右键更多）", item.displayName];
            tile.onClick = ^{
                [weakSelf triggerItem:item rightClick:NO];
            };
            __weak GlassPillButton *weakTile = tile;
            tile.onRightClick = ^(NSEvent *event) {
                [weakSelf showContextMenuForItem:item inView:weakTile event:event];
            };

            NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(8, 10, tileFrame.size.width - 16, tileFrame.size.height - 20)];
            iconView.image = item.iconImage ?: [NSImage imageWithSystemSymbolName:@"app.fill" accessibilityDescription:nil];
            iconView.imageScaling = NSImageScaleProportionallyDown;
            [tile addSubview:iconView];

            if (item.isOffscreen) {
                NSView *dot = [[NSView alloc] initWithFrame:NSMakeRect(tileFrame.size.width - 12, tileFrame.size.height - 12, 5, 5)];
                dot.wantsLayer = YES;
                dot.layer.cornerRadius = 2.5;
                dot.layer.backgroundColor = [NSColor controlAccentColor].CGColor;
                [tile addSubview:dot];
            }

            [docView addSubview:tile];
        }
    }

    scrollView.documentView = docView;
    [root addSubview:scrollView];

    // 4. Centered Control Center Footer Pill ("管理菜单" like "编辑控制")
    y -= (12.0 + footerH);
    CGFloat pillW = 104.0;
    GlassPillButton *managePill = [[GlassPillButton alloc] initWithFrame:NSMakeRect((width - pillW) / 2.0, y + 1, pillW, 28) radius:14.0];
    __weak GlassPillButton *weakManage = managePill;
    managePill.onClick = ^{
        [weakSelf showManageMenuFromView:weakManage];
    };
    NSTextField *mLabel = [NSTextField labelWithString:@"编辑控制"];
    mLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    mLabel.alignment = NSTextAlignmentCenter;
    mLabel.frame = NSMakeRect(0, 6, pillW, 16);
    [managePill addSubview:mLabel];
    [root addSubview:managePill];

    return root;
}

// MARK: - Context & Manage Menus
- (void)showContextMenuForItem:(MenuBarItemModel *)item inView:(NSView *)view event:(NSEvent *)event {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    NSString *moveTitle = item.isOffscreen ? @"固定到外面菜单栏" : @"收进面板隐藏";
    NSMenuItem *moveItem = [[NSMenuItem alloc] initWithTitle:moveTitle action:@selector(menuToggleVisibility:) keyEquivalent:@""];
    moveItem.target = self;
    moveItem.representedObject = item;
    [menu addItem:moveItem];

    NSMenuItem *rightTrigger = [[NSMenuItem alloc] initWithTitle:@"右键触发此图标" action:@selector(menuRightTrigger:) keyEquivalent:@""];
    rightTrigger.target = self;
    rightTrigger.representedObject = item;
    [menu addItem:rightTrigger];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *ignoreItem = [[NSMenuItem alloc] initWithTitle:@"在面板中忽略此图标" action:@selector(menuIgnoreItem:) keyEquivalent:@""];
    ignoreItem.target = self;
    ignoreItem.representedObject = item;
    [menu addItem:ignoreItem];

    [NSMenu popUpContextMenu:menu withEvent:event forView:view];
}

- (void)menuToggleVisibility:(NSMenuItem *)sender {
    MenuBarItemModel *item = sender.representedObject;
    if (!item) return;
    [self moveItem:item toOutsideMenuBar:item.isOffscreen];
}

- (void)moveItem:(MenuBarItemModel *)item toOutsideMenuBar:(BOOL)showOutside {
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    [self closePanel];
    [self cancelPendingRehide];

    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) {
        self.spacerItem.length = 18.0;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSArray<MenuBarItemModel *> *latest = [self scanMenuBarWindows];
        CGRect fromRect = item.frame;
        for (MenuBarItemModel *m in latest) {
            if (m.windowID == item.windowID) {
                fromRect = m.frame;
                break;
            }
        }

        NSWindow *spacerWin = self.spacerItem.button.window;
        NSWindow *triggerWin = self.triggerItem.button.window;
        if (spacerWin && triggerWin) {
            NSRect spacerFrame = spacerWin.frame;
            NSRect triggerFrame = triggerWin.frame;
            CGFloat primaryH = [NSScreen screens].firstObject.frame.size.height;
            CGFloat spacerMidY = primaryH - NSMidY(spacerFrame);
            // Land strictly between '/' and '⊞' (never onto non-draggable system Control Center/Clock)
            CGFloat targetX = showOutside ? (NSMinX(triggerFrame) - 2.0) : (NSMinX(spacerFrame) - 28.0);
            CGPoint fromPt = CGPointMake(CGRectGetMidX(fromRect), CGRectGetMidY(fromRect));
            CGPoint toPt = CGPointMake(targetX, spacerMidY);

            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                [self performCommandDragFrom:fromPt to:toPt];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (restoreHiding) {
                        self.spacerItem.length = 10000.0;
                    }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self openPanel];
                    });
                });
            });
            return;
        }

        if (restoreHiding) {
            self.spacerItem.length = 10000.0;
        }
    });
}

- (void)performCommandDragFrom:(CGPoint)fromPt to:(CGPoint)toPt {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) return;

    CGEventRef moveStart = CGEventCreateMouseEvent(source, kCGEventMouseMoved, fromPt, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, moveStart);
    CFRelease(moveStart);
    usleep(25000);

    // Explicitly press Command modifier so macOS menu bar enters rearrange mode
    CGEventRef cmdDown = CGEventCreateKeyboardEvent(source, (CGKeyCode)55, true);
    CGEventSetFlags(cmdDown, kCGEventFlagMaskCommand);
    CGEventPost(kCGHIDEventTap, cmdDown);
    CFRelease(cmdDown);
    usleep(30000);

    CGEventRef down = CGEventCreateMouseEvent(source, kCGEventLeftMouseDown, fromPt, kCGMouseButtonLeft);
    CGEventSetFlags(down, kCGEventFlagMaskCommand);
    CGEventPost(kCGHIDEventTap, down);
    CFRelease(down);
    usleep(45000);

    int steps = 16;
    for (int i = 1; i <= steps; i++) {
        CGFloat t = (CGFloat)i / (CGFloat)steps;
        CGPoint cur = CGPointMake(fromPt.x + (toPt.x - fromPt.x) * t, fromPt.y + (toPt.y - fromPt.y) * t);
        CGEventRef drag = CGEventCreateMouseEvent(source, kCGEventLeftMouseDragged, cur, kCGMouseButtonLeft);
        CGEventSetFlags(drag, kCGEventFlagMaskCommand);
        CGEventPost(kCGHIDEventTap, drag);
        CFRelease(drag);
        usleep(14000);
    }

    // Hold briefly at destination so macOS commits the new menu bar slot
    usleep(80000);

    CGEventRef up = CGEventCreateMouseEvent(source, kCGEventLeftMouseUp, toPt, kCGMouseButtonLeft);
    CGEventSetFlags(up, kCGEventFlagMaskCommand);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(up);
    usleep(25000);

    CGEventRef cmdUp = CGEventCreateKeyboardEvent(source, (CGKeyCode)55, false);
    CGEventPost(kCGHIDEventTap, cmdUp);
    CFRelease(cmdUp);

    CFRelease(source);
}

- (void)menuRightTrigger:(NSMenuItem *)sender {
    MenuBarItemModel *item = sender.representedObject;
    if (item) [self triggerItem:item rightClick:YES];
}

- (void)menuIgnoreItem:(NSMenuItem *)sender {
    MenuBarItemModel *item = sender.representedObject;
    if (!item) return;
    [self.ignoredKeys addObject:item.stableKey];
    [[NSUserDefaults standardUserDefaults] setObject:self.ignoredKeys.allObjects forKey:kIgnoredItemsKey];
    [self openPanel];
}

- (void)showManageMenuFromView:(NSView *)view {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    // Launch at Login toggle
    BOOL loginEnabled = NO;
    if (@available(macOS 13.0, *)) {
        loginEnabled = ([SMAppService mainAppService].status == SMAppServiceStatusEnabled);
    }
    NSMenuItem *loginItem = [[NSMenuItem alloc] initWithTitle:@"开机自动启动" action:@selector(toggleLaunchAtLogin) keyEquivalent:@""];
    loginItem.target = self;
    loginItem.state = loginEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:loginItem];

    if (self.ignoredKeys.count > 0) {
        NSString *restoreTitle = [NSString stringWithFormat:@"恢复已忽略图标 (%lu)", (unsigned long)self.ignoredKeys.count];
        NSMenuItem *restoreItem = [[NSMenuItem alloc] initWithTitle:restoreTitle action:@selector(restoreIgnoredItems) keyEquivalent:@""];
        restoreItem.target = self;
        [menu addItem:restoreItem];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"退出 MenuCenter" action:@selector(quitApp) keyEquivalent:@"q"];
    quitItem.target = self;
    [menu addItem:quitItem];

    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, view.bounds.size.height + 4) inView:view];
}

- (void)toggleLaunchAtLogin {
    if (@available(macOS 13.0, *)) {
        SMAppService *svc = [SMAppService mainAppService];
        NSError *err = nil;
        if (svc.status == SMAppServiceStatusEnabled) {
            [svc unregisterAndReturnError:&err];
        } else {
            [svc registerAndReturnError:&err];
        }
    }
}

- (void)restoreIgnoredItems {
    [self.ignoredKeys removeAllObjects];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kIgnoredItemsKey];
    [self openPanel];
}

- (void)quitApp {
    [NSApp terminate:nil];
}

// MARK: - Trigger & Smart Auto-Rehide
- (void)cancelPendingRehide {
    if (self.autoRehideFallback) {
        dispatch_block_cancel(self.autoRehideFallback);
        self.autoRehideFallback = nil;
    }
    if (self.rehideClickMonitor) {
        [NSEvent removeMonitor:self.rehideClickMonitor];
        self.rehideClickMonitor = nil;
    }
}

- (void)scheduleSmartRehide {
    [self cancelPendingRehide];
    __weak typeof(self) weakSelf = self;

    // Re-hide shortly after user clicks anywhere outside the top menu bar (finishing menu interaction)
    self.rehideClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent *event) {
        NSPoint loc = [NSEvent mouseLocation];
        NSScreen *scr = [weakSelf activeMenuBarScreen];
        CGFloat topY = scr ? NSMaxY(scr.frame) : 900.0;
        if (loc.y < topY - 40.0) {
            [weakSelf cancelPendingRehide];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                weakSelf.isHidingEnabled = YES;
                [weakSelf updateSpacerLength];
            });
        }
    }];

    // Generous 30s fallback in case user closes menu with Esc
    dispatch_block_t fallback = dispatch_block_create(0, ^{
        [weakSelf cancelPendingRehide];
        weakSelf.isHidingEnabled = YES;
        [weakSelf updateSpacerLength];
    });
    self.autoRehideFallback = fallback;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), fallback);
}

- (void)triggerItem:(MenuBarItemModel *)item rightClick:(BOOL)isRight {
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    [self closePanel];
    [self cancelPendingRehide];

    BOOL wasHiding = self.isHidingEnabled;
    if (wasHiding && item.isOffscreen) {
        self.isHidingEnabled = NO;
        [self updateSpacerLength];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSArray<MenuBarItemModel *> *latest = [self scanMenuBarWindows];
            CGRect targetFrame = item.frame;
            for (MenuBarItemModel *m in latest) {
                if (m.windowID == item.windowID) {
                    targetFrame = m.frame;
                    break;
                }
            }
            [self performClickAtRect:targetFrame rightClick:isRight];
            [self scheduleSmartRehide];
        });
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self performClickAtRect:item.frame rightClick:isRight];
        });
    }
}

- (void)performClickAtRect:(CGRect)rect rightClick:(BOOL)isRight {
    CGPoint pt = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) return;

    CGEventType downType = isRight ? kCGEventRightMouseDown : kCGEventLeftMouseDown;
    CGEventType upType = isRight ? kCGEventRightMouseUp : kCGEventLeftMouseUp;
    CGMouseButton btn = isRight ? kCGMouseButtonRight : kCGMouseButtonLeft;

    CGEventRef move = CGEventCreateMouseEvent(source, kCGEventMouseMoved, pt, btn);
    CGEventRef down = CGEventCreateMouseEvent(source, downType, pt, btn);
    CGEventRef up = CGEventCreateMouseEvent(source, upType, pt, btn);

    CGEventPost(kCGHIDEventTap, move);
    usleep(20000);
    CGEventPost(kCGHIDEventTap, down);
    usleep(30000);
    CGEventPost(kCGHIDEventTap, up);

    CFRelease(move);
    CFRelease(down);
    CFRelease(up);
    CFRelease(source);
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
