#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ServiceManagement/ServiceManagement.h>

static NSString * const kIgnoredItemsKey  = @"com.menucenter.ignoredKeys";
static NSString * const kPinnedItemsKey   = @"com.menucenter.pinnedKeys";
static NSString * const kHoverOpenKey     = @"com.menucenter.hoverToOpen";
static NSString * const kCustomOrderKey   = @"com.menucenter.customOrder";
static NSString * const kPreferAppIconKey = @"com.menucenter.preferAppIcon";

static BOOL IsChineseLocale(void) {
    static BOOL isZh = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *lang = [NSLocale preferredLanguages].firstObject ?: @"en";
        isZh = [lang hasPrefix:@"zh"];
    });
    return isZh;
}

static NSString *L(NSString *zh, NSString *en) {
    return IsChineseLocale() ? zh : en;
}

// MARK: - Model
@interface MenuBarItemModel : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, copy) NSString *ownerName;
@property (nonatomic, copy, nullable) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *stableKey;
@property (nonatomic, assign) CGRect frame;
@property (nonatomic, assign) BOOL isOnScreen;
@property (nonatomic, assign) BOOL isOffscreen;
@property (nonatomic, assign) BOOL isPinned;
@property (nonatomic, strong, nullable) NSImage *iconImage;
@property (nonatomic, assign) BOOL isLiveCaptured;
@property (nonatomic, assign) BOOL hasRealAppIcon;
@property (nonatomic, strong, nullable) id axElement; // Bridged AXUIElementRef
@end

@implementation MenuBarItemModel
@end

// MARK: - Glass Pill Button
@interface GlassPillButton : NSView
@property (nonatomic, copy, nullable) void (^onClick)(void);
@property (nonatomic, copy, nullable) void (^onRightClick)(NSEvent *event);
@property (nonatomic, copy, nullable) void (^onDragMoved)(NSPoint currentPointInSuperview);
@property (nonatomic, copy, nullable) void (^onDragEnded)(NSPoint dropPointInSuperview);
@property (nonatomic, assign) BOOL isDraggable;
@property (nonatomic, assign) BOOL isHovering;
@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) BOOL isActive;
@property (nonatomic, assign) CGFloat pillRadius;
@property (nonatomic, assign) NSPoint dragStartPointInWindow;
@property (nonatomic, assign) NSPoint originalOrigin;
@property (nonatomic, assign) BOOL didDrag;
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
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    return NSPointInRect(local, self.bounds) ? self : nil;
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
    self.didDrag = NO;
    self.dragStartPointInWindow = event.locationInWindow;
    self.originalOrigin = self.frame.origin;
    [self updateAppearanceAnimated:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.isDraggable) return;
    NSPoint cur = event.locationInWindow;
    CGFloat dx = cur.x - self.dragStartPointInWindow.x;
    CGFloat dy = cur.y - self.dragStartPointInWindow.y;
    if (!self.didDrag && hypot(dx, dy) < 6.0) return;

    if (!self.didDrag) {
        self.didDrag = YES;
        self.layer.zPosition = 100.0;
        self.alphaValue = 0.85;
    }

    BOOL flipped = self.superview.isFlipped;
    CGFloat newX = self.originalOrigin.x + dx;
    CGFloat newY = self.originalOrigin.y + (flipped ? -dy : dy);
    [self setFrameOrigin:NSMakePoint(newX, newY)];

    if (self.onDragMoved) {
        self.onDragMoved(NSMakePoint(NSMidX(self.frame), NSMidY(self.frame)));
    }
}

- (void)mouseUp:(NSEvent *)event {
    self.isPressed = NO;
    self.alphaValue = 1.0;
    self.layer.zPosition = 0.0;
    [self updateAppearanceAnimated:YES];

    if (self.didDrag) {
        self.didDrag = NO;
        NSPoint dropPt = [self.superview convertPoint:event.locationInWindow fromView:nil];
        if (self.onDragEnded) self.onDragEnded(dropPt);
        return;
    }

    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(pt, self.bounds) && self.onClick) self.onClick();
}

- (void)rightMouseUp:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(pt, self.bounds) && self.onRightClick) self.onRightClick(event);
}

- (void)setIsActive:(BOOL)isActive {
    _isActive = isActive;
    [self updateAppearanceAnimated:NO];
}

- (void)updateAppearanceAnimated:(BOOL)animated {
    CGFloat bgAlpha = self.isPressed ? 0.30 : ((self.isHovering || self.isActive) ? 0.22 : 0.13);
    CGFloat borderAlpha = (self.isHovering || self.isActive) ? 0.45 : 0.24;
    CGFloat scale = self.isPressed ? 0.96 : (self.isHovering ? 1.025 : 1.0);

    void (^apply)(void) = ^{
        self.layer.backgroundColor = [[NSColor whiteColor] colorWithAlphaComponent:bgAlpha].CGColor;
        self.layer.borderColor = [[NSColor whiteColor] colorWithAlphaComponent:borderAlpha].CGColor;
        self.layer.borderWidth = 0.85;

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

// MARK: - Helpers
@interface FlippedView : NSView
@end
@implementation FlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface HoverTrackerView : NSView
@property (nonatomic, copy, nullable) void (^onHoverEnter)(void);
@end
@implementation HoverTrackerView
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas) [self removeTrackingArea:a];
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}
- (void)mouseEntered:(NSEvent *)event {
    if (self.onHoverEnter) self.onHoverEnter();
}
@end

@interface FloatingControlPanel : NSPanel
@property (nonatomic, copy, nullable) void (^onEscape)(void);
@end
@implementation FloatingControlPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)cancelOperation:(id)sender { if (self.onEscape) self.onEscape(); }
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53 && self.onEscape) { self.onEscape(); return; }
    [super keyDown:event];
}
@end

// MARK: - AX Helper Functions
static NSString * _Nullable AXCopyStringAttr(AXUIElementRef el, CFStringRef attr) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) == kAXErrorSuccess && val) {
        if (CFGetTypeID(val) == CFStringGetTypeID()) {
            return (__bridge_transfer NSString *)val;
        }
        CFRelease(val);
    }
    return nil;
}

static BOOL AXCopyFrame(AXUIElementRef el, CGRect *outFrame) {
    CFTypeRef posVal = NULL, sizeVal = NULL;
    CGPoint pt = CGPointZero;
    CGSize sz = CGSizeZero;
    BOOL ok = NO;
    if (AXUIElementCopyAttributeValue(el, kAXPositionAttribute, &posVal) == kAXErrorSuccess && posVal) {
        if (AXUIElementCopyAttributeValue(el, kAXSizeAttribute, &sizeVal) == kAXErrorSuccess && sizeVal) {
            if (AXValueGetValue((AXValueRef)posVal, kAXValueCGPointType, &pt) &&
                AXValueGetValue((AXValueRef)sizeVal, kAXValueCGSizeType, &sz)) {
                *outFrame = CGRectMake(pt.x, pt.y, sz.width, sz.height);
                ok = YES;
            }
            CFRelease(sizeVal);
        }
        CFRelease(posVal);
    }
    return ok;
}

// MARK: - AppDelegate
@interface AppDelegate : NSObject <NSApplicationDelegate, NSTextFieldDelegate>
@property (nonatomic, strong) NSStatusItem *triggerItem;
@property (nonatomic, strong) NSStatusItem *spacerItem;
@property (nonatomic, strong) FloatingControlPanel *panel;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id rehideClickMonitor;
@property (nonatomic, assign) BOOL isHidingEnabled;
@property (nonatomic, assign) BOOL showHiddenOnly;
@property (nonatomic, assign) BOOL hoverToOpen;
@property (nonatomic, assign) BOOL preferColorfulAppIcons;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, strong) NSArray<MenuBarItemModel *> *items;
@property (nonatomic, strong) NSArray<MenuBarItemModel *> *filteredItems;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *iconCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *ignoredKeys;
@property (nonatomic, strong) NSMutableSet<NSString *> *pinnedKeys;
@property (nonatomic, strong) NSMutableArray<NSString *> *customOrder;
@property (nonatomic, strong, nullable) dispatch_block_t autoRehideFallback;
@property (nonatomic, assign) EventHotKeyRef hotKeyRef;
- (void)togglePanel;
@end

