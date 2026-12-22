#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ServiceManagement/ServiceManagement.h>

static NSString * const kSchemaVersionKey = @"com.menucenter.schemaVersion";
static NSInteger  const kCurrentSchemaVer = 2;

static NSString * const kIgnoredItemsKey  = @"com.menucenter.ignoredKeys";
static NSString * const kPinnedItemsKey   = @"com.menucenter.pinnedKeys";
static NSString * const kHoverOpenKey     = @"com.menucenter.hoverToOpen";
static NSString * const kCustomOrderKey   = @"com.menucenter.customOrder";
static NSString * const kPreferAppIconKey = @"com.menucenter.preferAppIcon";
static NSString * const kFallbackVersion  = @"2.6.2";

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

static BOOL IsLegacyStaleKey(NSString *key) {
    if (key.length == 0) return YES;
    if ([key hasPrefix:@"com.menucenter."]) return YES;
    if ([key hasPrefix:@"wid-"]) return YES;
    // Legacy format from pre-v2.4: "<owner>-<width>-<windowID>" (e.g. "控制中心-82-149867")
    static NSRegularExpression *legacyRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        legacyRegex = [NSRegularExpression regularExpressionWithPattern:@"^(控制中心|ControlCenter)-\\d+-\\d+$"
                                                                options:0
                                                                  error:nil];
    });
    NSRange range = NSMakeRange(0, key.length);
    return ([legacyRegex firstMatchInString:key options:0 range:range] != nil);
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
@property (nonatomic, copy, nullable) void (^onDragMoved)(NSPoint currentCenterInSuperview);
@property (nonatomic, copy, nullable) void (^onDragEnded)(void);
@property (nonatomic, assign) BOOL isDraggable;
@property (nonatomic, assign) BOOL isHovering;
@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) BOOL isActive;
@property (nonatomic, assign) CGFloat pillRadius;
@property (nonatomic, strong, nullable) NSColor *baseTintColor;
@property (nonatomic, strong, nullable) NSColor *hoverTintColor;
@property (nonatomic, strong, nullable) NSColor *borderTintColor;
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

- (void)clearCallbacks {
    self.onClick = nil;
    self.onRightClick = nil;
    self.onDragMoved = nil;
    self.onDragEnded = nil;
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

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    return NSPointInRect(local, self.bounds) ? self : nil;
}

- (void)mouseEntered:(NSEvent * __unused)event {
    self.isHovering = YES;
    [self updateAppearanceAnimated:YES];
}

- (void)mouseExited:(NSEvent * __unused)event {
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
        if (self.onDragEnded) self.onDragEnded();
        return;
    }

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

- (void)setBaseTintColor:(NSColor *)baseTintColor {
    _baseTintColor = baseTintColor;
    [self updateAppearanceAnimated:NO];
}

- (void)updateAppearanceAnimated:(BOOL)animated {
    CGColorRef bgColor;
    if (self.baseTintColor) {
        if (self.isPressed) {
            bgColor = [self.baseTintColor colorWithAlphaComponent:MIN(1.0, self.baseTintColor.alphaComponent + 0.14)].CGColor;
        } else if (self.isHovering || self.isActive) {
            NSColor *hover = self.hoverTintColor ?: [self.baseTintColor colorWithAlphaComponent:MIN(1.0, self.baseTintColor.alphaComponent + 0.08)];
            bgColor = hover.CGColor;
        } else {
            bgColor = self.baseTintColor.CGColor;
        }
    } else {
        CGFloat bgAlpha = self.isPressed ? 0.30 : ((self.isHovering || self.isActive) ? 0.22 : 0.13);
        bgColor = [[NSColor whiteColor] colorWithAlphaComponent:bgAlpha].CGColor;
    }

    CGColorRef borderColor;
    if (self.borderTintColor) {
        CGFloat alpha = (self.isHovering || self.isActive) ? MIN(1.0, self.borderTintColor.alphaComponent + 0.18) : self.borderTintColor.alphaComponent;
        borderColor = [self.borderTintColor colorWithAlphaComponent:alpha].CGColor;
    } else {
        CGFloat borderAlpha = (self.isHovering || self.isActive) ? 0.45 : 0.24;
        borderColor = [[NSColor whiteColor] colorWithAlphaComponent:borderAlpha].CGColor;
    }

    CGFloat scale = self.isPressed ? 0.96 : (self.isHovering ? 1.025 : 1.0);

    void (^apply)(void) = ^{
        self.layer.backgroundColor = bgColor;
        self.layer.borderColor = borderColor;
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
@property (nonatomic, copy, nullable) void (^onHoverTriggered)(void);
@property (nonatomic, strong, nullable) dispatch_block_t pendingBlock;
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

- (void)mouseEntered:(NSEvent * __unused)event {
    [self cancelPending];
    __weak typeof(self) weakSelf = self;
    dispatch_block_t block = dispatch_block_create(0, ^{
        weakSelf.pendingBlock = nil;
        if (weakSelf.onHoverTriggered) weakSelf.onHoverTriggered();
    });
    self.pendingBlock = block;
    // 150ms debounce to avoid accidental pop-open when brushing past icon
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

- (void)mouseExited:(NSEvent * __unused)event {
    [self cancelPending];
}

- (void)cancelPending {
    if (self.pendingBlock) {
        dispatch_block_cancel(self.pendingBlock);
        self.pendingBlock = nil;
    }
}

- (void)dealloc {
    [self cancelPending];
}

@end

@interface FloatingControlPanel : NSPanel
@property (nonatomic, copy, nullable) void (^onEscape)(void);
@end
@implementation FloatingControlPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)cancelOperation:(id __unused)sender { if (self.onEscape) self.onEscape(); }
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

// MARK: - AppDelegate
@interface AppDelegate : NSObject <NSApplicationDelegate, NSTextFieldDelegate>
@property (nonatomic, strong) NSStatusItem *triggerItem;
@property (nonatomic, strong) NSStatusItem *spacerItem;
@property (nonatomic, strong) FloatingControlPanel *panel;

// Persistent shell subviews (prevents destroying search field & IME on updates!)
@property (nonatomic, strong, nullable) NSVisualEffectView *panelRootView;
@property (nonatomic, strong, nullable) GlassPillButton *togglePill;
@property (nonatomic, strong, nullable) NSView *toggleBadge;
@property (nonatomic, strong, nullable) NSImageView *toggleEyeIcon;
@property (nonatomic, strong, nullable) NSTextField *toggleTitleLabel;
@property (nonatomic, strong, nullable) NSTextField *toggleSubLabel;
@property (nonatomic, strong, nullable) GlassPillButton *filterPill;
@property (nonatomic, strong, nullable) NSImageView *filterIcon;
@property (nonatomic, strong, nullable) NSTextField *filterLabel;
@property (nonatomic, strong, nullable) GlassPillButton *refreshPill;
@property (nonatomic, strong, nullable) NSView *searchBox;
@property (nonatomic, strong, nullable) NSTextField *searchField;
@property (nonatomic, strong, nullable) GlassPillButton *scBanner;
@property (nonatomic, strong, nullable) GlassPillButton *axBanner;
@property (nonatomic, strong, nullable) NSScrollView *gridScrollView;
@property (nonatomic, strong, nullable) FlippedView *gridDocView;
@property (nonatomic, strong, nullable) GlassPillButton *managePill;

// Live drag-reorder state (owned here, never strongly captured inside tile blocks!)
@property (nonatomic, strong) NSMutableArray<MenuBarItemModel *> *liveItems;
@property (nonatomic, strong) NSMutableArray<GlassPillButton *> *liveTiles;
@property (nonatomic, strong) NSMutableArray<NSValue *> *liveRects;
@property (nonatomic, assign) NSInteger gridCols;
@property (nonatomic, assign) CGFloat gridTileW;
@property (nonatomic, assign) CGFloat gridTileH;
@property (nonatomic, assign) CGFloat gridTileGap;
@property (nonatomic, assign) CGFloat gridInsetY;

@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id rehideClickMonitor;
@property (nonatomic, assign) pid_t activeRehideTargetPID;
@property (nonatomic, assign) BOOL isHidingEnabled;
@property (nonatomic, assign) BOOL showHiddenOnly;
@property (nonatomic, assign) BOOL hoverToOpen;
@property (nonatomic, assign) BOOL preferColorfulAppIcons;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, strong) NSArray<MenuBarItemModel *> *items;
@property (nonatomic, strong) NSArray<MenuBarItemModel *> *filteredItems;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *iconCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *appIconCache;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *knownMenuBarPIDs;
@property (nonatomic, assign) BOOL hasCompletedColdScan;
@property (nonatomic, assign) BOOL isScanning;
@property (nonatomic, assign) BOOL pendingFollowUpScan;
@property (nonatomic, assign) NSUInteger panelAnimToken;
@property (nonatomic, assign) BOOL isDraggingAnyTile;
@property (nonatomic, strong) dispatch_queue_t scanQueue;
@property (nonatomic, strong) NSMutableSet<NSString *> *ignoredKeys;
@property (nonatomic, strong) NSMutableSet<NSString *> *pinnedKeys;
@property (nonatomic, strong) NSMutableArray<NSString *> *customOrder;
@property (nonatomic, strong, nullable) dispatch_block_t autoRehideFallback;
@property (nonatomic, assign) EventHotKeyRef hotKeyRef;
@property (nonatomic, assign) EventHandlerRef hotKeyHandlerRef;
- (void)togglePanel;
@end

static OSStatus HotKeyHandler(EventHandlerCallRef __unused nextHandler, EventRef __unused theEvent, void *userData) {
    AppDelegate *delegate = (__bridge AppDelegate *)userData;
    dispatch_async(dispatch_get_main_queue(), ^{ [delegate togglePanel]; });
    return noErr;
}

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification * __unused)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.isHidingEnabled = YES;
    self.showHiddenOnly = NO;
    self.searchQuery = @"";
    self.iconCache = [NSMutableDictionary dictionary];
    self.appIconCache = [NSMutableDictionary dictionary];
    self.knownMenuBarPIDs = [NSMutableSet set];
    self.scanQueue = dispatch_queue_create("com.menucenter.scan", DISPATCH_QUEUE_SERIAL);
    self.items = @[];
    self.liveItems = [NSMutableArray array];
    self.liveTiles = [NSMutableArray array];
    self.liveRects = [NSMutableArray array];

    [self loadAndMigratePreferences];
    [self setupTriggerItem];
    [self setupSpacerItem];
    [self registerGlobalHotKey];

    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(themeDidChange:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(appDidLaunch:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(appDidTerminate:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenParametersDidChange:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(systemDidWakeOrUnlock:) name:NSWorkspaceDidWakeNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(systemDidWakeOrUnlock:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];

    // Fast background cold scan on launch, then open panel instantly once populated
    [self refreshItemsAsyncWithFullProbe:YES completion:^{
        [self captureAllIconsWhileVisibleAndOpenPanel:YES];
    }];
}

- (void)applicationWillTerminate:(NSNotification * __unused)notification {
    [self cancelPendingRehide];
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
        self.globalClickMonitor = nil;
    }
    if (self.hotKeyRef) {
        UnregisterEventHotKey(self.hotKeyRef);
        self.hotKeyRef = NULL;
    }
    if (self.hotKeyHandlerRef) {
        RemoveEventHandler(self.hotKeyHandlerRef);
        self.hotKeyHandlerRef = NULL;
    }
}

- (void)loadAndMigratePreferences {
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

    // One-time schema migration: prune legacy pre-v2.4 "控制中心-<w>-<wid>" / "wid-*" / "com.menucenter.*" keys
    NSInteger savedSchema = [defaults integerForKey:kSchemaVersionKey];
    if (savedSchema < kCurrentSchemaVer) {
        NSMutableSet<NSString *> *cleanIgnored = [NSMutableSet set];
        for (NSString *k in self.ignoredKeys) {
            if ([k isKindOfClass:[NSString class]] && !IsLegacyStaleKey(k)) [cleanIgnored addObject:k];
        }
        NSMutableSet<NSString *> *cleanPinned = [NSMutableSet set];
        for (NSString *k in self.pinnedKeys) {
            if ([k isKindOfClass:[NSString class]] && !IsLegacyStaleKey(k)) [cleanPinned addObject:k];
        }
        NSMutableArray<NSString *> *cleanOrder = [NSMutableArray array];
        NSMutableSet<NSString *> *seenOrder = [NSMutableSet set];
        for (NSString *k in self.customOrder) {
            if ([k isKindOfClass:[NSString class]] && !IsLegacyStaleKey(k) && ![seenOrder containsObject:k]) {
                [seenOrder addObject:k];
                [cleanOrder addObject:k];
            }
        }
        self.ignoredKeys = cleanIgnored;
        self.pinnedKeys = cleanPinned;
        self.customOrder = cleanOrder;
        [defaults setObject:cleanIgnored.allObjects forKey:kIgnoredItemsKey];
        [defaults setObject:cleanPinned.allObjects forKey:kPinnedItemsKey];
        [defaults setObject:cleanOrder forKey:kCustomOrderKey];
        [defaults setInteger:kCurrentSchemaVer forKey:kSchemaVersionKey];
    }

    if (![defaults objectForKey:@"NSStatusItem Preferred Position com.menucenter.trigger"]) {
        [defaults setDouble:1.0 forKey:@"NSStatusItem Preferred Position com.menucenter.trigger"];
    }
    if (![defaults objectForKey:@"NSStatusItem Preferred Position com.menucenter.spacer"]) {
        [defaults setDouble:2.0 forKey:@"NSStatusItem Preferred Position com.menucenter.spacer"];
    }
    [defaults synchronize];
}

- (void)systemDidWakeOrUnlock:(NSNotification * __unused)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshAfterEnvironmentChange];
    });
}