static OSStatus HotKeyHandler(EventHandlerCallRef nextHandler, EventRef theEvent, void *userData) {
    AppDelegate *delegate = (__bridge AppDelegate *)userData;
    dispatch_async(dispatch_get_main_queue(), ^{ [delegate togglePanel]; });
    return noErr;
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

static BOOL LooksLikeBundleID(NSString *name) {
    if (name.length < 4) return NO;
    if ([name hasPrefix:@"Item-"] || [name hasPrefix:@"BentoBox"]) return NO;
    return ([name rangeOfString:@"."].location != NSNotFound);
}

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.isHidingEnabled = YES;
    self.showHiddenOnly = NO;
    self.searchQuery = @"";
    self.iconCache = [NSMutableDictionary dictionary];

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    self.ignoredKeys = [NSMutableSet setWithArray:([defaults arrayForKey:kIgnoredItemsKey] ?: @[])];
    self.pinnedKeys  = [NSMutableSet setWithArray:([defaults arrayForKey:kPinnedItemsKey] ?: @[])];
    self.customOrder = [NSMutableArray arrayWithArray:([defaults arrayForKey:kCustomOrderKey] ?: @[])];
    self.hoverToOpen = [defaults boolForKey:kHoverOpenKey];
    if ([defaults objectForKey:kPreferAppIconKey] == nil) {
        self.preferColorfulAppIcons = YES;
        [defaults setBool:YES forKey:kPreferAppIconKey];
    } else {
        self.preferColorfulAppIcons = [defaults boolForKey:kPreferAppIconKey];
    }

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

    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(themeDidChange:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(appDidLaunch:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenParametersDidChange:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(systemDidWakeOrUnlock:) name:NSWorkspaceDidWakeNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(systemDidWakeOrUnlock:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];

    [self captureAllIconsWhileVisibleAndOpenPanel:YES];
}

- (void)systemDidWakeOrUnlock:(NSNotification *)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self captureAllIconsWhileVisibleAndOpenPanel:NO];
    });
}

- (void)themeDidChange:(NSNotification *)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self captureAllIconsWhileVisibleAndOpenPanel:NO];
    });
}

- (void)screenParametersDidChange:(NSNotification *)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self captureAllIconsWhileVisibleAndOpenPanel:NO];
    });
}

- (void)appDidLaunch:(NSNotification *)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshItems];
        NSMutableArray<MenuBarItemModel *> *missing = [NSMutableArray array];
        for (MenuBarItemModel *m in self.items) {
            if (!self.iconCache[m.stableKey]) [missing addObject:m];
        }
        if (missing.count > 0) [self captureIconsWithScreenCaptureKitForItems:missing completion:nil];
    });
}

- (void)registerGlobalHotKey {
    EventTypeSpec eventType = { kEventClassKeyboard, kEventHotKeyPressed };
    InstallApplicationEventHandler(&HotKeyHandler, 1, &eventType, (__bridge void *)self, NULL);
    EventHotKeyID hotKeyID = { 'MCTR', 1 };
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

        HoverTrackerView *tracker = [[HoverTrackerView alloc] initWithFrame:btn.bounds];
        tracker.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
        __weak typeof(self) weakSelf = self;
        tracker.onHoverEnter = ^{
            if (weakSelf.hoverToOpen && (!weakSelf.panel || !weakSelf.panel.isVisible)) {
                [weakSelf openPanel];
            }
        };
        [btn addSubview:tracker];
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
        btn.toolTip = L(@"按住 Command 将图标拖到此分隔符左侧即可收纳", @"Hold Command and drag icons left of this divider to hide");
    }
    [self updateSpacerLength];
}

- (void)updateSpacerLength {
    if (!self.spacerItem) return;
    self.spacerItem.length = self.isHidingEnabled ? 10000.0 : 18.0;
}

- (void)captureAllIconsWhileVisibleAndOpenPanel:(BOOL)shouldOpen {
    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) self.spacerItem.length = 18.0;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshItems];
        [self captureIconsWithScreenCaptureKitForItems:self.items completion:^{
            if (restoreHiding) self.spacerItem.length = 10000.0;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (shouldOpen || (self.panel && self.panel.isVisible)) [self openPanel];
            });
        }];
    });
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

- (void)captureIconsWithScreenCaptureKitForItems:(NSArray<MenuBarItemModel *> *)models completion:(void (^ _Nullable)(void))completion {
    if (!CGPreflightScreenCaptureAccess() || models.count == 0) {
        if (completion) completion();
        return;
    }

    NSMutableDictionary<NSNumber *, MenuBarItemModel *> *modelMap = [NSMutableDictionary dictionary];
    for (MenuBarItemModel *m in models) {
        if (m.windowID == 0) continue;
        // Preserve crisp colorful App Icon for normal icons; live-capture wide meters & system extras
        if (self.preferColorfulAppIcons && m.hasRealAppIcon && m.frame.size.width <= 58.0) continue;
        modelMap[@(m.windowID)] = m;
    }
    if (modelMap.count == 0) {
        if (completion) completion();
        return;
    }

    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                               onScreenWindowsOnly:NO
                                                 completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
        if (error || !content) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(); });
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
                if (sampleBuffer && !capErr && ![self isCGImageBlank:sampleBuffer]) {
                    NSImage *img = [[NSImage alloc] initWithCGImage:sampleBuffer size:scWin.frame.size];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        model.iconImage = img;
                        model.isLiveCaptured = YES;
                        self.iconCache[model.stableKey] = img;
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
    return self.triggerItem.button.window.screen ?: [NSScreen mainScreen];
}