- (void)themeDidChange:(NSNotification * __unused)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshAfterEnvironmentChange];
    });
}

- (void)screenParametersDidChange:(NSNotification * __unused)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self updateSpacerLength];
        [self refreshAfterEnvironmentChange];
    });
}

- (void)refreshAfterEnvironmentChange {
    [self refreshItemsAsyncWithFullProbe:NO completion:^{
        if ([self itemsNeedingLiveCaptureFrom:self.items].count > 0 && CGPreflightScreenCaptureAccess()) {
            [self captureAllIconsWhileVisibleAndOpenPanel:NO];
        } else if (self.panel && self.panel.isVisible && !self.isDraggingAnyTile) {
            [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }
    }];
}

- (void)appDidTerminate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app) {
        [self.knownMenuBarPIDs removeObject:@(app.processIdentifier)];
    }
}

- (void)appDidLaunch:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t launchedPID = app.processIdentifier;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Probe only the newly launched PID off-main-thread
        dispatch_async(self.scanQueue, ^{
            AXUIElementRef axApp = AXUIElementCreateApplication(launchedPID);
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
                [self.knownMenuBarPIDs addObject:@(launchedPID)];
                [self refreshItemsAsyncWithFullProbe:NO completion:^{
                    NSMutableArray<MenuBarItemModel *> *missing = [NSMutableArray array];
                    for (MenuBarItemModel *m in [self itemsNeedingLiveCaptureFrom:self.items]) {
                        if (!self.iconCache[m.stableKey]) [missing addObject:m];
                    }
                    if (missing.count > 0) [self captureIconsWithScreenCaptureKitForItems:missing completion:nil];
                }];
            });
        });
    });
}