// MARK: - Unified AXExtrasMenuBar + CGWindowList Scanner
- (NSArray<MenuBarItemModel *> *)scanMenuBarWindows {
    pid_t myPID = [[NSProcessInfo processInfo] processIdentifier];
    NSScreen *activeScreen = [self activeMenuBarScreen];
    CGFloat screenMinX = activeScreen ? activeScreen.frame.origin.x : 0.0;
    CGFloat screenMaxX = activeScreen ? NSMaxX(activeScreen.frame) : 1440.0;

    // 1. Collect CGWindow layer-25 menu bar windows indexed by rounded (x, w) slot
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

    NSMutableArray<MenuBarItemModel *> *results = [NSMutableArray array];
    NSMutableSet<NSString *> *claimedSlots = [NSMutableSet set];
    NSMutableSet<NSString *> *seenStableKeys = [NSMutableSet set];

    // 2. PRIMARY: Scan AXExtrasMenuBar across all running apps (third-party apps BEFORE ControlCenter!)
    BOOL axScannedAny = NO;
    NSMutableArray<NSValue *> *claimedAXRects = [NSMutableArray array];

    if (AXIsProcessTrusted()) {
        NSArray<NSRunningApplication *> *rawApps = [[NSWorkspace sharedWorkspace] runningApplications];
        NSArray<NSRunningApplication *> *apps = [rawApps sortedArrayUsingComparator:^NSComparisonResult(NSRunningApplication *a, NSRunningApplication *b) {
            BOOL aSys = ([a.bundleIdentifier isEqualToString:@"com.apple.controlcenter"] || [a.bundleIdentifier isEqualToString:@"com.apple.systemuiserver"]);
            BOOL bSys = ([b.bundleIdentifier isEqualToString:@"com.apple.controlcenter"] || [b.bundleIdentifier isEqualToString:@"com.apple.systemuiserver"]);
            if (aSys != bSys) return aSys ? NSOrderedDescending : NSOrderedAscending;
            return NSOrderedSame;
        }];

        for (NSRunningApplication *app in apps) {
            if (app.processIdentifier == myPID) continue;
            NSString *bundleID = app.bundleIdentifier ?: @"";
            if ([bundleID isEqualToString:@"com.menucenter.app"]) continue;

            AXUIElementRef axApp = AXUIElementCreateApplication(app.processIdentifier);
            CFTypeRef extrasBar = NULL;
            if (AXUIElementCopyAttributeValue(axApp, CFSTR("AXExtrasMenuBar"), &extrasBar) == kAXErrorSuccess && extrasBar) {
                CFTypeRef children = NULL;
                if (AXUIElementCopyAttributeValue((AXUIElementRef)extrasBar, kAXChildrenAttribute, &children) == kAXErrorSuccess && children) {
                    NSArray *axItems = (__bridge_transfer NSArray *)children;
                    for (NSUInteger idx = 0; idx < axItems.count; idx++) {
                        AXUIElementRef axItem = (__bridge AXUIElementRef)axItems[idx];
                        CGRect axFrame = CGRectZero;
                        if (!AXCopyFrame(axItem, &axFrame)) continue;
                        if (axFrame.size.width < 10.0 || axFrame.size.width > 360.0 || axFrame.size.height < 14.0 || axFrame.size.height > 52.0) continue;

                        NSString *axTitle = AXCopyStringAttr(axItem, kAXTitleAttribute) ?: @"";
                        NSString *axDesc  = AXCopyStringAttr(axItem, kAXDescriptionAttribute) ?: @"";
                        NSString *axIdent = AXCopyStringAttr(axItem, CFSTR("AXIdentifier")) ?: @"";

                        // Exclude Clock, Control Center BentoBox, and MenuCenter self
                        if ([axIdent hasPrefix:@"com.menucenter."] ||
                            [axIdent isEqualToString:@"Clock"] || [axDesc isEqualToString:@"时钟"] || [axDesc isEqualToString:@"Clock"] ||
                            [axIdent hasPrefix:@"BentoBox"] || [axDesc isEqualToString:@"控制中心"] || [axDesc isEqualToString:@"Control Center"]) {
                            continue;
                        }
                        if (axFrame.origin.x > screenMaxX - 175.0 && axFrame.size.width > 130.0) continue;

                        // Deduplicate overlapping AX items by frame (prevents ControlCenter proxy duplicates)
                        BOOL overlapsExisting = NO;
                        for (NSValue *rv in claimedAXRects) {
                            CGRect er = [rv rectValue];
                            if (fabs(er.origin.x - axFrame.origin.x) <= 5.0 && fabs(er.size.width - axFrame.size.width) <= 5.0) {
                                overlapsExisting = YES;
                                break;
                            }
                        }
                        if (overlapsExisting) continue;
                        [claimedAXRects addObject:[NSValue valueWithRect:axFrame]];

                        // Match to corresponding CGWindow slot (within ±6pt)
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
                                    BOOL isProxy = LooksLikeBundleID(wn) && ![wn hasSuffix:@".statusItem"] && ![wn hasPrefix:@"com.apple.menuextra."];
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

                        // Build reboot-proof stableKey
                        BOOL isSystemHost = ([bundleID isEqualToString:@"com.apple.controlcenter"] || [bundleID isEqualToString:@"com.apple.systemuiserver"]);
                        NSString *stableKey = nil;
                        if (isSystemHost) {
                            NSString *subKey = axIdent.length > 0 ? axIdent : (axDesc.length > 0 ? axDesc : (axTitle.length > 0 ? axTitle : [NSString stringWithFormat:@"%lu", (unsigned long)idx]));
                            stableKey = [NSString stringWithFormat:@"%@::%@", bundleID, subKey];
                        } else if (bundleID.length > 0) {
                            stableKey = (axItems.count > 1) ? [NSString stringWithFormat:@"%@#%lu", bundleID, (unsigned long)idx] : bundleID;
                        } else {
                            stableKey = [NSString stringWithFormat:@"pid%d#%lu", app.processIdentifier, (unsigned long)idx];
                        }

                        if ([self.ignoredKeys containsObject:stableKey] || [seenStableKeys containsObject:stableKey]) continue;
                        [seenStableKeys addObject:stableKey];

                        MenuBarItemModel *model = [[MenuBarItemModel alloc] init];
                        model.windowID = matchedWID;
                        model.ownerPID = app.processIdentifier;
                        model.ownerName = app.localizedName ?: bundleID;
                        model.bundleID = bundleID;
                        model.stableKey = stableKey;
                        model.frame = axFrame;
                        model.isOnScreen = matchedOnScr;
                        model.isOffscreen = !matchedOnScr || (CGRectGetMaxX(axFrame) <= screenMinX || axFrame.origin.x < screenMinX || axFrame.origin.x > screenMaxX);
                        model.isPinned = [self.pinnedKeys containsObject:stableKey];
                        model.axElement = (__bridge id)axItem;

                        // Display name & colorful app icon
                        if (isSystemHost) {
                            model.displayName = axDesc.length > 0 ? axDesc : (axTitle.length > 0 ? axTitle : (axIdent.length > 0 ? axIdent : model.ownerName));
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
                            model.displayName = L(@"输入法", @"Input Source");
                            model.iconImage = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:@"Input"];
                            model.iconImage.template = YES;
                        } else {
                            model.displayName = app.localizedName.length > 0 ? app.localizedName : (axDesc.length > 0 ? axDesc : bundleID);
                            NSImage *realIcon = app.icon;
                            if (!realIcon && app.bundleURL) {
                                realIcon = [[NSWorkspace sharedWorkspace] iconForFile:app.bundleURL.path];
                            }
                            model.iconImage = realIcon ?: [NSImage imageWithSystemSymbolName:@"app.fill" accessibilityDescription:model.displayName];
                            model.hasRealAppIcon = (realIcon != nil);
                        }

                        // Use cached live capture only for wide meters, system items, or when colorful icons disabled
                        BOOL keepColorful = (self.preferColorfulAppIcons && model.hasRealAppIcon && axFrame.size.width <= 58.0);
                        if (!keepColorful) {
                            NSImage *cached = self.iconCache[model.stableKey];
                            if (cached) {
                                model.iconImage = cached;
                                model.isLiveCaptured = YES;
                            }
                        }

                        [results addObject:model];
                    }
                }
                CFRelease(extrasBar);
            }
            CFRelease(axApp);
        }
    }

    // 3. FALLBACK: Only run CGWindow fallback if AXExtrasMenuBar yielded nothing (e.g. AX permission not yet granted)
    // This completely prevents duplicate entries when AX already discovered the app's menu bar item!
    if (!axScannedAny)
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
            if (LooksLikeBundleID(name)) {
                if (!detectedBundleID || name.length < detectedBundleID.length) detectedBundleID = name;
            } else if (name.length > 0 && ![name hasPrefix:@"Item-"]) {
                specificName = name;
            }
            BOOL isProxy = LooksLikeBundleID(name) && ![name hasSuffix:@".statusItem"] && ![name hasPrefix:@"com.apple.menuextra."];
            if (!isProxy && (!visualWin || [info[(id)kCGWindowIsOnscreen] boolValue])) {
                visualWin = info;
            }
        }
        if (skipSlot) continue;

        NSDictionary *chosen = visualWin ?: group.firstObject;
        CGRect bounds = CGRectZero;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)chosen[(id)kCGWindowBounds], &bounds);
        if (bounds.origin.x > screenMaxX - 175.0 && bounds.size.width > 130.0) continue;

        CGWindowID wid = (CGWindowID)[chosen[(id)kCGWindowNumber] unsignedIntValue];
        NSString *stableKey = detectedBundleID ?: (specificName ?: [NSString stringWithFormat:@"wid-%u", wid]);
        if ([self.ignoredKeys containsObject:stableKey] || [seenStableKeys containsObject:stableKey]) continue;
        [seenStableKeys addObject:stableKey];

        MenuBarItemModel *model = [[MenuBarItemModel alloc] init];
        model.windowID = wid;
        model.ownerPID = (pid_t)[chosen[(id)kCGWindowOwnerPID] intValue];
        model.ownerName = chosen[(id)kCGWindowOwnerName] ?: @"App";
        model.bundleID = detectedBundleID;
        model.stableKey = stableKey;
        model.frame = bounds;
        model.isOnScreen = [chosen[(id)kCGWindowIsOnscreen] boolValue];
        model.isOffscreen = !model.isOnScreen || (CGRectGetMaxX(bounds) <= screenMinX || bounds.origin.x < screenMinX || bounds.origin.x > screenMaxX);
        model.isPinned = [self.pinnedKeys containsObject:stableKey];

        if (detectedBundleID.length > 0) {
            NSURL *appURL = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:detectedBundleID];
            if (appURL) {
                NSString *appName = [[NSFileManager defaultManager] displayNameAtPath:appURL.path];
                if ([appName hasSuffix:@".app"]) appName = [appName substringToIndex:appName.length - 4];
                model.displayName = appName ?: detectedBundleID;
                model.iconImage = [[NSWorkspace sharedWorkspace] iconForFile:appURL.path];
                model.hasRealAppIcon = (model.iconImage != nil);
            }
        }
        if (!model.displayName) model.displayName = specificName ?: model.ownerName;
        if (!model.iconImage) {
            model.iconImage = [NSImage imageWithSystemSymbolName:@"menubar.rectangle" accessibilityDescription:model.displayName];
            model.iconImage.template = YES;
        }

        BOOL keepColorful = (self.preferColorfulAppIcons && model.hasRealAppIcon && bounds.size.width <= 58.0);
        if (!keepColorful) {
            NSImage *cached = self.iconCache[model.stableKey];
            if (cached) { model.iconImage = cached; model.isLiveCaptured = YES; }
        }
        [results addObject:model];
    }

    // Sort: Pinned -> Custom order -> Offscreen -> X position
    [results sortUsingComparator:^NSComparisonResult(MenuBarItemModel *a, MenuBarItemModel *b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? NSOrderedAscending : NSOrderedDescending;
        NSUInteger idxA = [self.customOrder indexOfObject:a.stableKey];
        NSUInteger idxB = [self.customOrder indexOfObject:b.stableKey];
        if (idxA != NSNotFound && idxB != NSNotFound && idxA != idxB) return (idxA < idxB) ? NSOrderedAscending : NSOrderedDescending;
        if (idxA != NSNotFound && idxB == NSNotFound) return NSOrderedAscending;
        if (idxA == NSNotFound && idxB != NSNotFound) return NSOrderedDescending;
        if (a.isOffscreen != b.isOffscreen) return a.isOffscreen ? NSOrderedAscending : NSOrderedDescending;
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
        self.searchQuery = @"";
        [self openPanel];
    }
}

- (void)closePanel {
    if (self.globalClickMonitor) { [NSEvent removeMonitor:self.globalClickMonitor]; self.globalClickMonitor = nil; }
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
            if (weakSelf.searchQuery.length > 0) {
                weakSelf.searchQuery = @"";
                [weakSelf openPanel];
            } else {
                [weakSelf closePanel];
            }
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

    NSMutableArray<MenuBarItemModel *> *missingOnScreen = [NSMutableArray array];
    for (MenuBarItemModel *m in self.items) {
        if (!self.iconCache[m.stableKey] && m.isOnScreen) [missingOnScreen addObject:m];
    }
    if (missingOnScreen.count > 0) {
        [self captureIconsWithScreenCaptureKitForItems:missingOnScreen completion:^{
            if (weakSelf.panel && weakSelf.panel.isVisible) {
                weakSelf.panel.contentView = [weakSelf buildControlCenterContentWithWidth:panelWidth];
            }
        }];
    }

    if (self.globalClickMonitor) [NSEvent removeMonitor:self.globalClickMonitor];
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
    if (x + self.panel.frame.size.width > NSMaxX(screenFrame) - 8.0) x = NSMaxX(screenFrame) - self.panel.frame.size.width - 8.0;
    [self.panel setFrameOrigin:NSMakePoint(x, y)];
}

// MARK: - Search Delegate
- (void)controlTextDidChange:(NSNotification *)obj {
    self.searchQuery = ((NSTextField *)obj.object).stringValue ?: @"";
    [self openPanel];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(insertNewline:)) {
        if (self.filteredItems.count > 0) [self triggerItem:self.filteredItems.firstObject rightClick:NO];
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        if (self.searchQuery.length > 0) { self.searchQuery = @""; [self openPanel]; }
        else { [self closePanel]; }
        return YES;
    }
    return NO;
}