- (void)registerGlobalHotKey {
    EventTypeSpec eventType = { kEventClassKeyboard, kEventHotKeyPressed };
    OSStatus handlerStatus = InstallApplicationEventHandler(&HotKeyHandler, 1, &eventType, (__bridge void *)self, &_hotKeyHandlerRef);
    if (handlerStatus != noErr) {
        NSLog(@"[MenuCenter] Failed to install hotkey handler: %d", (int)handlerStatus);
        return;
    }
    EventHotKeyID hotKeyID = { 'MCTR', 1 };
    OSStatus regStatus = RegisterEventHotKey(kVK_ANSI_M, optionKey, hotKeyID, GetApplicationEventTarget(), 0, &_hotKeyRef);
    if (regStatus != noErr) {
        NSLog(@"[MenuCenter] Global hotkey Option+M registration failed (conflict?): %d", (int)regStatus);
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication * __unused)sender hasVisibleWindows:(BOOL __unused)flag {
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
        tracker.onHoverTriggered = ^{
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

- (CGFloat)computedHideSpacerLength {
    NSScreen *active = [self activeMenuBarScreen];
    CGFloat screenW = active ? active.frame.size.width : 1512.0;
    // Use bounded spacer length scaled to active screen instead of hardcoded 10000pt
    // to avoid giant off-screen menu bar windows spilling onto adjacent displays
    return MIN(MAX(screenW + 600.0, 1800.0), 4800.0);
}

- (void)updateSpacerLength {
    if (!self.spacerItem) return;
    self.spacerItem.length = self.isHidingEnabled ? [self computedHideSpacerLength] : 18.0;
}

- (NSArray<MenuBarItemModel *> *)itemsNeedingLiveCaptureFrom:(NSArray<MenuBarItemModel *> *)models {
    NSMutableArray<MenuBarItemModel *> *needed = [NSMutableArray array];
    for (MenuBarItemModel *m in models) {
        if (m.windowID == 0) continue;
        if (self.preferColorfulAppIcons && m.hasRealAppIcon && m.frame.size.width <= 58.0) continue;
        [needed addObject:m];
    }
    return needed;
}

- (void)captureAllIconsWhileVisibleAndOpenPanel:(BOOL)shouldOpen {
    NSArray<MenuBarItemModel *> *targets = [self itemsNeedingLiveCaptureFrom:self.items];
    if (!CGPreflightScreenCaptureAccess() || targets.count == 0) {
        if (shouldOpen) {
            [self openPanel];
        } else if (self.panel && self.panel.isVisible && !self.isDraggingAnyTile) {
            [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }
        return;
    }

    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) self.spacerItem.length = 18.0;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshItemsAsyncWithFullProbe:NO completion:^{
            [self captureIconsWithScreenCaptureKitForItems:self.items completion:^{
                if (restoreHiding) self.spacerItem.length = [self computedHideSpacerLength];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (shouldOpen) {
                        [self openPanel];
                    } else if (self.panel && self.panel.isVisible && !self.isDraggingAnyTile) {
                        [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
                    }
                });
            }];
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

    NSArray<MenuBarItemModel *> *targets = [self itemsNeedingLiveCaptureFrom:models];
    if (targets.count == 0) {
        if (completion) completion();
        return;
    }

    // Snapshot immutable (windowID -> stableKey) lookup on main thread to avoid data races
    NSMutableDictionary<NSNumber *, NSString *> *widToKey = [NSMutableDictionary dictionaryWithCapacity:targets.count];
    for (MenuBarItemModel *m in targets) {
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
                        weakSelf.iconCache[stableKey] = img;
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

static BOOL IsAppCandidateForMenuBar(NSRunningApplication *app, pid_t myPID) {
    if (!app || app.processIdentifier == myPID) return NO;
    NSString *bundleID = app.bundleIdentifier ?: @"";
    if ([bundleID isEqualToString:@"com.menucenter.app"]) return NO;
    if (app.activationPolicy == NSApplicationActivationPolicyProhibited) return NO;
    NSString *name = app.localizedName ?: @"";
    if ([name containsString:@"AutoFill"] || [name containsString:@"自动填充"] ||
        [name containsString:@"Web Content"] || [name containsString:@"网页内容"] ||
        [name containsString:@"Open and Save Panel"] || [name containsString:@"QuickLook"] ||
        [name containsString:@"ViewService"]) {
        return NO;
    }
    return YES;
}

static BOOL IsSystemMenuHostBundleID(NSString *bundleID) {
    return ([bundleID isEqualToString:@"com.apple.controlcenter"] ||
            [bundleID isEqualToString:@"com.apple.systemuiserver"] ||
            [bundleID isEqualToString:@"com.apple.TextInputMenuAgent"]);
}

// Compute physical notch X-range in Quartz global coordinates (nil/empty if no notch)
- (BOOL)isFrameOccludedByNotch:(CGRect)bounds onScreen:(NSScreen *)screen {
    if (!screen) return NO;
    NSRect auxLeft = screen.auxiliaryTopLeftArea;
    NSRect auxRight = screen.auxiliaryTopRightArea;
    if (NSIsEmptyRect(auxLeft) || NSIsEmptyRect(auxRight)) return NO;
    CGFloat notchMinX = NSMaxX(auxLeft);
    CGFloat notchMaxX = NSMinX(auxRight);
    if (notchMaxX <= notchMinX) return NO;
    return (CGRectGetMaxX(bounds) > notchMinX + 1.0 && CGRectGetMinX(bounds) < notchMaxX - 1.0);
}

// MARK: - Fast Parallel Off-Main-Thread AXExtrasMenuBar + Hybrid CGWindowList Scanner
- (NSImage *)cachedAppIconForBundleID:(NSString *)bundleID app:(nullable NSRunningApplication *)app fallbackName:(NSString *)fallbackName hasRealIcon:(BOOL *)outHasReal {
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

- (void)sortItemsArray:(NSMutableArray<MenuBarItemModel *> *)results {
    NSArray<NSString *> *order = [self.customOrder copy];
    [results sortUsingComparator:^NSComparisonResult(MenuBarItemModel *a, MenuBarItemModel *b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? NSOrderedAscending : NSOrderedDescending;
        NSUInteger idxA = [order indexOfObject:a.stableKey];
        NSUInteger idxB = [order indexOfObject:b.stableKey];
        if (idxA != NSNotFound && idxB != NSNotFound && idxA != idxB) return (idxA < idxB) ? NSOrderedAscending : NSOrderedDescending;
        if (idxA != NSNotFound && idxB == NSNotFound) return NSOrderedAscending;
        if (idxA == NSNotFound && idxB != NSNotFound) return NSOrderedDescending;
        if (a.isOffscreen != b.isOffscreen) return a.isOffscreen ? NSOrderedAscending : NSOrderedDescending;
        return (a.frame.origin.x < b.frame.origin.x) ? NSOrderedAscending : NSOrderedDescending;
    }];
}

- (BOOL)itemsList:(NSArray<MenuBarItemModel *> *)a differsFrom:(NSArray<MenuBarItemModel *> *)b {
    if (a.count != b.count) return YES;
    for (NSUInteger i = 0; i < a.count; i++) {
        MenuBarItemModel *x = a[i], *y = b[i];
        if (![x.stableKey isEqualToString:y.stableKey]) return YES;
        if (x.isOffscreen != y.isOffscreen) return YES;
        if (x.isPinned != y.isPinned) return YES;
        if (x.windowID != y.windowID) return YES;
        if (fabs(x.frame.size.width - y.frame.size.width) > 4.0) return YES;
    }
    return NO;
}

- (void)refreshItemsAsyncWithFullProbe:(BOOL)forceFullProbe completion:(void (^ _Nullable)(void))completion {
    if (self.isScanning) {
        if (completion) {
            self.pendingFollowUpScan = YES;
            // Ensure caller isn't dropped when coalesced
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), completion);
        }
        return;
    }
    self.isScanning = YES;

    // Snapshot immutable state on main thread
    pid_t myPID = [[NSProcessInfo processInfo] processIdentifier];
    NSScreen *activeScreen = [self activeMenuBarScreen];
    CGFloat screenMinX = activeScreen ? activeScreen.frame.origin.x : 0.0;
    CGFloat screenMaxX = activeScreen ? NSMaxX(activeScreen.frame) : 1440.0;
    NSRect auxLeft = activeScreen ? activeScreen.auxiliaryTopLeftArea : NSZeroRect;
    NSRect auxRight = activeScreen ? activeScreen.auxiliaryTopRightArea : NSZeroRect;
    BOOL hasAX = AXIsProcessTrusted();
    BOOL doFullProbe = (forceFullProbe || !self.hasCompletedColdScan || self.knownMenuBarPIDs.count == 0);
    NSSet<NSNumber *> *knownSnapshot = [self.knownMenuBarPIDs copy];
    NSSet<NSString *> *ignoredSnapshot = [self.ignoredKeys copy];
    NSSet<NSString *> *pinnedSnapshot = [self.pinnedKeys copy];
    NSDictionary<NSString *, NSImage *> *iconCacheSnapshot = [self.iconCache copy];
    BOOL preferColorful = self.preferColorfulAppIcons;

    // Snapshot candidate running apps cleanly on main thread
    NSArray<NSRunningApplication *> *rawApps = [[NSWorkspace sharedWorkspace] runningApplications];
    NSMutableArray<NSRunningApplication *> *candidates = [NSMutableArray array];
    for (NSRunningApplication *app in rawApps) {
        if (!IsAppCandidateForMenuBar(app, myPID)) continue;
        NSString *bid = app.bundleIdentifier ?: @"";
        if (!doFullProbe && !IsSystemMenuHostBundleID(bid) && ![knownSnapshot containsObject:@(app.processIdentifier)]) {
            continue;
        }
        [candidates addObject:app];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.scanQueue, ^{
        // 1. CGWindow layer-25 collection off main thread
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

        // 2. Parallel AXExtrasMenuBar probe with 120ms IPC timeout per app!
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
                                if (!AXCopyFrame(axItem, &axFrame)) continue;
                                if (axFrame.size.width < 10.0 || axFrame.size.width > 360.0 || axFrame.size.height < 14.0 || axFrame.size.height > 52.0) continue;
                                NSString *axTitle = AXCopyStringAttr(axItem, kAXTitleAttribute) ?: @"";
                                NSString *axDesc  = AXCopyStringAttr(axItem, kAXDescriptionAttribute) ?: @"";
                                NSString *axIdent = AXCopyStringAttr(axItem, CFSTR("AXIdentifier")) ?: @"";
                                [appEntries addObject:@{
                                    @"app": app,
                                    @"pid": @(pid),
                                    @"bundleID": bundleID,
                                    @"ownerName": localizedName,
                                    @"itemCount": @(axItems.count),
                                    @"idx": @(idx),
                                    @"frame": [NSValue valueWithRect:axFrame],
                                    @"title": axTitle,
                                    @"desc": axDesc,
                                    @"ident": axIdent,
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

        // Order third-party entries before ControlCenter/SystemUIServer for clean deduplication
        [rawAXEntries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSString *ba = a[@"bundleID"], *bb = b[@"bundleID"];
            BOOL aSys = ([ba isEqualToString:@"com.apple.controlcenter"] || [ba isEqualToString:@"com.apple.systemuiserver"]);
            BOOL bSys = ([bb isEqualToString:@"com.apple.controlcenter"] || [bb isEqualToString:@"com.apple.systemuiserver"]);
            if (aSys != bSys) return aSys ? NSOrderedDescending : NSOrderedAscending;
            CGRect ra = [a[@"frame"] rectValue], rb = [b[@"frame"] rectValue];
            return (ra.origin.x < rb.origin.x) ? NSOrderedAscending : NSOrderedDescending;
        }];

        // Notch occlusion check helper
        BOOL (^inNotch)(CGRect) = ^BOOL(CGRect b) {
            if (NSIsEmptyRect(auxLeft) || NSIsEmptyRect(auxRight)) return NO;
            CGFloat nMin = NSMaxX(auxLeft), nMax = NSMinX(auxRight);
            return (nMax > nMin) && (CGRectGetMaxX(b) > nMin + 1.0 && CGRectGetMinX(b) < nMax - 1.0);
        };

        // Hop back to main thread for fast icon cache lookup & UI model assembly
        dispatch_async(dispatch_get_main_queue(), ^{
            AppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;

            if (hasAX) {
                if (doFullProbe) {
                    [strongSelf.knownMenuBarPIDs removeAllObjects];
                    strongSelf.hasCompletedColdScan = YES;
                }
                [strongSelf.knownMenuBarPIDs unionSet:discoveredPIDs];
            }

            NSMutableArray<MenuBarItemModel *> *results = [NSMutableArray array];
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

                BOOL hasValidX = (fabs(axFrame.origin.x) > 0.5);
                if (hasValidX) {
                    BOOL overlapsExisting = NO;
                    for (NSValue *rv in claimedAXRects) {
                        CGRect er = [rv rectValue];
                        if (fabs(er.origin.x - axFrame.origin.x) <= 5.0 && fabs(er.size.width - axFrame.size.width) <= 5.0) {
                            overlapsExisting = YES; break;
                        }
                    }
                    if (overlapsExisting) continue;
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

                MenuBarItemModel *model = [[MenuBarItemModel alloc] init];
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
                    model.displayName = L(@"输入法", @"Input Source");
                    model.iconImage = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:@"Input"];
                    model.iconImage.template = YES;
                } else {
                    model.displayName = ownerName.length > 0 ? ownerName : (axDesc.length > 0 ? axDesc : bundleID);
                    BOOL hasReal = NO;
                    model.iconImage = [strongSelf cachedAppIconForBundleID:bundleID app:app fallbackName:model.displayName hasRealIcon:&hasReal];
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
                    if (LooksLikeBundleID(name)) {
                        if (!detectedBundleID || name.length < detectedBundleID.length) detectedBundleID = name;
                    } else if (name.length > 0 && ![name hasPrefix:@"Item-"]) {
                        specificName = name;
                    }
                    BOOL isProxy = LooksLikeBundleID(name) && ![name hasSuffix:@".statusItem"] && ![name hasPrefix:@"com.apple.menuextra."];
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

                MenuBarItemModel *model = [[MenuBarItemModel alloc] init];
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
                    model.iconImage = [strongSelf cachedAppIconForBundleID:detectedBundleID app:nil fallbackName:(model.displayName ?: detectedBundleID) hasRealIcon:&hasReal];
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

            [strongSelf sortItemsArray:results];
            strongSelf.items = results;
            strongSelf.isScanning = NO;

            if (completion) completion();

            if (strongSelf.pendingFollowUpScan) {
                strongSelf.pendingFollowUpScan = NO;
                [strongSelf refreshItemsAsyncWithFullProbe:NO completion:nil];
            }
        });
    });
}

// MARK: - Panel Shell & Lifecycle (Persistent Search Field!)
- (void)ensurePanelShellWithWidth:(CGFloat)width {
    if (self.panel && self.panelRootView) return;

    __weak typeof(self) weakSelf = self;
    self.panel = [[FloatingControlPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, 320.0)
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
            weakSelf.searchField.stringValue = @"";
            [weakSelf layoutPanelAndRebuildGridWithWidth:width resetScroll:YES];
        } else {
            [weakSelf closePanel];
        }
    };

    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, 320.0)];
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
    self.panelRootView = root;
    self.panel.contentView = root;

    CGFloat pad = 14.0, innerW = width - pad * 2;
    CGFloat headerH = 50.0, refreshW = 48.0, filterW = 54.0;
    CGFloat toggleW = innerW - refreshW - filterW - 16.0;

    // 1. Toggle Pill
    GlassPillButton *togglePill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, toggleW, headerH) radius:24.0];
    togglePill.onClick = ^{
        weakSelf.isHidingEnabled = !weakSelf.isHidingEnabled;
        [weakSelf updateSpacerLength];
        [weakSelf layoutPanelAndRebuildGridWithWidth:width resetScroll:NO];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf refreshItemsAsyncWithFullProbe:NO completion:^{
                if (weakSelf.panel && weakSelf.panel.isVisible && !weakSelf.isDraggingAnyTile) {
                    [weakSelf layoutPanelAndRebuildGridWithWidth:width resetScroll:NO];
                }
            }];
        });
    };
    NSView *badge = [[NSView alloc] initWithFrame:NSMakeRect(9, 9, 32, 32)];
    badge.wantsLayer = YES;
    badge.layer.cornerRadius = 16.0;
    NSImageView *eye = [[NSImageView alloc] initWithFrame:NSMakeRect(7, 7, 18, 18)];
    [badge addSubview:eye];
    [togglePill addSubview:badge];

    NSTextField *tTitle = [NSTextField labelWithString:L(@"菜单栏收纳", @"Menu Bar")];
    tTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    tTitle.frame = NSMakeRect(48, 25, toggleW - 56, 17);
    [togglePill addSubview:tTitle];

    NSTextField *tSub = [NSTextField labelWithString:@""];
    tSub.font = [NSFont systemFontOfSize:10.5];
    tSub.textColor = [NSColor secondaryLabelColor];
    tSub.frame = NSMakeRect(48, 8, toggleW - 56, 15);
    [togglePill addSubview:tSub];

    self.togglePill = togglePill;
    self.toggleBadge = badge;
    self.toggleEyeIcon = eye;
    self.toggleTitleLabel = tTitle;
    self.toggleSubLabel = tSub;
    [root addSubview:togglePill];

    // 2. Filter Pill
    GlassPillButton *filterPill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, filterW, headerH) radius:24.0];
    filterPill.onClick = ^{
        weakSelf.showHiddenOnly = !weakSelf.showHiddenOnly;
        [weakSelf layoutPanelAndRebuildGridWithWidth:width resetScroll:YES];
    };
    NSImageView *fIcon = [[NSImageView alloc] initWithFrame:NSMakeRect((filterW - 18)/2, 22, 18, 18)];
    [filterPill addSubview:fIcon];
    NSTextField *fLabel = [NSTextField labelWithString:@""];
    fLabel.font = [NSFont systemFontOfSize:10 weight:NSFontWeightMedium];
    fLabel.textColor = [NSColor secondaryLabelColor];
    fLabel.alignment = NSTextAlignmentCenter;
    fLabel.frame = NSMakeRect(2, 6, filterW - 4, 14);
    [filterPill addSubview:fLabel];
    self.filterPill = filterPill;
    self.filterIcon = fIcon;
    self.filterLabel = fLabel;
    [root addSubview:filterPill];

    // 3. Refresh Pill
    GlassPillButton *refreshPill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, refreshW, headerH) radius:24.0];
    refreshPill.toolTip = L(@"刷新全部小图标", @"Refresh all icons");
    refreshPill.onClick = ^{ [weakSelf captureAllIconsWhileVisibleAndOpenPanel:YES]; };
    NSImageView *rIcon = [[NSImageView alloc] initWithFrame:NSMakeRect((refreshW - 18)/2, (headerH - 18)/2, 18, 18)];
    rIcon.image = [NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"];
    rIcon.contentTintColor = [NSColor labelColor];
    [refreshPill addSubview:rIcon];
    self.refreshPill = refreshPill;
    [root addSubview:refreshPill];

    // 4. Persistent Search Box & NSTextField (preserves focus & Chinese IME!)
    NSView *searchBox = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, innerW, 30.0)];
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
    searchField.bordered = NO;
    searchField.drawsBackground = NO;
    searchField.focusRingType = NSFocusRingTypeNone;
    searchField.font = [NSFont systemFontOfSize:12];
    searchField.placeholderString = L(@"搜索图标（回车触发）...", @"Search icons (Enter to open)...");
    searchField.delegate = self;
    [searchBox addSubview:searchField];
    self.searchBox = searchBox;
    self.searchField = searchField;
    [root addSubview:searchBox];

    // 5. Permission Banners (with persistent tint colors!)
    GlassPillButton *scBanner = [[GlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, innerW, 36.0) radius:16.0];
    scBanner.baseTintColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.24];
    scBanner.hoverTintColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.34];
    scBanner.borderTintColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.45];
    scBanner.onClick = ^{
        CGRequestScreenCaptureAccess();
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
        [weakSelf closePanel];
    };
    NSTextField *scText = [NSTextField labelWithString:L(@"📷 点此开启「录屏权限」以显示实时状态条", @"📷 Enable Screen Recording for live status bars")];
    scText.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    scText.frame = NSMakeRect(12, 9, innerW - 24, 18);
    [scBanner addSubview:scText];
    self.scBanner = scBanner;
    [root addSubview:scBanner];

    GlassPillButton *axBanner = [[GlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, innerW, 36.0) radius:16.0];
    axBanner.baseTintColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.24];
    axBanner.hoverTintColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.34];
    axBanner.borderTintColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.45];
    axBanner.onClick = ^{
        NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
        [weakSelf closePanel];
    };
    NSTextField *axText = [NSTextField labelWithString:L(@"⚠️ 点此开启「辅助功能」权限以识别和触发图标", @"⚠️ Enable Accessibility to identify and trigger icons")];
    axText.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    axText.frame = NSMakeRect(12, 9, innerW - 24, 18);
    [axBanner addSubview:axText];
    self.axBanner = axBanner;
    [root addSubview:axBanner];

    // 6. ScrollView with overlay auto-hiding scroller
    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, innerW, 120.0)];
    scrollView.drawsBackground = NO;
    scrollView.hasVerticalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.scrollerStyle = NSScrollerStyleOverlay;
    scrollView.borderType = NSNoBorder;
    FlippedView *docView = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, innerW, 120.0)];
    scrollView.documentView = docView;
    self.gridScrollView = scrollView;
    self.gridDocView = docView;
    [root addSubview:scrollView];

    // 7. Footer Pill
    CGFloat pillW = 112.0;
    GlassPillButton *managePill = [[GlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, pillW, 28.0) radius:14.0];
    __weak GlassPillButton *weakManage = managePill;
    managePill.onClick = ^{ [weakSelf showManageMenuFromView:weakManage]; };
    NSTextField *mLabel = [NSTextField labelWithString:L(@"编辑控制", @"Edit Controls")];
    mLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    mLabel.alignment = NSTextAlignmentCenter;
    mLabel.frame = NSMakeRect(0, 6, pillW, 16);
    [managePill addSubview:mLabel];
    self.managePill = managePill;
    [root addSubview:managePill];
}