// MARK: - Control Center UI
- (NSView *)buildControlCenterContentWithWidth:(CGFloat)width {
    CGFloat pad = 14.0;
    CGFloat innerW = width - pad * 2;
    BOOL hasAX = AXIsProcessTrusted();
    BOOL hasScreenCap = CGPreflightScreenCaptureAccess();

    NSString *q = [[self.searchQuery stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSMutableArray<MenuBarItemModel *> *displayItems = [NSMutableArray array];
    for (MenuBarItemModel *item in self.items) {
        if (self.showHiddenOnly && !item.isOffscreen) continue;
        if (q.length > 0) {
            BOOL match = [[item.displayName lowercaseString] containsString:q]
                      || [[item.ownerName lowercaseString] containsString:q]
                      || (item.bundleID && [[item.bundleID lowercaseString] containsString:q]);
            if (!match) continue;
        }
        [displayItems addObject:item];
    }
    self.filteredItems = displayItems;

    CGFloat headerH = 50.0, searchH = 30.0;
    CGFloat permCount = (hasAX ? 0 : 1) + (hasScreenCap ? 0 : 1);
    CGFloat permAreaH = permCount > 0 ? (permCount * 36.0 + (permCount - 1) * 8.0 + 10.0) : 0.0;

    NSInteger cols = 4;
    CGFloat tileGap = 10.0, gridInsetY = 4.0;
    CGFloat tileW = (innerW - tileGap * (cols - 1)) / cols;
    CGFloat tileH = 54.0;

    NSMutableArray<NSValue *> *tileRects = [NSMutableArray arrayWithCapacity:displayItems.count];
    NSInteger curCol = 0, curRow = 0;
    for (MenuBarItemModel *item in displayItems) {
        NSInteger span = (item.frame.size.width > 58.0) ? 2 : 1;
        if (curCol + span > cols) { curCol = 0; curRow++; }
        CGFloat tx = curCol * (tileW + tileGap);
        CGFloat ty = gridInsetY + curRow * (tileH + tileGap);
        CGFloat tw = (span == 2) ? (tileW * 2.0 + tileGap) : tileW;
        [tileRects addObject:[NSValue valueWithRect:NSMakeRect(tx, ty, tw, tileH)]];
        curCol += span;
        if (curCol >= cols) { curCol = 0; curRow++; }
    }
    NSInteger totalRows = (displayItems.count == 0) ? 0 : (curCol > 0 ? curRow + 1 : curRow);
    CGFloat gridContentH = totalRows > 0 ? (gridInsetY * 2 + totalRows * tileH + (totalRows - 1) * tileGap) : 80.0;
    CGFloat scrollH = MIN(gridContentH, 328.0);
    CGFloat footerH = 30.0;

    CGFloat totalH = pad + headerH + 10.0 + searchH + 10.0 + permAreaH + scrollH + 12.0 + footerH + pad;

    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, totalH)];
    root.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
    root.material = NSVisualEffectMaterialHUDWindow;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;
    root.maskImage = RoundedMaskImage(26.0);
    root.wantsLayer = YES;
    root.layer.cornerRadius = 26.0;
    root.layer.masksToBounds = YES;
    root.layer.backgroundColor = [[NSColor colorWithCalibratedRed:0.14 green:0.15 blue:0.18 alpha:0.52] CGColor];
    root.layer.borderColor = [[NSColor whiteColor] colorWithAlphaComponent:0.28].CGColor;
    root.layer.borderWidth = 1.0;

    CGFloat y = totalH - pad;
    __weak typeof(self) weakSelf = self;

    // 1. Header
    y -= headerH;
    CGFloat refreshW = 48.0, filterW = 54.0, toggleW = innerW - refreshW - filterW - 16.0;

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
    circleBadge.layer.backgroundColor = self.isHidingEnabled ? [NSColor controlAccentColor].CGColor : [[NSColor labelColor] colorWithAlphaComponent:0.14].CGColor;
    NSImageView *eyeIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(7, 7, 18, 18)];
    eyeIcon.image = [NSImage imageWithSystemSymbolName:(self.isHidingEnabled ? @"eye.slash.fill" : @"eye.fill") accessibilityDescription:nil];
    eyeIcon.contentTintColor = self.isHidingEnabled ? [NSColor whiteColor] : [NSColor labelColor];
    [circleBadge addSubview:eyeIcon];
    [togglePill addSubview:circleBadge];

    NSTextField *tTitle = [NSTextField labelWithString:L(@"菜单栏收纳", @"Menu Bar")];
    tTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    tTitle.frame = NSMakeRect(48, 25, toggleW - 56, 17);
    [togglePill addSubview:tTitle];
    NSTextField *tSub = [NSTextField labelWithString:(self.isHidingEnabled ? L(@"已自动隐藏 · ⌥M", @"Auto-Hidden · ⌥M") : L(@"全部展开 · ⌥M", @"Expanded · ⌥M"))];
    tSub.font = [NSFont systemFontOfSize:10.5];
    tSub.textColor = [NSColor secondaryLabelColor];
    tSub.frame = NSMakeRect(48, 8, toggleW - 56, 15);
    [togglePill addSubview:tSub];
    [root addSubview:togglePill];

    GlassPillButton *filterPill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad + toggleW + 8, y, filterW, headerH) radius:24.0];
    filterPill.isActive = self.showHiddenOnly;
    filterPill.onClick = ^{ weakSelf.showHiddenOnly = !weakSelf.showHiddenOnly; [weakSelf openPanel]; };
    NSImageView *fIcon = [[NSImageView alloc] initWithFrame:NSMakeRect((filterW - 18)/2, 22, 18, 18)];
    fIcon.image = [NSImage imageWithSystemSymbolName:(self.showHiddenOnly ? @"line.3.horizontal.decrease.circle.fill" : @"square.grid.2x2") accessibilityDescription:nil];
    fIcon.contentTintColor = self.showHiddenOnly ? [NSColor controlAccentColor] : [NSColor labelColor];
    [filterPill addSubview:fIcon];
    NSTextField *fLabel = [NSTextField labelWithString:(self.showHiddenOnly ? L(@"仅隐藏", @"Hidden") : L(@"全部", @"All"))];
    fLabel.font = [NSFont systemFontOfSize:10 weight:NSFontWeightMedium];
    fLabel.textColor = [NSColor secondaryLabelColor];
    fLabel.alignment = NSTextAlignmentCenter;
    fLabel.frame = NSMakeRect(2, 6, filterW - 4, 14);
    [filterPill addSubview:fLabel];
    [root addSubview:filterPill];

    GlassPillButton *refreshPill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad + toggleW + 8 + filterW + 8, y, refreshW, headerH) radius:24.0];
    refreshPill.toolTip = L(@"刷新全部小图标", @"Refresh all icons");
    refreshPill.onClick = ^{ [weakSelf captureAllIconsWhileVisibleAndOpenPanel:YES]; };
    NSImageView *rIcon = [[NSImageView alloc] initWithFrame:NSMakeRect((refreshW - 18)/2, (headerH - 18)/2, 18, 18)];
    rIcon.image = [NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"];
    rIcon.contentTintColor = [NSColor labelColor];
    [refreshPill addSubview:rIcon];
    [root addSubview:refreshPill];

    // 2. Search Bar
    y -= (10.0 + searchH);
    NSView *searchBox = [[NSView alloc] initWithFrame:NSMakeRect(pad, y, innerW, searchH)];
    searchBox.wantsLayer = YES;
    searchBox.layer.cornerRadius = 15.0;
    searchBox.layer.backgroundColor = [[NSColor labelColor] colorWithAlphaComponent:0.08].CGColor;
    searchBox.layer.borderColor = [[NSColor whiteColor] colorWithAlphaComponent:0.18].CGColor;
    searchBox.layer.borderWidth = 0.8;
    NSImageView *magIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 8, 14, 14)];
    magIcon.image = [NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:nil];
    magIcon.contentTintColor = [NSColor secondaryLabelColor];
    [searchBox addSubview:magIcon];
    NSTextField *searchField = [[NSTextField alloc] initWithFrame:NSMakeRect(28, 5, innerW - 38, 20)];
    searchField.bordered = NO; searchField.drawsBackground = NO; searchField.focusRingType = NSFocusRingTypeNone;
    searchField.font = [NSFont systemFontOfSize:12];
    searchField.placeholderString = L(@"搜索图标（回车触发）...", @"Search icons (Enter to open)...");
    searchField.stringValue = self.searchQuery ?: @"";
    searchField.delegate = self;
    [searchBox addSubview:searchField];
    [root addSubview:searchBox];

    // 3. Permission Banners
    if (!hasScreenCap) {
        y -= (10.0 + 36.0);
        GlassPillButton *scBanner = [[GlassPillButton alloc] initWithFrame:NSMakeRect(pad, y, innerW, 36.0) radius:16.0];
        scBanner.layer.backgroundColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.20].CGColor;
        scBanner.onClick = ^{
            CGRequestScreenCaptureAccess();
            [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
            [weakSelf closePanel];
        };
        NSTextField *scText = [NSTextField labelWithString:L(@"📷 点此开启「录屏权限」以显示实时状态条", @"📷 Enable Screen Recording for live status bars")];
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
            [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
            [weakSelf closePanel];
        };
        NSTextField *axText = [NSTextField labelWithString:L(@"⚠️ 点此开启「辅助功能」权限以识别和触发图标", @"⚠️ Enable Accessibility to identify and trigger icons")];
        axText.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
        axText.frame = NSMakeRect(12, 9, innerW - 24, 18);
        [axBanner addSubview:axText];
        [root addSubview:axBanner];
    }

    // 4. Bento Grid
    y -= (10.0 + scrollH);
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(pad, y, innerW, scrollH)];
    scrollView.drawsBackground = NO;
    scrollView.hasVerticalScroller = NO;
    scrollView.borderType = NSNoBorder;

    FlippedView *docView = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, innerW, gridContentH)];

    if (displayItems.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:L(@"未找到匹配的菜单栏图标", @"No matching menu bar icons")];
        empty.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        empty.textColor = [NSColor secondaryLabelColor];
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(0, 28, innerW, 24);
        [docView addSubview:empty];
    } else {
        NSMutableArray<MenuBarItemModel *> *liveItems = [displayItems mutableCopy];
        NSMutableArray<GlassPillButton *> *liveTiles = [NSMutableArray arrayWithCapacity:displayItems.count];
        NSMutableArray<NSValue *> *liveRects = [tileRects mutableCopy];

        void (^reflowTiles)(GlassPillButton *draggedTile) = ^(GlassPillButton *draggedTile) {
            NSInteger cCol = 0, cRow = 0;
            [liveRects removeAllObjects];
            for (MenuBarItemModel *m in liveItems) {
                NSInteger sp = (m.frame.size.width > 58.0) ? 2 : 1;
                if (cCol + sp > cols) { cCol = 0; cRow++; }
                CGFloat tx = cCol * (tileW + tileGap);
                CGFloat ty = gridInsetY + cRow * (tileH + tileGap);
                CGFloat tw = (sp == 2) ? (tileW * 2.0 + tileGap) : tileW;
                [liveRects addObject:[NSValue valueWithRect:NSMakeRect(tx, ty, tw, tileH)]];
                cCol += sp;
                if (cCol >= cols) { cCol = 0; cRow++; }
            }
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.16;
                ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                for (NSUInteger idx = 0; idx < liveTiles.count; idx++) {
                    GlassPillButton *t = liveTiles[idx];
                    if (t == draggedTile) continue;
                    t.animator.frame = [liveRects[idx] rectValue];
                }
            } completionHandler:nil];
        };

        for (NSUInteger i = 0; i < displayItems.count; i++) {
            MenuBarItemModel *item = displayItems[i];
            NSRect tileFrame = [tileRects[i] rectValue];

            GlassPillButton *tile = [[GlassPillButton alloc] initWithFrame:tileFrame radius:20.0];
            tile.isDraggable = YES;
            tile.toolTip = [NSString stringWithFormat:@"%@ (%@)", item.displayName, L(@"左键打开 / 拖动排序 / 右键更多", @"Click / Drag / Right-click")];
            tile.onClick = ^{ [weakSelf triggerItem:item rightClick:NO]; };
            __weak GlassPillButton *weakTile = tile;
            tile.onRightClick = ^(NSEvent *event) { [weakSelf showContextMenuForItem:item inView:weakTile event:event]; };
            tile.onDragMoved = ^(NSPoint centerPt) {
                GlassPillButton *strongTile = weakTile;
                if (!strongTile) return;
                NSUInteger curIdx = [liveTiles indexOfObject:strongTile];
                if (curIdx == NSNotFound) return;
                NSUInteger targetIdx = curIdx;
                CGFloat bestDist = CGFLOAT_MAX;
                for (NSUInteger j = 0; j < liveRects.count; j++) {
                    NSRect r = [liveRects[j] rectValue];
                    CGFloat d = hypot(centerPt.x - NSMidX(r), centerPt.y - NSMidY(r));
                    if (d < bestDist) { bestDist = d; targetIdx = j; }
                }
                if (targetIdx != curIdx) {
                    MenuBarItemModel *movedModel = liveItems[curIdx];
                    [liveItems removeObjectAtIndex:curIdx];
                    [liveItems insertObject:movedModel atIndex:targetIdx];
                    [liveTiles removeObjectAtIndex:curIdx];
                    [liveTiles insertObject:strongTile atIndex:targetIdx];
                    reflowTiles(strongTile);
                }
            };
            tile.onDragEnded = ^(NSPoint dropPt) {
                GlassPillButton *strongTile = weakTile;
                [weakSelf commitLiveOrder:liveItems draggedItem:item];
                if (strongTile) {
                    NSUInteger finalIdx = [liveTiles indexOfObject:strongTile];
                    if (finalIdx != NSNotFound && finalIdx < liveRects.count) {
                        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                            ctx.duration = 0.14;
                            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                            strongTile.animator.frame = [liveRects[finalIdx] rectValue];
                        } completionHandler:nil];
                    }
                }
            };

            if (!item.isLiveCaptured && tileFrame.size.width > tileW + 10.0) {
                NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(14, 12, 30, 30)];
                iconView.image = item.iconImage;
                iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
                [tile addSubview:iconView];

                NSTextField *lbl = [NSTextField labelWithString:item.displayName];
                lbl.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
                lbl.textColor = [NSColor whiteColor];
                lbl.lineBreakMode = NSLineBreakByTruncatingTail;
                lbl.frame = NSMakeRect(50, 19, tileFrame.size.width - 62, 16);
                [tile addSubview:lbl];
            } else {
                CGFloat iconPadX = item.isLiveCaptured ? 8.0 : 12.0;
                CGFloat iconPadY = item.isLiveCaptured ? 10.0 : 12.0;
                NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(iconPadX, iconPadY, tileFrame.size.width - iconPadX * 2, tileFrame.size.height - iconPadY * 2)];
                iconView.image = item.iconImage;
                iconView.imageScaling = item.isLiveCaptured ? NSImageScaleProportionallyDown : NSImageScaleProportionallyUpOrDown;
                [tile addSubview:iconView];
            }

            if (item.isPinned) {
                NSView *dot = [[NSView alloc] initWithFrame:NSMakeRect(tileFrame.size.width - 12, tileFrame.size.height - 12, 6, 6)];
                dot.wantsLayer = YES; dot.layer.cornerRadius = 3.0; dot.layer.backgroundColor = [NSColor systemOrangeColor].CGColor;
                [tile addSubview:dot];
            } else if (item.isOffscreen) {
                NSView *dot = [[NSView alloc] initWithFrame:NSMakeRect(tileFrame.size.width - 12, tileFrame.size.height - 12, 5, 5)];
                dot.wantsLayer = YES; dot.layer.cornerRadius = 2.5; dot.layer.backgroundColor = [NSColor controlAccentColor].CGColor;
                [tile addSubview:dot];
            }

            [liveTiles addObject:tile];
            [docView addSubview:tile];
        }
    }

    scrollView.documentView = docView;
    [scrollView.contentView scrollToPoint:NSZeroPoint];
    [scrollView reflectScrolledClipView:scrollView.contentView];
    [root addSubview:scrollView];

    // 5. Footer Pill
    y -= (12.0 + footerH);
    CGFloat pillW = 112.0;
    GlassPillButton *managePill = [[GlassPillButton alloc] initWithFrame:NSMakeRect((width - pillW) / 2.0, y + 1, pillW, 28) radius:14.0];
    __weak GlassPillButton *weakManage = managePill;
    managePill.onClick = ^{ [weakSelf showManageMenuFromView:weakManage]; };
    NSTextField *mLabel = [NSTextField labelWithString:L(@"编辑控制", @"Edit Controls")];
    mLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    mLabel.alignment = NSTextAlignmentCenter;
    mLabel.frame = NSMakeRect(0, 6, pillW, 16);
    [managePill addSubview:mLabel];
    [root addSubview:managePill];

    return root;
}

- (void)commitLiveOrder:(NSArray<MenuBarItemModel *> *)liveItems draggedItem:(MenuBarItemModel *)draggedItem {
    NSMutableArray<NSString *> *order = [NSMutableArray arrayWithCapacity:liveItems.count];
    for (MenuBarItemModel *m in liveItems) [order addObject:m.stableKey];
    for (NSString *k in self.customOrder) {
        if (![order containsObject:k]) [order addObject:k];
    }
    self.customOrder = order;
    [[NSUserDefaults standardUserDefaults] setObject:self.customOrder forKey:kCustomOrderKey];
}

// MARK: - Context & Manage Menus
- (void)showContextMenuForItem:(MenuBarItemModel *)item inView:(NSView *)view event:(NSEvent *)event {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    NSMenuItem *pinItem = [[NSMenuItem alloc] initWithTitle:(item.isPinned ? L(@"取消置顶", @"Unpin from Top") : L(@"置顶到第一排", @"Pin to Top")) action:@selector(menuTogglePin:) keyEquivalent:@""];
    pinItem.target = self; pinItem.representedObject = item; [menu addItem:pinItem];

    NSMenuItem *moveItem = [[NSMenuItem alloc] initWithTitle:(item.isOffscreen ? L(@"固定到外面菜单栏", @"Show on Menu Bar") : L(@"收进面板隐藏", @"Hide in Panel")) action:@selector(menuToggleVisibility:) keyEquivalent:@""];
    moveItem.target = self; moveItem.representedObject = item; [menu addItem:moveItem];

    NSMenuItem *rightTrigger = [[NSMenuItem alloc] initWithTitle:L(@"右键触发此图标", @"Right-Click Icon") action:@selector(menuRightTrigger:) keyEquivalent:@""];
    rightTrigger.target = self; rightTrigger.representedObject = item; [menu addItem:rightTrigger];

    if (item.bundleID.length > 0 && ![item.bundleID isEqualToString:@"com.apple.controlcenter"]) {
        NSMenuItem *openAppItem = [[NSMenuItem alloc] initWithTitle:L(@"直接打开应用窗口", @"Open App Window") action:@selector(menuOpenApp:) keyEquivalent:@""];
        openAppItem.target = self; openAppItem.representedObject = item; [menu addItem:openAppItem];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *ignoreItem = [[NSMenuItem alloc] initWithTitle:L(@"在面板中忽略此图标", @"Ignore Icon") action:@selector(menuIgnoreItem:) keyEquivalent:@""];
    ignoreItem.target = self; ignoreItem.representedObject = item; [menu addItem:ignoreItem];

    [NSMenu popUpContextMenu:menu withEvent:event forView:view];
}

- (void)menuTogglePin:(NSMenuItem *)sender {
    MenuBarItemModel *item = sender.representedObject;
    if (!item) return;
    if ([self.pinnedKeys containsObject:item.stableKey]) [self.pinnedKeys removeObject:item.stableKey];
    else [self.pinnedKeys addObject:item.stableKey];
    [[NSUserDefaults standardUserDefaults] setObject:self.pinnedKeys.allObjects forKey:kPinnedItemsKey];
    [self openPanel];
}

- (void)menuToggleVisibility:(NSMenuItem *)sender {
    MenuBarItemModel *item = sender.representedObject;
    if (item) [self moveItem:item toOutsideMenuBar:item.isOffscreen];
}

- (void)menuRightTrigger:(NSMenuItem *)sender {
    MenuBarItemModel *item = sender.representedObject;
    if (item) [self triggerItem:item rightClick:YES];
}

- (void)menuOpenApp:(NSMenuItem *)sender {
    MenuBarItemModel *item = sender.representedObject;
    if (!item) return;
    [self closePanel];
    [self activateOwningApp:item];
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

    BOOL loginEnabled = NO;
    if (@available(macOS 13.0, *)) loginEnabled = ([SMAppService mainAppService].status == SMAppServiceStatusEnabled);
    NSMenuItem *loginItem = [[NSMenuItem alloc] initWithTitle:L(@"开机自动启动", @"Launch at Login") action:@selector(toggleLaunchAtLogin) keyEquivalent:@""];
    loginItem.target = self; loginItem.state = loginEnabled ? NSControlStateValueOn : NSControlStateValueOff; [menu addItem:loginItem];

    NSMenuItem *hoverItem = [[NSMenuItem alloc] initWithTitle:L(@"鼠标悬停自动呼出", @"Hover to Open") action:@selector(toggleHoverToOpen) keyEquivalent:@""];
    hoverItem.target = self; hoverItem.state = self.hoverToOpen ? NSControlStateValueOn : NSControlStateValueOff; [menu addItem:hoverItem];

    NSMenuItem *colorIconItem = [[NSMenuItem alloc] initWithTitle:L(@"优先显示彩色应用图标", @"Prefer Colorful App Icons") action:@selector(togglePreferColorfulAppIcons) keyEquivalent:@""];
    colorIconItem.target = self; colorIconItem.state = self.preferColorfulAppIcons ? NSControlStateValueOn : NSControlStateValueOff; [menu addItem:colorIconItem];

    if (self.customOrder.count > 0) {
        NSMenuItem *resetOrderItem = [[NSMenuItem alloc] initWithTitle:L(@"重置图标排序", @"Reset Icon Order") action:@selector(resetCustomOrder) keyEquivalent:@""];
        resetOrderItem.target = self; [menu addItem:resetOrderItem];
    }
    if (self.ignoredKeys.count > 0) {
        NSString *restoreTitle = [NSString stringWithFormat:@"%@ (%lu)", L(@"恢复已忽略图标", @"Restore Ignored Icons"), (unsigned long)self.ignoredKeys.count];
        NSMenuItem *restoreItem = [[NSMenuItem alloc] initWithTitle:restoreTitle action:@selector(restoreIgnoredItems) keyEquivalent:@""];
        restoreItem.target = self; [menu addItem:restoreItem];
    }

    NSMenuItem *updateItem = [[NSMenuItem alloc] initWithTitle:L(@"检查更新...", @"Check for Updates...") action:@selector(checkForUpdates) keyEquivalent:@""];
    updateItem.target = self; [menu addItem:updateItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:L(@"退出 MenuCenter", @"Quit MenuCenter") action:@selector(quitApp) keyEquivalent:@"q"];
    quitItem.target = self; [menu addItem:quitItem];

    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, view.bounds.size.height + 4) inView:view];
}