- (void)clearGridTiles {
    // Explicitly break any callbacks before removing tiles so ARC reclaims immediately
    for (GlassPillButton *t in self.liveTiles) {
        [t clearCallbacks];
        [t removeFromSuperview];
    }
    for (NSView *sub in [self.gridDocView.subviews copy]) {
        if ([sub isKindOfClass:[GlassPillButton class]]) {
            [(GlassPillButton *)sub clearCallbacks];
        }
        [sub removeFromSuperview];
    }
    [self.liveItems removeAllObjects];
    [self.liveTiles removeAllObjects];
    [self.liveRects removeAllObjects];
}

- (void)reflowLiveTilesExcluding:(nullable GlassPillButton *)draggedTile {
    NSInteger cCol = 0, cRow = 0;
    [self.liveRects removeAllObjects];
    for (MenuBarItemModel *m in self.liveItems) {
        NSInteger sp = (m.frame.size.width > 58.0) ? 2 : 1;
        if (cCol + sp > self.gridCols) { cCol = 0; cRow++; }
        CGFloat tx = cCol * (self.gridTileW + self.gridTileGap);
        CGFloat ty = self.gridInsetY + cRow * (self.gridTileH + self.gridTileGap);
        CGFloat tw = (sp == 2) ? (self.gridTileW * 2.0 + self.gridTileGap) : self.gridTileW;
        [self.liveRects addObject:[NSValue valueWithRect:NSMakeRect(tx, ty, tw, self.gridTileH)]];
        cCol += sp;
        if (cCol >= self.gridCols) { cCol = 0; cRow++; }
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.16;
        ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        for (NSUInteger idx = 0; idx < self.liveTiles.count; idx++) {
            GlassPillButton *t = self.liveTiles[idx];
            if (t == draggedTile) continue;
            t.animator.frame = [self.liveRects[idx] rectValue];
        }
    } completionHandler:nil];
}