- (void)toggleLaunchAtLogin {
    if (@available(macOS 13.0, *)) {
        SMAppService *svc = [SMAppService mainAppService];
        NSError *err = nil;
        if (svc.status == SMAppServiceStatusEnabled) [svc unregisterAndReturnError:&err];
        else [svc registerAndReturnError:&err];
    }
}

- (void)toggleHoverToOpen {
    self.hoverToOpen = !self.hoverToOpen;
    [[NSUserDefaults standardUserDefaults] setBool:self.hoverToOpen forKey:kHoverOpenKey];
}

- (void)togglePreferColorfulAppIcons {
    self.preferColorfulAppIcons = !self.preferColorfulAppIcons;
    [[NSUserDefaults standardUserDefaults] setBool:self.preferColorfulAppIcons forKey:kPreferAppIconKey];
    [self captureAllIconsWhileVisibleAndOpenPanel:YES];
}

- (void)resetCustomOrder {
    [self.customOrder removeAllObjects];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kCustomOrderKey];
    [self openPanel];
}

- (void)restoreIgnoredItems {
    [self.ignoredKeys removeAllObjects];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kIgnoredItemsKey];
    [self openPanel];
}

- (void)checkForUpdates {
    [self closePanel];
    NSString *currentVer = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"2.5.0";
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/Answer-version/MenuCenter/releases/latest"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"MenuCenter-Updater" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 10.0;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSApp activateIgnoringOtherApps:YES];
            NSAlert *alert = [[NSAlert alloc] init];
            if (error || !data) {
                alert.messageText = L(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = L(@"无法连接到 GitHub，请稍后重试。", @"Could not connect to GitHub. Please try again later.");
                [alert addButtonWithTitle:L(@"好", @"OK")];
                [alert runModal];
                return;
            }
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSString *tagName = json[@"tag_name"];
            NSString *htmlURL = json[@"html_url"] ?: @"https://github.com/Answer-version/MenuCenter/releases";
            if (![tagName isKindOfClass:[NSString class]] || tagName.length == 0) {
                alert.messageText = L(@"已是最新版本", @"You're Up to Date");
                alert.informativeText = [NSString stringWithFormat:L(@"当前版本 v%@ 已是最新。", @"MenuCenter v%@ is the latest version."), currentVer];
                [alert addButtonWithTitle:L(@"好", @"OK")]; [alert runModal]; return;
            }
            NSString *latestVer = [tagName hasPrefix:@"v"] ? [tagName substringFromIndex:1] : tagName;
            if ([latestVer compare:currentVer options:NSNumericSearch] == NSOrderedDescending) {
                alert.messageText = [NSString stringWithFormat:L(@"发现新版本 v%@", @"New Version Available: v%@"), latestVer];
                alert.informativeText = [NSString stringWithFormat:L(@"当前版本：v%@\n最新版本：v%@\n\n是否前往 GitHub Releases 下载更新？", @"Current: v%@\nLatest: v%@\n\nOpen GitHub Releases to download?"), currentVer, latestVer];
                [alert addButtonWithTitle:L(@"前往下载", @"Download")];
                [alert addButtonWithTitle:L(@"稍后", @"Later")];
                if ([alert runModal] == NSAlertFirstButtonReturn) [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:htmlURL]];
            } else {
                alert.messageText = L(@"已是最新版本", @"You're Up to Date");
                alert.informativeText = [NSString stringWithFormat:L(@"当前版本 v%@ 已是最新版本。", @"MenuCenter v%@ is currently the newest version."), currentVer];
                [alert addButtonWithTitle:L(@"好", @"OK")]; [alert runModal];
            }
        });
    }] resume];
}