- (void)layoutPanelAndRebuildGridWithWidth:(CGFloat)width resetScroll:(BOOL)resetScroll {
    [self ensurePanelShellWithWidth:width];

    CGFloat pad = 14.0, innerW = width - pad * 2;
    BOOL hasAX = AXIsProcessTrusted();
    BOOL hasScreenCap = CGPreflightScreenCaptureAccess();

    // Save previous scroll position if preserving
    NSPoint prevScroll = self.gridScrollView.contentView.bounds.origin;

    // Update header state in-place
    self.toggleBadge.layer.backgroundColor = self.isHidingEnabled ? [NSColor controlAccentColor].CGColor : [[NSColor labelColor] colorWithAlphaComponent:0.14].CGColor;
    self.toggleEyeIcon.image = [NSImage imageWithSystemSymbolName:(self.isHidingEnabled ? @"eye.slash.fill" : @"eye.fill") accessibilityDescription:nil];
    self.toggleEyeIcon.contentTintColor = self.isHidingEnabled ? [NSColor whiteColor] : [NSColor labelColor];
    self.toggleSubLabel.stringValue = self.isHidingEnabled ? L(@"已自动隐藏 · ⌥M", @"Auto-Hidden · ⌥M") : L(@"全部展开 · ⌥M", @"Expanded · ⌥M");

    self.filterPill.isActive = self.showHiddenOnly;
    self.filterIcon.image = [NSImage imageWithSystemSymbolName:(self.showHiddenOnly ? @"line.3.horizontal.decrease.circle.fill" : @"square.grid.2x2") accessibilityDescription:nil];
    self.filterIcon.contentTintColor = self.showHiddenOnly ? [NSColor controlAccentColor] : [NSColor labelColor];
    self.filterLabel.stringValue = self.showHiddenOnly ? L(@"仅隐藏", @"Hidden") : L(@"全部", @"All");

    // Filter items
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

    // Grid metrics
    CGFloat headerH = 50.0, searchH = 30.0;
    CGFloat permCount = (hasAX ? 0 : 1) + (hasScreenCap ? 0 : 1);
    CGFloat permAreaH = permCount > 0 ? (permCount * 36.0 + (permCount - 1) * 8.0 + 10.0) : 0.0;

    self.gridCols = 4;
    self.gridTileGap = 10.0;
    self.gridInsetY = 4.0;
    self.gridTileW = (innerW - self.gridTileGap * (self.gridCols - 1)) / self.gridCols;
    self.gridTileH = 54.0;

    [self clearGridTiles];

    NSInteger curCol = 0, curRow = 0;
    for (MenuBarItemModel *item in displayItems) {
        NSInteger span = (item.frame.size.width > 58.0) ? 2 : 1;
        if (curCol + span > self.gridCols) { curCol = 0; curRow++; }
        CGFloat tx = curCol * (self.gridTileW + self.gridTileGap);
        CGFloat ty = self.gridInsetY + curRow * (self.gridTileH + self.gridTileGap);
        CGFloat tw = (span == 2) ? (self.gridTileW * 2.0 + self.gridTileGap) : self.gridTileW;
        [self.liveRects addObject:[NSValue valueWithRect:NSMakeRect(tx, ty, tw, self.gridTileH)]];
        [self.liveItems addObject:item];
        curCol += span;
        if (curCol >= self.gridCols) { curCol = 0; curRow++; }
    }
    NSInteger totalRows = (displayItems.count == 0) ? 0 : (curCol > 0 ? curRow + 1 : curRow);
    CGFloat gridContentH = totalRows > 0 ? (self.gridInsetY * 2 + totalRows * self.gridTileH + (totalRows - 1) * self.gridTileGap) : 80.0;
    CGFloat scrollH = MIN(gridContentH, 328.0);
    CGFloat footerH = 30.0;
    CGFloat totalH = pad + headerH + 10.0 + searchH + 10.0 + permAreaH + scrollH + 12.0 + footerH + pad;

    // Position persistent shell elements top-down (keeps top edge pinned!)
    NSRect prevFrame = self.panel.frame;
    CGFloat topY = NSMaxY(prevFrame);
    NSRect targetFrame = self.panel.isVisible ? NSMakeRect(prevFrame.origin.x, topY - totalH, width, totalH) : NSMakeRect(prevFrame.origin.x, prevFrame.origin.y, width, totalH);
    self.panelRootView.frame = NSMakeRect(0, 0, width, totalH);
    if (!NSEqualSizes(prevFrame.size, targetFrame.size)) {
        if (self.panel.isVisible) {
            [self.panel setFrame:targetFrame display:YES];
        } else {
            [self.panel setContentSize:NSMakeSize(width, totalH)];
        }
    }

    CGFloat y = totalH - pad;
    y -= headerH;
    CGFloat toggleW = self.togglePill.frame.size.width;
    CGFloat filterW = self.filterPill.frame.size.width;
    self.togglePill.frame = NSMakeRect(pad, y, toggleW, headerH);
    self.filterPill.frame = NSMakeRect(pad + toggleW + 8, y, filterW, headerH);
    self.refreshPill.frame = NSMakeRect(pad + toggleW + 8 + filterW + 8, y, self.refreshPill.frame.size.width, headerH);

    y -= (10.0 + searchH);
    self.searchBox.frame = NSMakeRect(pad, y, innerW, searchH);

    self.scBanner.hidden = hasScreenCap;
    if (!hasScreenCap) {
        y -= (10.0 + 36.0);
        self.scBanner.frame = NSMakeRect(pad, y, innerW, 36.0);
    }

    self.axBanner.hidden = hasAX;
    if (!hasAX) {
        y -= ((hasScreenCap ? 10.0 : 8.0) + 36.0);
        self.axBanner.frame = NSMakeRect(pad, y, innerW, 36.0);
    }

    y -= (10.0 + scrollH);
    self.gridScrollView.frame = NSMakeRect(pad, y, innerW, scrollH);
    self.gridDocView.frame = NSMakeRect(0, 0, innerW, gridContentH);

    y -= (12.0 + footerH);
    CGFloat pillW = self.managePill.frame.size.width;
    self.managePill.frame = NSMakeRect((width - pillW) / 2.0, y + 1, pillW, 28.0);

    // Populate tiles without retain cycles (all live arrays live on weakSelf)
    __weak typeof(self) weakSelf = self;
    if (displayItems.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:L(@"未找到匹配的菜单栏图标", @"No matching menu bar icons")];
        empty.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        empty.textColor = [NSColor secondaryLabelColor];
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(0, 28, innerW, 24);
        [self.gridDocView addSubview:empty];
    } else {
        for (NSUInteger i = 0; i < displayItems.count; i++) {
            MenuBarItemModel *item = displayItems[i];
            NSRect tileFrame = [self.liveRects[i] rectValue];

            GlassPillButton *tile = [[GlassPillButton alloc] initWithFrame:tileFrame radius:20.0];
            tile.isDraggable = YES;
            tile.toolTip = [NSString stringWithFormat:@"%@ (%@)", item.displayName, L(@"左键打开 / 拖动排序 / 右键更多", @"Click / Drag / Right-click")];
            tile.onClick = ^{
                [weakSelf triggerItem:item rightClick:NO];
            };
            __weak GlassPillButton *weakTile = tile;
            tile.onRightClick = ^(NSEvent *event) {
                [weakSelf showContextMenuForItem:item inView:weakTile event:event];
            };
            tile.onDragMoved = ^(NSPoint centerPt) {
                AppDelegate *strongSelf = weakSelf;
                GlassPillButton *strongTile = weakTile;
                if (!strongSelf || !strongTile) return;
                strongSelf.isDraggingAnyTile = YES;
                NSUInteger curIdx = [strongSelf.liveTiles indexOfObject:strongTile];
                if (curIdx == NSNotFound) return;
                NSUInteger targetIdx = curIdx;
                CGFloat bestDist = CGFLOAT_MAX;
                for (NSUInteger j = 0; j < strongSelf.liveRects.count; j++) {
                    NSRect r = [strongSelf.liveRects[j] rectValue];
                    CGFloat d = hypot(centerPt.x - NSMidX(r), centerPt.y - NSMidY(r));
                    if (d < bestDist) { bestDist = d; targetIdx = j; }
                }
                if (targetIdx != curIdx) {
                    MenuBarItemModel *movedModel = strongSelf.liveItems[curIdx];
                    [strongSelf.liveItems removeObjectAtIndex:curIdx];
                    [strongSelf.liveItems insertObject:movedModel atIndex:targetIdx];
                    [strongSelf.liveTiles removeObjectAtIndex:curIdx];
                    [strongSelf.liveTiles insertObject:strongTile atIndex:targetIdx];
                    [strongSelf reflowLiveTilesExcluding:strongTile];
                }
            };
            tile.onDragEnded = ^{
                AppDelegate *strongSelf = weakSelf;
                GlassPillButton *strongTile = weakTile;
                if (!strongSelf) return;
                strongSelf.isDraggingAnyTile = NO;
                NSUInteger finalIdx = strongTile ? [strongSelf.liveTiles indexOfObject:strongTile] : NSNotFound;
                [strongSelf commitLiveOrderDraggedItem:item finalIndex:finalIdx];
            };

            if (!item.isLiveCaptured && tileFrame.size.width > self.gridTileW + 10.0) {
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

            [self.liveTiles addObject:tile];
            [self.gridDocView addSubview:tile];
        }
    }

    // Restore scroll offset (or reset to top when requested)
    CGFloat maxScrollY = MAX(0.0, gridContentH - scrollH);
    NSPoint targetScroll = resetScroll ? NSZeroPoint : NSMakePoint(0, MIN(prevScroll.y, maxScrollY));
    [self.gridScrollView.contentView scrollToPoint:targetScroll];
    [self.gridScrollView reflectScrolledClipView:self.gridScrollView.contentView];
}

- (void)togglePanel {
    if (self.panel && self.panel.isVisible) {
        [self closePanel];
    } else {
        self.searchQuery = @"";
        if (self.searchField) self.searchField.stringValue = @"";
        [self openPanel];
    }
}

- (void)closePanel {
    if (self.globalClickMonitor) { [NSEvent removeMonitor:self.globalClickMonitor]; self.globalClickMonitor = nil; }
    self.isDraggingAnyTile = NO;
    if (!self.panel || !self.panel.isVisible) return;
    NSUInteger token = ++self.panelAnimToken;
    __weak typeof(self) weakSelf = self;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.11;
        weakSelf.panel.animator.alphaValue = 0.0;
    } completionHandler:^{
        AppDelegate *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.panelAnimToken != token) return; // Cancelled by rapid reopen!
        [strongSelf.panel orderOut:nil];
        strongSelf.panel.alphaValue = 1.0;
        [strongSelf clearGridTiles];
    }];
}

- (void)openPanel {
    // 1. Open IMMEDIATELY in <5ms from cached items (zero main-thread AX / CGWindow blocking!)
    self.panelAnimToken++;
    BOOL wasVisible = (self.panel && self.panel.isVisible);
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:!wasVisible];
    if (!wasVisible) {
        [self positionPanel];
        self.panel.alphaValue = 0.0;
        [self.panel makeKeyAndOrderFront:nil];
        __weak typeof(self) weakSelf = self;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.13;
            weakSelf.panel.animator.alphaValue = 1.0;
        } completionHandler:nil];
    } else {
        self.panel.alphaValue = 1.0;
        [self.panel makeKeyAndOrderFront:nil];
    }

    if (self.globalClickMonitor) [NSEvent removeMonitor:self.globalClickMonitor];
    __weak typeof(self) weakSelf = self;
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent * __unused event) {
        [weakSelf closePanel];
    }];

    // 2. Refresh in background & seamlessly update ONLY if anything actually changed
    NSArray<MenuBarItemModel *> *previousItems = [self.items copy];
    [self refreshItemsAsyncWithFullProbe:(self.items.count == 0) completion:^{
        AppDelegate *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.panel || !strongSelf.panel.isVisible || strongSelf.isDraggingAnyTile) return;
        if ([strongSelf itemsList:strongSelf.items differsFrom:previousItems]) {
            [strongSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }
        NSMutableArray<MenuBarItemModel *> *missingOnScreen = [NSMutableArray array];
        for (MenuBarItemModel *m in [strongSelf itemsNeedingLiveCaptureFrom:strongSelf.items]) {
            if (!strongSelf.iconCache[m.stableKey] && m.isOnScreen) [missingOnScreen addObject:m];
        }
        if (missingOnScreen.count > 0) {
            [strongSelf captureIconsWithScreenCaptureKitForItems:missingOnScreen completion:^{
                AppDelegate *s2 = weakSelf;
                if (!s2 || !s2.panel || !s2.panel.isVisible || s2.isDraggingAnyTile) return;
                for (MenuBarItemModel *m in s2.items) {
                    if (!m.isLiveCaptured) {
                        NSImage *cached = s2.iconCache[m.stableKey];
                        BOOL keepColorful = (s2.preferColorfulAppIcons && m.hasRealAppIcon && m.frame.size.width <= 58.0);
                        if (cached && !keepColorful) {
                            m.iconImage = cached;
                            m.isLiveCaptured = YES;
                        }
                    }
                }
                [s2 layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
            }];
        }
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

// MARK: - Search Delegate (Preserves focus & Chinese IME composition!)
- (void)controlTextDidChange:(NSNotification *)obj {
    NSTextField *tf = obj.object;
    NSTextView *editor = (NSTextView *)[tf currentEditor];
    if (editor && [editor hasMarkedText]) {
        return; // Wait until Chinese/Japanese IME commits the composed text
    }
    self.searchQuery = tf.stringValue ?: @"";
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:YES];
}

- (BOOL)control:(NSControl * __unused)control textView:(NSTextView * __unused)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(insertNewline:)) {
        if (self.filteredItems.count > 0) [self triggerItem:self.filteredItems.firstObject rightClick:NO];
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        if (self.searchQuery.length > 0) {
            self.searchQuery = @"";
            self.searchField.stringValue = @"";
            [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:YES];
        } else {
            [self closePanel];
        }
        return YES;
    }
    return NO;
}