- (void)quitApp { [NSApp terminate:nil]; }

// MARK: - Trigger Engine (On-Screen CGEvent + Off-Screen/Notch AXPress + App Activate Fallback)
- (BOOL)activateOwningApp:(MenuBarItemModel *)item {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:item.ownerPID];
    if (app && ![app.bundleIdentifier isEqualToString:@"com.apple.controlcenter"]) {
        if (app.bundleURL) {
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            cfg.activates = YES;
            [[NSWorkspace sharedWorkspace] openApplicationAtURL:app.bundleURL configuration:cfg completionHandler:nil];
        }
        return [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
    }
    if (item.bundleID.length > 0 && ![item.bundleID isEqualToString:@"com.apple.controlcenter"]) {
        NSURL *url = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:item.bundleID];
        if (url) {
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            cfg.activates = YES;
            [[NSWorkspace sharedWorkspace] openApplicationAtURL:url configuration:cfg completionHandler:nil];
            return YES;
        }
    }
    return NO;
}

- (void)triggerItem:(MenuBarItemModel *)item rightClick:(BOOL)isRight {
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    [self closePanel];
    [self cancelPendingRehide];

    // Case 1: Already visible on screen -> reliable CGEvent click at exact coordinates
    if (item.isOnScreen && item.frame.origin.x >= 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self performClickAtRect:item.frame rightClick:isRight];
        });
        return;
    }

    // Case 2: Hidden by spacer OR behind MacBook Notch -> temporarily expand spacer, check live visibility
    BOOL wasHiding = self.isHidingEnabled;
    if (wasHiding) {
        self.isHidingEnabled = NO;
        [self updateSpacerLength];
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSArray<MenuBarItemModel *> *latest = [self scanMenuBarWindows];
        MenuBarItemModel *target = item;
        for (MenuBarItemModel *m in latest) {
            if ([m.stableKey isEqualToString:item.stableKey] || (item.windowID > 0 && m.windowID == item.windowID)) {
                target = m;
                break;
            }
        }

        if (target.isOnScreen && target.frame.origin.x >= 0) {
            // Slid into visible area -> click directly with CGEvent
            [self performClickAtRect:target.frame rightClick:isRight];
            if (wasHiding) [self scheduleSmartRehide];
        } else {
            // Still behind MacBook Notch / left app menu -> trigger directly via AXPress / AXShowMenu!
            BOOL axSucceeded = NO;
            if (target.axElement) {
                AXUIElementRef el = (__bridge AXUIElementRef)target.axElement;
                CFStringRef action = isRight ? kAXShowMenuAction : kAXPressAction;
                AXError err = AXUIElementPerformAction(el, action);
                if (err != kAXErrorSuccess && isRight) {
                    err = AXUIElementPerformAction(el, kAXPressAction);
                }
                axSucceeded = (err == kAXErrorSuccess);
            }
            // If app doesn't support AXPress while hidden behind notch, activate its main window directly
            if (!axSucceeded) {
                [self activateOwningApp:target];
            }
            if (wasHiding) [self scheduleSmartRehide];
        }
    });
}

- (void)moveItem:(MenuBarItemModel *)item toOutsideMenuBar:(BOOL)showOutside {
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    [self closePanel];
    [self cancelPendingRehide];

    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) self.spacerItem.length = 18.0;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSArray<MenuBarItemModel *> *latest = [self scanMenuBarWindows];
        CGRect fromRect = item.frame;
        for (MenuBarItemModel *m in latest) {
            if ([m.stableKey isEqualToString:item.stableKey] || (item.windowID > 0 && m.windowID == item.windowID)) {
                fromRect = m.frame; break;
            }
        }
        NSWindow *spacerWin = self.spacerItem.button.window;
        NSWindow *triggerWin = self.triggerItem.button.window;
        if (spacerWin && triggerWin) {
            NSRect spacerFrame = spacerWin.frame;
            NSRect triggerFrame = triggerWin.frame;
            CGFloat primaryH = [NSScreen screens].firstObject.frame.size.height;
            CGFloat spacerMidY = primaryH - NSMidY(spacerFrame);
            CGFloat targetX = showOutside ? (NSMinX(triggerFrame) - 2.0) : (NSMinX(spacerFrame) - 28.0);
            CGPoint fromPt = CGPointMake(CGRectGetMidX(fromRect), CGRectGetMidY(fromRect));
            CGPoint toPt = CGPointMake(targetX, spacerMidY);

            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                [self performCommandDragFrom:fromPt to:toPt];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (restoreHiding) self.spacerItem.length = 10000.0;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self openPanel];
                    });
                });
            });
            return;
        }
        if (restoreHiding) self.spacerItem.length = 10000.0;
    });
}

- (void)performCommandDragFrom:(CGPoint)fromPt to:(CGPoint)toPt {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) return;
    CGEventRef moveStart = CGEventCreateMouseEvent(source, kCGEventMouseMoved, fromPt, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, moveStart); CFRelease(moveStart); usleep(25000);
    CGEventRef cmdDown = CGEventCreateKeyboardEvent(source, (CGKeyCode)55, true);
    CGEventSetFlags(cmdDown, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, cmdDown); CFRelease(cmdDown); usleep(30000);
    CGEventRef down = CGEventCreateMouseEvent(source, kCGEventLeftMouseDown, fromPt, kCGMouseButtonLeft);
    CGEventSetFlags(down, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, down); CFRelease(down); usleep(45000);
    int steps = 16;
    for (int i = 1; i <= steps; i++) {
        CGFloat t = (CGFloat)i / (CGFloat)steps;
        CGPoint cur = CGPointMake(fromPt.x + (toPt.x - fromPt.x) * t, fromPt.y + (toPt.y - fromPt.y) * t);
        CGEventRef drag = CGEventCreateMouseEvent(source, kCGEventLeftMouseDragged, cur, kCGMouseButtonLeft);
        CGEventSetFlags(drag, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, drag); CFRelease(drag); usleep(14000);
    }
    usleep(80000);
    CGEventRef up = CGEventCreateMouseEvent(source, kCGEventLeftMouseUp, toPt, kCGMouseButtonLeft);
    CGEventSetFlags(up, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, up); CFRelease(up); usleep(25000);
    CGEventRef cmdUp = CGEventCreateKeyboardEvent(source, (CGKeyCode)55, false);
    CGEventPost(kCGHIDEventTap, cmdUp); CFRelease(cmdUp); CFRelease(source);
}

- (void)cancelPendingRehide {
    if (self.autoRehideFallback) { dispatch_block_cancel(self.autoRehideFallback); self.autoRehideFallback = nil; }
    if (self.rehideClickMonitor) { [NSEvent removeMonitor:self.rehideClickMonitor]; self.rehideClickMonitor = nil; }
}

- (void)scheduleSmartRehide {
    [self cancelPendingRehide];
    __weak typeof(self) weakSelf = self;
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
    dispatch_block_t fallback = dispatch_block_create(0, ^{
        [weakSelf cancelPendingRehide];
        weakSelf.isHidingEnabled = YES;
        [weakSelf updateSpacerLength];
    });
    self.autoRehideFallback = fallback;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), fallback);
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
    CGEventPost(kCGHIDEventTap, move); usleep(20000);
    CGEventPost(kCGHIDEventTap, down); usleep(30000);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(move); CFRelease(down); CFRelease(up); CFRelease(source);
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