- (void)commitLiveOrderDraggedItem:(MenuBarItemModel *)draggedItem finalIndex:(NSUInteger)finalIdx {
    // Sync pinnedKeys if the user dragged into or out of the pinned prefix
    BOOL changedPin = NO;
    if (finalIdx != NSNotFound && self.liveItems.count > 1) {
        BOOL neighborPinned = NO;
        if (finalIdx > 0 && self.liveItems[finalIdx - 1].isPinned) {
            neighborPinned = YES;
        }
        if (finalIdx + 1 < self.liveItems.count && self.liveItems[finalIdx + 1].isPinned) {
            neighborPinned = YES;
        }
        // Only change pinned state when clearly moving across the pinned boundary
        if (finalIdx == 0 && self.liveItems.count > 1 && self.liveItems[1].isPinned && !draggedItem.isPinned) {
            neighborPinned = YES;
        }
        if (finalIdx + 1 < self.liveItems.count && !self.liveItems[finalIdx + 1].isPinned &&
            (finalIdx == 0 || !self.liveItems[finalIdx - 1].isPinned) && draggedItem.isPinned) {
            neighborPinned = NO;
        }

        if (neighborPinned && !draggedItem.isPinned) {
            draggedItem.isPinned = YES;
            [self.pinnedKeys addObject:draggedItem.stableKey];
            changedPin = YES;
        } else if (!neighborPinned && draggedItem.isPinned) {
            draggedItem.isPinned = NO;
            [self.pinnedKeys removeObject:draggedItem.stableKey];
            changedPin = YES;
        }
        if (changedPin) {
            [[NSUserDefaults standardUserDefaults] setObject:self.pinnedKeys.allObjects forKey:kPinnedItemsKey];
        }
    }

    NSMutableArray<NSString *> *order = [NSMutableArray arrayWithCapacity:self.liveItems.count];
    for (MenuBarItemModel *m in self.liveItems) [order addObject:m.stableKey];
    for (NSString *k in self.customOrder) {
        if (![order containsObject:k]) [order addObject:k];
    }
    self.customOrder = order;
    [[NSUserDefaults standardUserDefaults] setObject:self.customOrder forKey:kCustomOrderKey];

    if (changedPin) {
        NSMutableArray<MenuBarItemModel *> *sorted = [self.items mutableCopy];
        [self sortItemsArray:sorted];
        self.items = sorted;
        [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
    } else if (finalIdx != NSNotFound && finalIdx < self.liveTiles.count && finalIdx < self.liveRects.count) {
        GlassPillButton *tile = self.liveTiles[finalIdx];
        NSRect dest = [self.liveRects[finalIdx] rectValue];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.14;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            tile.animator.frame = dest;
        } completionHandler:nil];
    }
}

// MARK: - Context & Manage Menus
- (void)showContextMenuForItem:(MenuBarItemModel *)item inView:(NSView *)view event:(NSEvent *)event {
    if (!view) return;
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
    if ([self.pinnedKeys containsObject:item.stableKey]) {
        [self.pinnedKeys removeObject:item.stableKey];
        item.isPinned = NO;
    } else {
        [self.pinnedKeys addObject:item.stableKey];
        item.isPinned = YES;
    }
    [[NSUserDefaults standardUserDefaults] setObject:self.pinnedKeys.allObjects forKey:kPinnedItemsKey];
    NSMutableArray<MenuBarItemModel *> *sorted = [self.items mutableCopy];
    [self sortItemsArray:sorted];
    self.items = sorted;
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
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
    NSMutableArray<MenuBarItemModel *> *filtered = [self.items mutableCopy];
    [filtered removeObject:item];
    self.items = filtered;
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
}

- (void)showManageMenuFromView:(NSView *)view {
    if (!view) return;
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
    NSMutableArray<MenuBarItemModel *> *sorted = [self.items mutableCopy];
    [self sortItemsArray:sorted];
    self.items = sorted;
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:YES];
}

- (void)restoreIgnoredItems {
    [self.ignoredKeys removeAllObjects];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kIgnoredItemsKey];
    __weak typeof(self) weakSelf = self;
    [self refreshItemsAsyncWithFullProbe:NO completion:^{
        [weakSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
    }];
}

- (void)checkForUpdates {
    [self closePanel];
    NSString *currentVer = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: kFallbackVersion;
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/Answer-version/MenuCenter/releases/latest"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"MenuCenter-Updater" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 10.0;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSApp activate];
            NSAlert *alert = [[NSAlert alloc] init];
            NSInteger statusCode = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;

            if (error || !data) {
                alert.messageText = L(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = L(@"无法连接到 GitHub，请稍后重试。", @"Could not connect to GitHub. Please try again later.");
                [alert addButtonWithTitle:L(@"好", @"OK")];
                [alert runModal];
                return;
            }
            if (statusCode != 200) {
                alert.messageText = L(@"检查更新失败", @"Update Check Failed");
                if (statusCode == 403 || statusCode == 429) {
                    alert.informativeText = L(@"GitHub API 请求频率受限，请稍后再试。", @"GitHub API rate limit reached. Please try again later.");
                } else {
                    alert.informativeText = [NSString stringWithFormat:L(@"服务器返回异常状态码（HTTP %ld）。", @"Unexpected server response (HTTP %ld)."), (long)statusCode];
                }
                [alert addButtonWithTitle:L(@"好", @"OK")];
                [alert runModal];
                return;
            }

            NSError *jsonErr = nil;
            id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
            if (jsonErr || ![parsed isKindOfClass:[NSDictionary class]]) {
                alert.messageText = L(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = L(@"解析版本信息失败，请稍后重试。", @"Failed to parse release metadata.");
                [alert addButtonWithTitle:L(@"好", @"OK")];
                [alert runModal];
                return;
            }

            NSDictionary *json = (NSDictionary *)parsed;
            NSString *tagName = json[@"tag_name"];
            NSString *htmlURL = json[@"html_url"] ?: @"https://github.com/Answer-version/MenuCenter/releases";
            if (![tagName isKindOfClass:[NSString class]] || tagName.length == 0) {
                alert.messageText = L(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = L(@"未获取到有效的最新版本信息。", @"No valid release tag returned.");
                [alert addButtonWithTitle:L(@"好", @"OK")];
                [alert runModal];
                return;
            }

            NSString *latestVer = [tagName hasPrefix:@"v"] ? [tagName substringFromIndex:1] : tagName;
            if ([latestVer compare:currentVer options:NSNumericSearch] == NSOrderedDescending) {
                NSString *body = [json[@"body"] isKindOfClass:[NSString class]] ? json[@"body"] : @"";
                if (body.length > 360) {
                    body = [[body substringToIndex:360] stringByAppendingString:@"…"];
                }
                alert.messageText = [NSString stringWithFormat:L(@"发现新版本 v%@", @"New Version Available: v%@"), latestVer];
                if (body.length > 0) {
                    alert.informativeText = [NSString stringWithFormat:L(@"当前版本：v%@\n最新版本：v%@\n\n%@\n\n是否前往 GitHub Releases 下载更新？", @"Current: v%@\nLatest: v%@\n\n%@\n\nOpen GitHub Releases to download?"), currentVer, latestVer, body];
                } else {
                    alert.informativeText = [NSString stringWithFormat:L(@"当前版本：v%@\n最新版本：v%@\n\n是否前往 GitHub Releases 下载更新？", @"Current: v%@\nLatest: v%@\n\nOpen GitHub Releases to download?"), currentVer, latestVer];
                }
                [alert addButtonWithTitle:L(@"前往下载", @"Download")];
                [alert addButtonWithTitle:L(@"稍后", @"Later")];
                if ([alert runModal] == NSAlertFirstButtonReturn) {
                    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:htmlURL]];
                }
            } else {
                alert.messageText = L(@"已是最新版本", @"You're Up to Date");
                alert.informativeText = [NSString stringWithFormat:L(@"当前版本 v%@ 已是最新版本。", @"MenuCenter v%@ is currently the newest version."), currentVer];
                [alert addButtonWithTitle:L(@"好", @"OK")];
                [alert runModal];
            }
        });
    }] resume];
}

- (void)quitApp { [NSApp terminate:nil]; }

// MARK: - Trigger Engine (No unsolicited AX prompt; smart rehide menu detection; cursor restore)
- (BOOL)activateOwningApp:(MenuBarItemModel *)item {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:item.ownerPID];
    if (app && ![app.bundleIdentifier isEqualToString:@"com.apple.controlcenter"]) {
        if (app.bundleURL) {
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            cfg.activates = YES;
            [[NSWorkspace sharedWorkspace] openApplicationAtURL:app.bundleURL configuration:cfg completionHandler:nil];
        }
        return [app activateWithOptions:0];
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
    [self closePanel];
    [self cancelPendingRehide];
    self.activeRehideTargetPID = item.ownerPID;

    // Silent permission check only — never spam OS prompt dialogs on click!
    BOOL hasAX = AXIsProcessTrusted();

    if (item.isOnScreen && item.frame.origin.x >= 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            [self performClickAtRect:item.frame rightClick:isRight restoreCursor:YES];
        });
        return;
    }

    BOOL wasHiding = self.isHidingEnabled;
    if (wasHiding) {
        self.isHidingEnabled = NO;
        [self updateSpacerLength];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf refreshItemsAsyncWithFullProbe:NO completion:^{
            AppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;
            MenuBarItemModel *target = item;
            for (MenuBarItemModel *m in strongSelf.items) {
                if ([m.stableKey isEqualToString:item.stableKey] || (item.windowID > 0 && m.windowID == item.windowID)) {
                    target = m;
                    break;
                }
            }

            if (target.isOnScreen && target.frame.origin.x >= 0) {
                CGRect clickRect = target.frame;
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                    [strongSelf performClickAtRect:clickRect rightClick:isRight restoreCursor:YES];
                });
                if (wasHiding) [strongSelf scheduleSmartRehide];
            } else {
                BOOL axSucceeded = NO;
                if (hasAX && target.axElement) {
                    AXUIElementRef el = (__bridge AXUIElementRef)target.axElement;
                    AXUIElementSetMessagingTimeout(el, 0.20f);
                    CFStringRef action = isRight ? kAXShowMenuAction : kAXPressAction;
                    AXError err = AXUIElementPerformAction(el, action);
                    if (err != kAXErrorSuccess && isRight) {
                        err = AXUIElementPerformAction(el, kAXPressAction);
                    }
                    axSucceeded = (err == kAXErrorSuccess);
                }
                if (!axSucceeded) {
                    [strongSelf activateOwningApp:target];
                }
                if (wasHiding) [strongSelf scheduleSmartRehide];
            }
        }];
    });
}

- (void)moveItem:(MenuBarItemModel *)item toOutsideMenuBar:(BOOL)showOutside {
    [self closePanel];
    [self cancelPendingRehide];

    if (!AXIsProcessTrusted()) {
        [self openPanel];
        return;
    }

    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) self.spacerItem.length = 18.0;

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf refreshItemsAsyncWithFullProbe:NO completion:^{
            AppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;
            CGRect fromRect = item.frame;
            for (MenuBarItemModel *m in strongSelf.items) {
                if ([m.stableKey isEqualToString:item.stableKey] || (item.windowID > 0 && m.windowID == item.windowID)) {
                    fromRect = m.frame; break;
                }
            }
            NSWindow *spacerWin = strongSelf.spacerItem.button.window;
            NSWindow *triggerWin = strongSelf.triggerItem.button.window;
            if (spacerWin && triggerWin) {
                NSRect spacerFrame = spacerWin.frame;
                NSRect triggerFrame = triggerWin.frame;
                CGFloat primaryH = [NSScreen screens].firstObject.frame.size.height;
                CGFloat spacerMidY = primaryH - NSMidY(spacerFrame);
                CGFloat targetX = showOutside ? (NSMinX(triggerFrame) - 2.0) : (NSMinX(spacerFrame) - 28.0);
                CGPoint fromPt = CGPointMake(CGRectGetMidX(fromRect), CGRectGetMidY(fromRect));
                CGPoint toPt = CGPointMake(targetX, spacerMidY);

                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                    [strongSelf performCommandDragFrom:fromPt to:toPt];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        if (restoreHiding) strongSelf.spacerItem.length = [strongSelf computedHideSpacerLength];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            [strongSelf openPanel];
                        });
                    });
                });
                return;
            }
            if (restoreHiding) strongSelf.spacerItem.length = [strongSelf computedHideSpacerLength];
        }];
    });
}

- (void)performCommandDragFrom:(CGPoint)fromPt to:(CGPoint)toPt {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) return;
    CGEventRef origEvt = CGEventCreate(source);
    CGPoint originalPos = origEvt ? CGEventGetLocation(origEvt) : fromPt;
    if (origEvt) CFRelease(origEvt);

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
    CGEventPost(kCGHIDEventTap, cmdUp); CFRelease(cmdUp); usleep(20000);

    // Restore user cursor cleanly after synthetic drag
    CGEventRef restoreMove = CGEventCreateMouseEvent(source, kCGEventMouseMoved, originalPos, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, restoreMove); CFRelease(restoreMove);
    CFRelease(source);
}

- (BOOL)isPointInsideAnyPopupOrMenuWindow:(CGPoint)quartzPoint {
    CFArrayRef winList = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    if (!winList) return NO;
    NSArray *windows = (__bridge_transfer NSArray *)winList;
    pid_t myPID = [[NSProcessInfo processInfo] processIdentifier];
    for (NSDictionary *info in windows) {
        pid_t wPID = [info[(id)kCGWindowOwnerPID] intValue];
        if (wPID == myPID) continue;
        NSInteger layer = [info[(id)kCGWindowLayer] integerValue];
        // Pop-up menus, NSMenu (101), status bar popovers (25..101)
        if (layer < 25 || layer > 102) continue;
        CGRect r = CGRectZero;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], &r)) continue;
        if (r.size.height <= 48.0) continue; // Ignore menu bar icons themselves
        if (CGRectContainsPoint(r, quartzPoint)) {
            if (self.activeRehideTargetPID == 0 || wPID == self.activeRehideTargetPID || layer >= 100) {
                return YES;
            }
        }
    }
    return NO;
}

- (void)cancelPendingRehide {
    if (self.autoRehideFallback) { dispatch_block_cancel(self.autoRehideFallback); self.autoRehideFallback = nil; }
    if (self.rehideClickMonitor) { [NSEvent removeMonitor:self.rehideClickMonitor]; self.rehideClickMonitor = nil; }
}

- (void)scheduleSmartRehide {
    [self cancelPendingRehide];
    __weak typeof(self) weakSelf = self;
    self.rehideClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent * __unused event) {
        NSPoint loc = [NSEvent mouseLocation];
        NSScreen *scr = [weakSelf activeMenuBarScreen];
        CGFloat topY = scr ? NSMaxY(scr.frame) : 900.0;
        if (loc.y >= topY - 40.0) return;

        // Do not collapse the menu bar while user is actively interacting inside an open dropdown menu/popover
        CGFloat primaryH = [NSScreen screens].firstObject.frame.size.height;
        CGPoint quartzPt = CGPointMake(loc.x, primaryH - loc.y);
        if ([weakSelf isPointInsideAnyPopupOrMenuWindow:quartzPt]) {
            return;
        }

        [weakSelf cancelPendingRehide];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            weakSelf.isHidingEnabled = YES;
            [weakSelf updateSpacerLength];
        });
    }];
    dispatch_block_t fallback = dispatch_block_create(0, ^{
        [weakSelf cancelPendingRehide];
        weakSelf.isHidingEnabled = YES;
        [weakSelf updateSpacerLength];
    });
    self.autoRehideFallback = fallback;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), fallback);
}

- (void)performClickAtRect:(CGRect)rect rightClick:(BOOL)isRight restoreCursor:(BOOL)restoreCursor {
    CGPoint pt = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) return;

    CGPoint originalPos = pt;
    if (restoreCursor) {
        CGEventRef origEvt = CGEventCreate(source);
        if (origEvt) {
            originalPos = CGEventGetLocation(origEvt);
            CFRelease(origEvt);
        }
    }

    CGEventType downType = isRight ? kCGEventRightMouseDown : kCGEventLeftMouseDown;
    CGEventType upType = isRight ? kCGEventRightMouseUp : kCGEventLeftMouseUp;
    CGMouseButton btn = isRight ? kCGMouseButtonRight : kCGMouseButtonLeft;
    CGEventRef move = CGEventCreateMouseEvent(source, kCGEventMouseMoved, pt, btn);
    CGEventRef down = CGEventCreateMouseEvent(source, downType, pt, btn);
    CGEventRef up = CGEventCreateMouseEvent(source, upType, pt, btn);
    CGEventPost(kCGHIDEventTap, move); usleep(20000);
    CGEventPost(kCGHIDEventTap, down); usleep(30000);
    CGEventPost(kCGHIDEventTap, up);
    CFRelease(move); CFRelease(down); CFRelease(up);

    if (restoreCursor) {
        usleep(40000);
        CGEventRef restore = CGEventCreateMouseEvent(source, kCGEventMouseMoved, originalPos, kCGMouseButtonLeft);
        CGEventPost(kCGHIDEventTap, restore);
        CFRelease(restore);
    }
    CFRelease(source);
}

@end

int main(int __unused argc, const char * __unused argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
