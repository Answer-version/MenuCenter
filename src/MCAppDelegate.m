#import "MCAppDelegate.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <ServiceManagement/ServiceManagement.h>
#import "MCCommon.h"
#import "MCModels.h"
#import "MCPreferences.h"
#import "MCIconService.h"
#import "MCScanner.h"
#import "MCTriggerEngine.h"
#import "MCUpdater.h"
#import "MCViews.h"
#import "MCSettingsPanels.h"

static OSStatus MCHotKeyHandler(EventHandlerCallRef __unused nextHandler, EventRef __unused theEvent, void *userData) {
    MCAppDelegate *delegate = (__bridge MCAppDelegate *)userData;
    dispatch_async(dispatch_get_main_queue(), ^{ [delegate togglePanel]; });
    return noErr;
}

@interface MCAppDelegate ()
@property (nonatomic, strong) MCPreferences *preferences;
@property (nonatomic, strong) MCIconService *iconService;
@property (nonatomic, strong) MCScanner *scanner;
@property (nonatomic, strong) MCTriggerEngine *triggerEngine;

@property (nonatomic, strong) NSStatusItem *triggerItem;
@property (nonatomic, strong) NSStatusItem *spacerItem;
@property (nonatomic, strong) MCFloatingControlPanel *panel;

@property (nonatomic, strong, nullable) NSVisualEffectView *panelRootView;
@property (nonatomic, strong, nullable) MCGlassPillButton *togglePill;
@property (nonatomic, strong, nullable) NSView *toggleBadge;
@property (nonatomic, strong, nullable) NSImageView *toggleEyeIcon;
@property (nonatomic, strong, nullable) NSTextField *toggleTitleLabel;
@property (nonatomic, strong, nullable) NSTextField *toggleSubLabel;
@property (nonatomic, strong, nullable) MCGlassPillButton *filterPill;
@property (nonatomic, strong, nullable) NSImageView *filterIcon;
@property (nonatomic, strong, nullable) NSTextField *filterLabel;
@property (nonatomic, strong, nullable) MCGlassPillButton *refreshPill;
@property (nonatomic, strong, nullable) NSView *searchBox;
@property (nonatomic, strong, nullable) NSTextField *searchField;
@property (nonatomic, strong, nullable) MCGlassPillButton *scBanner;
@property (nonatomic, strong, nullable) MCGlassPillButton *axBanner;
@property (nonatomic, strong, nullable) NSScrollView *gridScrollView;
@property (nonatomic, strong, nullable) MCFlippedView *gridDocView;
@property (nonatomic, strong, nullable) MCGlassPillButton *managePill;

@property (nonatomic, strong) NSMutableArray<MCMenuBarItem *> *liveItems;
@property (nonatomic, strong) NSMutableArray<MCGlassPillButton *> *liveTiles;
@property (nonatomic, strong) NSMutableArray<NSValue *> *liveRects;
@property (nonatomic, assign) NSInteger gridCols;
@property (nonatomic, assign) CGFloat gridTileW;
@property (nonatomic, assign) CGFloat gridTileH;
@property (nonatomic, assign) CGFloat gridTileGap;
@property (nonatomic, assign) CGFloat gridInsetY;

@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, assign) BOOL isHidingEnabled;
@property (nonatomic, assign) BOOL showHiddenOnly;
@property (nonatomic, assign) NSUInteger panelAnimToken;
@property (nonatomic, assign) BOOL isDraggingAnyTile;
@property (nonatomic, assign) BOOL isCapturingIcons;
@property (nonatomic, assign) BOOL isMovingItem;
@property (nonatomic, assign) BOOL hotKeyRegistered;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, strong) NSArray<MCMenuBarItem *> *items;
@property (nonatomic, strong) NSArray<MCMenuBarItem *> *filteredItems;
@property (nonatomic, assign) EventHotKeyRef hotKeyRef;
@property (nonatomic, assign) EventHandlerRef hotKeyHandlerRef;
@end

@implementation MCAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification * __unused)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.isHidingEnabled = YES;
    self.showHiddenOnly = NO;
    self.selectedIndex = -1;
    self.searchQuery = @"";
    self.items = @[];
    self.liveItems = [NSMutableArray array];
    self.liveTiles = [NSMutableArray array];
    self.liveRects = [NSMutableArray array];

    self.preferences = [[MCPreferences alloc] init];
    [self.preferences loadAndMigrate];

    self.iconService = [[MCIconService alloc] init];
    self.scanner = [[MCScanner alloc] initWithPreferences:self.preferences iconService:self.iconService];
    self.triggerEngine = [[MCTriggerEngine alloc] init];
    __weak typeof(self) weakSelf = self;
    self.scanner.activeScreenProvider = ^NSScreen * _Nullable {
        return [weakSelf activeMenuBarScreen];
    };
    self.triggerEngine.activeScreenProvider = ^NSScreen * _Nullable {
        return [weakSelf activeMenuBarScreen];
    };
    self.triggerEngine.onRequestRehide = ^{
        weakSelf.isHidingEnabled = YES;
        [weakSelf updateSpacerLength];
    };

    [self registerGlobalHotKey];
    [self setupTriggerItem];
    [self setupSpacerItem];

    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(themeDidChange:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(appDidLaunch:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(appDidTerminate:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenParametersDidChange:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(systemDidWakeOrUnlock:) name:NSWorkspaceDidWakeNotification object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(systemDidWakeOrUnlock:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];

    [self.scanner scanAsyncOnScreen:[self activeMenuBarScreen] forceFullProbe:YES completion:^(NSArray<MCMenuBarItem *> *items) {
        weakSelf.items = items;
        [weakSelf captureAllIconsWhileVisibleAndOpenPanel:YES];
    }];
}

- (void)applicationWillTerminate:(NSNotification * __unused)notification {
    [self.triggerEngine cancelPendingRehide];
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

- (BOOL)applicationShouldHandleReopen:(NSApplication * __unused)sender hasVisibleWindows:(BOOL __unused)flag {
    [self openPanel];
    return YES;
}

- (NSScreen *)activeMenuBarScreen {
    return self.triggerItem.button.window.screen ?: [NSScreen mainScreen];
}

- (BOOL)isLightGlassActive {
    if (self.preferences.appearanceMode == MCAppearanceModeLight) return YES;
    if (self.preferences.appearanceMode == MCAppearanceModeDark) return NO;
    NSAppearanceName match = [[NSApp effectiveAppearance] bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    return [match isEqualToString:NSAppearanceNameAqua];
}

- (void)applyPanelTheme {
    if (!self.panelRootView) return;
    BOOL light = [self isLightGlassActive];
    CGFloat op = self.preferences.panelOpacity;
    if (self.preferences.appearanceMode == MCAppearanceModeLight) {
        self.panelRootView.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantLight];
    } else if (self.preferences.appearanceMode == MCAppearanceModeDark) {
        self.panelRootView.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
    } else {
        self.panelRootView.appearance = nil;
    }
    self.panelRootView.layer.backgroundColor = light
        ? [[NSColor colorWithCalibratedRed:0.95 green:0.96 blue:0.98 alpha:op] CGColor]
        : [[NSColor colorWithCalibratedRed:0.14 green:0.15 blue:0.18 alpha:op] CGColor];
    self.panelRootView.layer.borderColor = (light
        ? [[NSColor blackColor] colorWithAlphaComponent:0.14]
        : [[NSColor whiteColor] colorWithAlphaComponent:0.28]).CGColor;
    self.searchBox.layer.borderColor = (light
        ? [[NSColor blackColor] colorWithAlphaComponent:0.12]
        : [[NSColor whiteColor] colorWithAlphaComponent:0.18]).CGColor;

    self.togglePill.isLightGlass = light;
    self.filterPill.isLightGlass = light;
    self.refreshPill.isLightGlass = light;
    self.managePill.isLightGlass = light;
    self.scBanner.isLightGlass = light;
    self.axBanner.isLightGlass = light;
}

- (void)registerGlobalHotKey {
    if (self.hotKeyRef) {
        UnregisterEventHotKey(self.hotKeyRef);
        self.hotKeyRef = NULL;
    }
    self.hotKeyRegistered = NO;
    if (!self.hotKeyHandlerRef) {
        EventTypeSpec eventType = { kEventClassKeyboard, kEventHotKeyPressed };
        OSStatus handlerStatus = InstallApplicationEventHandler(&MCHotKeyHandler, 1, &eventType, (__bridge void *)self, &_hotKeyHandlerRef);
        if (handlerStatus != noErr) {
            NSLog(@"[MenuCenter] Failed to install hotkey handler: %d", (int)handlerStatus);
            return;
        }
    }
    EventHotKeyID hotKeyID = { 'MCTR', 1 };
    OSStatus regStatus = RegisterEventHotKey(self.preferences.hotKeyCode, self.preferences.hotKeyCarbonModifiers, hotKeyID, GetApplicationEventTarget(), 0, &_hotKeyRef);
    if (regStatus != noErr) {
        NSLog(@"[MenuCenter] Global hotkey registration failed: %d", (int)regStatus);
        [self updateTriggerToolTip];
        return;
    }
    self.hotKeyRegistered = YES;
    [self updateTriggerToolTip];
}

- (void)updateTriggerToolTip {
    NSStatusBarButton *btn = self.triggerItem.button;
    if (!btn) return;
    NSString *hk = MCHotKeyDisplayString(self.preferences.hotKeyCode, self.preferences.hotKeyCarbonModifiers);
    btn.toolTip = self.hotKeyRegistered
        ? [NSString stringWithFormat:@"MenuCenter (%@)", hk]
        : [NSString stringWithFormat:MCLocalized(@"MenuCenter（快捷键 %@ 已被占用）", @"MenuCenter (%@ unavailable)"), hk];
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
        [self updateTriggerToolTip];

        MCHoverTrackerView *tracker = [[MCHoverTrackerView alloc] initWithFrame:btn.bounds];
        tracker.autoresizingMask = (NSViewWidthSizable | NSViewHeightSizable);
        __weak typeof(self) weakSelf = self;
        tracker.onHoverTriggered = ^{
            if (weakSelf.preferences.hoverToOpen && (!weakSelf.panel || !weakSelf.panel.isVisible)) {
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
        btn.toolTip = MCLocalized(@"按住 Command 将图标拖到此分隔符左侧即可收纳", @"Hold Command and drag icons left of this divider to hide");
    }
    [self updateSpacerLength];
}

- (CGFloat)computedHideSpacerLength {
    NSScreen *active = [self activeMenuBarScreen];
    CGFloat screenW = active ? active.frame.size.width : 1512.0;
    return MIN(MAX(screenW + 600.0, 1800.0), 4800.0);
}

- (void)updateSpacerLength {
    if (!self.spacerItem) return;
    self.spacerItem.length = self.isHidingEnabled ? [self computedHideSpacerLength] : 18.0;
}

// MARK: - System Notifications
- (void)systemDidWakeOrUnlock:(NSNotification * __unused)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshAfterEnvironmentChange];
    });
}

- (void)themeDidChange:(NSNotification * __unused)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self applyPanelTheme];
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
    __weak typeof(self) weakSelf = self;
    [self.scanner scanAsyncOnScreen:[self activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
        MCAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.items = items;
        if (!CGPreflightScreenCaptureAccess()) {
            if (strongSelf.panel && strongSelf.panel.isVisible && !strongSelf.isDraggingAnyTile) {
                [strongSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
            }
            return;
        }
        NSMutableArray<MCMenuBarItem *> *onScreenTargets = [NSMutableArray array];
        for (MCMenuBarItem *m in [strongSelf.iconService itemsNeedingLiveCaptureFrom:items preferColorfulAppIcons:strongSelf.preferences.preferColorfulAppIcons iconOverrides:strongSelf.preferences.iconOverrides]) {
            if (m.isOnScreen) [onScreenTargets addObject:m];
        }
        if (onScreenTargets.count > 0) {
            [strongSelf.iconService captureIconsForItems:onScreenTargets preferColorfulAppIcons:strongSelf.preferences.preferColorfulAppIcons iconOverrides:strongSelf.preferences.iconOverrides completion:^{
                MCAppDelegate *s2 = weakSelf;
                if (!s2) return;
                [s2.iconService applyCachedLiveIconsToItems:s2.items preferColorfulAppIcons:s2.preferences.preferColorfulAppIcons iconOverrides:s2.preferences.iconOverrides];
                if (s2.panel && s2.panel.isVisible && !s2.isDraggingAnyTile) {
                    [s2 layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
                }
            }];
        } else if (strongSelf.panel && strongSelf.panel.isVisible && !strongSelf.isDraggingAnyTile) {
            [strongSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }
    }];
}

- (void)appDidTerminate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app) {
        [self.scanner removeKnownPID:app.processIdentifier];
        [self.iconService evictCacheForBundleID:app.bundleIdentifier];
    }
}

- (void)appDidLaunch:(NSNotification *)note {
    if (!AXIsProcessTrusted()) return;
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    pid_t myPID = [[NSProcessInfo processInfo] processIdentifier];
    if (!MCIsAppCandidateForMenuBar(app, myPID)) return;
    pid_t launchedPID = app.processIdentifier;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MCAppDelegate *s0 = weakSelf;
        if (!s0) return;
        [s0.scanner probeLaunchedPID:launchedPID onDetected:^{
            MCAppDelegate *s1 = weakSelf;
            if (!s1) return;
            [s1.scanner scanAsyncOnScreen:[s1 activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
                MCAppDelegate *s2 = weakSelf;
                if (!s2) return;
                s2.items = items;
                if (s2.panel && s2.panel.isVisible && !s2.isDraggingAnyTile) {
                    [s2 layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
                }
                NSMutableArray<MCMenuBarItem *> *missingOnScreen = [NSMutableArray array];
                for (MCMenuBarItem *m in [s2.iconService itemsNeedingLiveCaptureFrom:items preferColorfulAppIcons:s2.preferences.preferColorfulAppIcons iconOverrides:s2.preferences.iconOverrides]) {
                    if (m.isOnScreen && !s2.iconService.liveIconCache[m.stableKey]) [missingOnScreen addObject:m];
                }
                if (missingOnScreen.count > 0) {
                    [s2.iconService captureIconsForItems:missingOnScreen preferColorfulAppIcons:s2.preferences.preferColorfulAppIcons iconOverrides:s2.preferences.iconOverrides completion:^{
                        MCAppDelegate *s3 = weakSelf;
                        if (!s3) return;
                        [s3.iconService applyCachedLiveIconsToItems:s3.items preferColorfulAppIcons:s3.preferences.preferColorfulAppIcons iconOverrides:s3.preferences.iconOverrides];
                        if (s3.panel && s3.panel.isVisible && !s3.isDraggingAnyTile) {
                            [s3 layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
                        }
                    }];
                }
            }];
        }];
    });
}

- (void)captureAllIconsWhileVisibleAndOpenPanel:(BOOL)shouldOpen {
    if (self.isCapturingIcons) {
        if (shouldOpen) [self openPanel];
        return;
    }
    NSArray<MCMenuBarItem *> *targets = [self.iconService itemsNeedingLiveCaptureFrom:self.items preferColorfulAppIcons:self.preferences.preferColorfulAppIcons iconOverrides:self.preferences.iconOverrides];
    if (!CGPreflightScreenCaptureAccess() || targets.count == 0) {
        if (shouldOpen) [self openPanel];
        else if (self.panel && self.panel.isVisible && !self.isDraggingAnyTile) [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        return;
    }

    self.isCapturingIcons = YES;
    if (self.isHidingEnabled) self.spacerItem.length = 18.0;

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MCAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.scanner scanAsyncOnScreen:[strongSelf activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *expandedItems) {
            MCAppDelegate *s1 = weakSelf;
            if (!s1) return;
            [s1.iconService captureIconsForItems:expandedItems preferColorfulAppIcons:s1.preferences.preferColorfulAppIcons iconOverrides:s1.preferences.iconOverrides completion:^{
                MCAppDelegate *s2 = weakSelf;
                if (!s2) return;
                [s2 updateSpacerLength];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    MCAppDelegate *s3 = weakSelf;
                    if (!s3) return;
                    [s3.scanner scanAsyncOnScreen:[s3 activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *settledItems) {
                        MCAppDelegate *s4 = weakSelf;
                        if (!s4) return;
                        s4.isCapturingIcons = NO;
                        s4.items = settledItems;
                        [s4.iconService applyCachedLiveIconsToItems:s4.items preferColorfulAppIcons:s4.preferences.preferColorfulAppIcons iconOverrides:s4.preferences.iconOverrides];
                        if (shouldOpen) [s4 openPanel];
                        else if (s4.panel && s4.panel.isVisible && !s4.isDraggingAnyTile) [s4 layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
                    }];
                });
            }];
        }];
    });
}

// MARK: - Persistent Panel Shell
- (void)ensurePanelShellWithWidth:(CGFloat)width {
    if (self.panel && self.panelRootView) return;

    __weak typeof(self) weakSelf = self;
    self.panel = [[MCFloatingControlPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, 320.0)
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
            weakSelf.selectedIndex = -1;
            [weakSelf layoutPanelAndRebuildGridWithWidth:width resetScroll:YES];
        } else {
            [weakSelf closePanel];
        }
    };
    self.panel.onKeyDownEvent = ^BOOL(NSEvent *event) {
        return [weakSelf handleNavigationKeyEvent:event];
    };

    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, 320.0)];
    root.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
    root.material = NSVisualEffectMaterialHUDWindow;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;
    root.maskImage = MCRoundedMaskImage(26.0);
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

    MCGlassPillButton *togglePill = [[MCGlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, toggleW, headerH) radius:24.0];
    togglePill.onClick = ^{
        weakSelf.isHidingEnabled = !weakSelf.isHidingEnabled;
        [weakSelf updateSpacerLength];
        [weakSelf layoutPanelAndRebuildGridWithWidth:width resetScroll:NO];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf.scanner scanAsyncOnScreen:[weakSelf activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
                weakSelf.items = items;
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

    NSTextField *tTitle = [NSTextField labelWithString:MCLocalized(@"菜单栏收纳", @"Menu Bar")];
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

    MCGlassPillButton *filterPill = [[MCGlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, filterW, headerH) radius:24.0];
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

    MCGlassPillButton *refreshPill = [[MCGlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, refreshW, headerH) radius:24.0];
    refreshPill.toolTip = MCLocalized(@"刷新全部小图标", @"Refresh all icons");
    refreshPill.onClick = ^{ [weakSelf captureAllIconsWhileVisibleAndOpenPanel:YES]; };
    NSImageView *rIcon = [[NSImageView alloc] initWithFrame:NSMakeRect((refreshW - 18)/2, (headerH - 18)/2, 18, 18)];
    rIcon.image = [NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"];
    rIcon.contentTintColor = [NSColor labelColor];
    [refreshPill addSubview:rIcon];
    self.refreshPill = refreshPill;
    [root addSubview:refreshPill];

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
    searchField.placeholderString = MCLocalized(@"搜索图标（回车触发）...", @"Search icons (Enter to open)...");
    searchField.delegate = self;
    [searchBox addSubview:searchField];
    self.searchBox = searchBox;
    self.searchField = searchField;
    [root addSubview:searchBox];

    MCGlassPillButton *scBanner = [[MCGlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, innerW, 36.0) radius:16.0];
    scBanner.baseTintColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.24];
    scBanner.hoverTintColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.34];
    scBanner.borderTintColor = [[NSColor systemBlueColor] colorWithAlphaComponent:0.45];
    scBanner.onClick = ^{
        CGRequestScreenCaptureAccess();
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
        [weakSelf closePanel];
    };
    NSTextField *scText = [NSTextField labelWithString:MCLocalized(@"📷 点此开启「录屏权限」以显示实时状态条", @"📷 Enable Screen Recording for live status bars")];
    scText.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    scText.frame = NSMakeRect(12, 9, innerW - 24, 18);
    [scBanner addSubview:scText];
    self.scBanner = scBanner;
    [root addSubview:scBanner];

    MCGlassPillButton *axBanner = [[MCGlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, innerW, 36.0) radius:16.0];
    axBanner.baseTintColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.24];
    axBanner.hoverTintColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.34];
    axBanner.borderTintColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.45];
    axBanner.onClick = ^{
        NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
        [weakSelf closePanel];
    };
    NSTextField *axText = [NSTextField labelWithString:MCLocalized(@"⚠️ 点此开启「辅助功能」权限以识别和触发图标", @"⚠️ Enable Accessibility to identify and trigger icons")];
    axText.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    axText.frame = NSMakeRect(12, 9, innerW - 24, 18);
    [axBanner addSubview:axText];
    self.axBanner = axBanner;
    [root addSubview:axBanner];

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, innerW, 120.0)];
    scrollView.drawsBackground = NO;
    scrollView.hasVerticalScroller = NO;
    scrollView.hasHorizontalScroller = NO;
    scrollView.borderType = NSNoBorder;
    MCFlippedView *docView = [[MCFlippedView alloc] initWithFrame:NSMakeRect(0, 0, innerW, 120.0)];
    scrollView.documentView = docView;
    self.gridScrollView = scrollView;
    self.gridDocView = docView;
    [root addSubview:scrollView];

    CGFloat pillW = 112.0;
    MCGlassPillButton *managePill = [[MCGlassPillButton alloc] initWithFrame:NSMakeRect(0, 0, pillW, 28.0) radius:14.0];
    __weak MCGlassPillButton *weakManage = managePill;
    managePill.onClick = ^{ [weakSelf showManageMenuFromView:weakManage]; };
    NSTextField *mLabel = [NSTextField labelWithString:MCLocalized(@"编辑控制", @"Edit Controls")];
    mLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    mLabel.alignment = NSTextAlignmentCenter;
    mLabel.frame = NSMakeRect(0, 6, pillW, 16);
    [managePill addSubview:mLabel];
    self.managePill = managePill;
    [root addSubview:managePill];
    [self applyPanelTheme];
}

- (void)clearGridTiles {
    for (MCGlassPillButton *t in self.liveTiles) {
        [t clearCallbacks];
        [t removeFromSuperview];
    }
    for (NSView *sub in [self.gridDocView.subviews copy]) {
        if ([sub isKindOfClass:[MCGlassPillButton class]]) [(MCGlassPillButton *)sub clearCallbacks];
        [sub removeFromSuperview];
    }
    [self.liveItems removeAllObjects];
    [self.liveTiles removeAllObjects];
    [self.liveRects removeAllObjects];
}

- (void)reflowLiveTilesExcluding:(nullable MCGlassPillButton *)draggedTile {
    NSInteger cCol = 0, cRow = 0;
    [self.liveRects removeAllObjects];
    for (MCMenuBarItem *m in self.liveItems) {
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
            MCGlassPillButton *t = self.liveTiles[idx];
            if (t == draggedTile) continue;
            t.animator.frame = [self.liveRects[idx] rectValue];
        }
    } completionHandler:nil];
}

- (void)configureTile:(MCGlassPillButton *)tile
             withItem:(MCMenuBarItem *)item
                frame:(NSRect)tileFrame
           isSelected:(BOOL)isSelected
           lightGlass:(BOOL)lightGlass {
    __weak typeof(self) weakSelf = self;
    __weak MCGlassPillButton *weakTile = tile;
    tile.stableKey = item.stableKey;
    tile.frame = tileFrame;
    tile.isDraggable = YES;
    tile.isLightGlass = lightGlass;
    tile.isSelected = isSelected;
    tile.isDropTarget = NO;
    tile.toolTip = [NSString stringWithFormat:@"%@ (%@)", item.displayName, MCLocalized(@"左键打开 / 拖动排序 / 右键更多", @"Click / Drag / Right-click")];
    tile.onClick = ^{ [weakSelf triggerItem:item rightClick:NO]; };
    tile.onRightClick = ^(NSEvent *event) { [weakSelf showContextMenuForItem:item inView:weakTile event:event]; };
    tile.onDragMoved = ^(NSPoint centerPt) {
        MCAppDelegate *strongSelf = weakSelf;
        MCGlassPillButton *strongTile = weakTile;
        if (!strongSelf || !strongTile) return;
        strongSelf.isDraggingAnyTile = YES;
        strongTile.isDropTarget = YES;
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
            MCMenuBarItem *movedModel = strongSelf.liveItems[curIdx];
            [strongSelf.liveItems removeObjectAtIndex:curIdx];
            [strongSelf.liveItems insertObject:movedModel atIndex:targetIdx];
            [strongSelf.liveTiles removeObjectAtIndex:curIdx];
            [strongSelf.liveTiles insertObject:strongTile atIndex:targetIdx];
            [strongSelf reflowLiveTilesExcluding:strongTile];
        }
    };
    tile.onDragEnded = ^{
        MCAppDelegate *strongSelf = weakSelf;
        MCGlassPillButton *strongTile = weakTile;
        if (!strongSelf) return;
        strongSelf.isDraggingAnyTile = NO;
        if (strongTile) strongTile.isDropTarget = NO;
        NSUInteger finalIdx = strongTile ? [strongSelf.liveTiles indexOfObject:strongTile] : NSNotFound;
        [strongSelf commitLiveOrderDraggedItem:item finalIndex:finalIdx];
    };

    BOOL showWideLabel = (!item.isLiveCaptured && tileFrame.size.width > self.gridTileW + 10.0);
    NSImageView *iconView = tile.tileIconView;
    NSTextField *lbl = tile.tileLabel;
    NSView *dot = tile.tileDotView;

    if (!iconView) {
        iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        tile.tileIconView = iconView;
        [tile addSubview:iconView];
    }
    iconView.image = item.iconImage;

    if (showWideLabel) {
        iconView.frame = NSMakeRect(14, 12, 30, 30);
        iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        if (!lbl) {
            lbl = [NSTextField labelWithString:item.displayName];
            lbl.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
            lbl.lineBreakMode = NSLineBreakByTruncatingTail;
            tile.tileLabel = lbl;
            [tile addSubview:lbl];
        }
        lbl.stringValue = item.displayName;
        lbl.textColor = lightGlass ? [NSColor labelColor] : [NSColor whiteColor];
        lbl.frame = NSMakeRect(50, 19, tileFrame.size.width - 62, 16);
        lbl.hidden = NO;
    } else {
        CGFloat iconPadX = item.isLiveCaptured ? 8.0 : 12.0;
        CGFloat iconPadY = item.isLiveCaptured ? 10.0 : 12.0;
        iconView.frame = NSMakeRect(iconPadX, iconPadY, tileFrame.size.width - iconPadX * 2, tileFrame.size.height - iconPadY * 2);
        iconView.imageScaling = item.isLiveCaptured ? NSImageScaleProportionallyDown : NSImageScaleProportionallyUpOrDown;
        if (lbl) lbl.hidden = YES;
    }

    if (item.isPinned || item.isOffscreen) {
        if (!dot) {
            dot = [[NSView alloc] initWithFrame:NSZeroRect];
            dot.wantsLayer = YES;
            tile.tileDotView = dot;
            [tile addSubview:dot];
        }
        CGFloat dSize = item.isPinned ? 6.0 : 5.0;
        dot.frame = NSMakeRect(tileFrame.size.width - 12, tileFrame.size.height - 12, dSize, dSize);
        dot.layer.cornerRadius = dSize / 2.0;
        dot.layer.backgroundColor = (item.isPinned ? [NSColor systemOrangeColor] : [NSColor controlAccentColor]).CGColor;
        dot.hidden = NO;
    } else if (dot) {
        dot.hidden = YES;
    }
}

- (void)layoutPanelAndRebuildGridWithWidth:(CGFloat)width resetScroll:(BOOL)resetScroll {
    [self ensurePanelShellWithWidth:width];
    [self applyPanelTheme];

    CGFloat pad = 14.0, innerW = width - pad * 2;
    BOOL hasAX = AXIsProcessTrusted();
    BOOL hasScreenCap = CGPreflightScreenCaptureAccess();
    BOOL lightGlass = [self isLightGlassActive];
    NSPoint prevScroll = self.gridScrollView.contentView.bounds.origin;

    self.toggleBadge.layer.backgroundColor = self.isHidingEnabled ? [NSColor controlAccentColor].CGColor : [[NSColor labelColor] colorWithAlphaComponent:0.14].CGColor;
    self.toggleEyeIcon.image = [NSImage imageWithSystemSymbolName:(self.isHidingEnabled ? @"eye.slash.fill" : @"eye.fill") accessibilityDescription:nil];
    self.toggleEyeIcon.contentTintColor = self.isHidingEnabled ? [NSColor whiteColor] : [NSColor labelColor];
    if (self.hotKeyRegistered) {
        NSString *hk = MCHotKeyDisplayString(self.preferences.hotKeyCode, self.preferences.hotKeyCarbonModifiers);
        self.toggleSubLabel.stringValue = [NSString stringWithFormat:@"%@ · %@", self.isHidingEnabled ? MCLocalized(@"已自动隐藏", @"Auto-Hidden") : MCLocalized(@"全部展开", @"Expanded"), hk];
    } else {
        self.toggleSubLabel.stringValue = self.isHidingEnabled ? MCLocalized(@"已自动隐藏", @"Auto-Hidden") : MCLocalized(@"全部展开", @"Expanded");
    }

    self.filterPill.isActive = self.showHiddenOnly;
    self.filterIcon.image = [NSImage imageWithSystemSymbolName:(self.showHiddenOnly ? @"line.3.horizontal.decrease.circle.fill" : @"square.grid.2x2") accessibilityDescription:nil];
    self.filterIcon.contentTintColor = self.showHiddenOnly ? [NSColor controlAccentColor] : [NSColor labelColor];
    self.filterLabel.stringValue = self.showHiddenOnly ? MCLocalized(@"仅隐藏", @"Hidden") : MCLocalized(@"全部", @"All");

    NSString *q = [[self.searchQuery stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSMutableArray<MCMenuBarItem *> *displayItems = [NSMutableArray array];
    for (MCMenuBarItem *item in self.items) {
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
    if (displayItems.count == 0) {
        self.selectedIndex = -1;
    } else if (self.selectedIndex >= (NSInteger)displayItems.count) {
        self.selectedIndex = (NSInteger)displayItems.count - 1;
    }

    CGFloat headerH = 50.0, searchH = 30.0;
    CGFloat permCount = (hasAX ? 0 : 1) + (hasScreenCap ? 0 : 1);
    CGFloat permAreaH = permCount > 0 ? (permCount * 36.0 + (permCount - 1) * 8.0 + 10.0) : 0.0;

    self.gridCols = 4;
    self.gridTileGap = 10.0;
    self.gridInsetY = 4.0;
    self.gridTileW = (innerW - self.gridTileGap * (self.gridCols - 1)) / self.gridCols;
    self.gridTileH = 54.0;

    // Collect existing tiles for view reuse keyed by stableKey
    NSMutableDictionary<NSString *, MCGlassPillButton *> *reusable = [NSMutableDictionary dictionaryWithCapacity:self.liveTiles.count];
    for (MCGlassPillButton *t in self.liveTiles) {
        if (t.stableKey.length > 0 && !reusable[t.stableKey]) reusable[t.stableKey] = t;
        else { [t clearCallbacks]; [t removeFromSuperview]; }
    }
    for (NSView *sub in [self.gridDocView.subviews copy]) {
        if (![sub isKindOfClass:[MCGlassPillButton class]]) [sub removeFromSuperview];
    }
    [self.liveItems removeAllObjects];
    [self.liveTiles removeAllObjects];
    [self.liveRects removeAllObjects];

    NSInteger curCol = 0, curRow = 0;
    for (MCMenuBarItem *item in displayItems) {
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

    NSRect prevFrame = self.panel.frame;
    CGFloat topY = NSMaxY(prevFrame);
    NSRect targetFrame = self.panel.isVisible ? NSMakeRect(prevFrame.origin.x, topY - totalH, width, totalH) : NSMakeRect(prevFrame.origin.x, prevFrame.origin.y, width, totalH);
    self.panelRootView.frame = NSMakeRect(0, 0, width, totalH);
    if (!NSEqualSizes(prevFrame.size, targetFrame.size)) {
        if (self.panel.isVisible) [self.panel setFrame:targetFrame display:YES];
        else [self.panel setContentSize:NSMakeSize(width, totalH)];
    }

    CGFloat y = totalH - pad - headerH;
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

    if (displayItems.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:MCLocalized(@"未找到匹配的菜单栏图标", @"No matching menu bar icons")];
        empty.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        empty.textColor = [NSColor secondaryLabelColor];
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(0, 28, innerW, 24);
        [self.gridDocView addSubview:empty];
    } else {
        for (NSUInteger i = 0; i < displayItems.count; i++) {
            MCMenuBarItem *item = displayItems[i];
            NSRect tileFrame = [self.liveRects[i] rectValue];
            MCGlassPillButton *tile = reusable[item.stableKey];
            if (tile) {
                [reusable removeObjectForKey:item.stableKey];
            } else {
                tile = [[MCGlassPillButton alloc] initWithFrame:tileFrame radius:20.0];
                [self.gridDocView addSubview:tile];
            }
            [self configureTile:tile withItem:item frame:tileFrame isSelected:((NSInteger)i == self.selectedIndex) lightGlass:lightGlass];
            [self.liveTiles addObject:tile];
        }
    }

    for (MCGlassPillButton *unused in reusable.allValues) {
        [unused clearCallbacks];
        [unused removeFromSuperview];
    }

    CGFloat maxScrollY = MAX(0.0, gridContentH - scrollH);
    NSPoint targetScroll = resetScroll ? NSZeroPoint : NSMakePoint(0, MIN(prevScroll.y, maxScrollY));
    [self.gridScrollView.contentView scrollToPoint:targetScroll];
    [self.gridScrollView reflectScrolledClipView:self.gridScrollView.contentView];
}

// MARK: - Panel Open/Close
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
        MCAppDelegate *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.panelAnimToken != token) return;
        [strongSelf.panel orderOut:nil];
        strongSelf.panel.alphaValue = 1.0;
        [strongSelf clearGridTiles];
    }];
}

- (void)openPanel {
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

    NSArray<MCMenuBarItem *> *previousItems = [self.items copy];
    [self.scanner scanAsyncOnScreen:[self activeMenuBarScreen] forceFullProbe:(self.items.count == 0) completion:^(NSArray<MCMenuBarItem *> *items) {
        MCAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.items = items;
        if (!strongSelf.panel || !strongSelf.panel.isVisible || strongSelf.isDraggingAnyTile) return;
        if (MCItemsListDiffers(strongSelf.items, previousItems)) {
            [strongSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }
        NSMutableArray<MCMenuBarItem *> *missingOnScreen = [NSMutableArray array];
        for (MCMenuBarItem *m in [strongSelf.iconService itemsNeedingLiveCaptureFrom:strongSelf.items preferColorfulAppIcons:strongSelf.preferences.preferColorfulAppIcons iconOverrides:strongSelf.preferences.iconOverrides]) {
            if (!strongSelf.iconService.liveIconCache[m.stableKey] && m.isOnScreen) [missingOnScreen addObject:m];
        }
        if (missingOnScreen.count > 0) {
            [strongSelf.iconService captureIconsForItems:missingOnScreen preferColorfulAppIcons:strongSelf.preferences.preferColorfulAppIcons iconOverrides:strongSelf.preferences.iconOverrides completion:^{
                MCAppDelegate *s2 = weakSelf;
                if (!s2 || !s2.panel || !s2.panel.isVisible || s2.isDraggingAnyTile) return;
                [s2.iconService applyCachedLiveIconsToItems:s2.items preferColorfulAppIcons:s2.preferences.preferColorfulAppIcons iconOverrides:s2.preferences.iconOverrides];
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
    if (y < NSMinY(screenFrame) + 8.0) y = NSMinY(screenFrame) + 8.0;
    if (y + self.panel.frame.size.height > NSMaxY(screenFrame) - 8.0) y = NSMaxY(screenFrame) - self.panel.frame.size.height - 8.0;
    [self.panel setFrameOrigin:NSMakePoint(x, y)];
}

// MARK: - Search & Keyboard Navigation
- (void)moveSelectionByDelta:(NSInteger)delta {
    NSInteger count = (NSInteger)self.liveItems.count;
    if (count == 0) { self.selectedIndex = -1; return; }
    NSInteger next = (self.selectedIndex < 0) ? 0 : (self.selectedIndex + delta);
    if (next < 0) next = 0;
    if (next >= count) next = count - 1;
    self.selectedIndex = next;
    for (NSUInteger i = 0; i < self.liveTiles.count; i++) {
        self.liveTiles[i].isSelected = ((NSInteger)i == self.selectedIndex);
    }
    if (self.selectedIndex >= 0 && self.selectedIndex < (NSInteger)self.liveRects.count) {
        NSRect r = [self.liveRects[(NSUInteger)self.selectedIndex] rectValue];
        [self.gridScrollView.contentView scrollRectToVisible:NSInsetRect(r, 0, -4.0)];
    }
}

- (BOOL)handleNavigationKeyEvent:(NSEvent *)event {
    switch (event.keyCode) {
        case 123: [self moveSelectionByDelta:-1]; return YES; // Left
        case 124: [self moveSelectionByDelta:1]; return YES;  // Right
        case 126: [self moveSelectionByDelta:-self.gridCols]; return YES; // Up
        case 125: [self moveSelectionByDelta:self.gridCols]; return YES;  // Down
        case 36:  // Return
        case 76:  // Keypad Enter
        case 49:  // Space
            if (self.liveItems.count > 0) {
                NSUInteger idx = (self.selectedIndex >= 0 && self.selectedIndex < (NSInteger)self.liveItems.count) ? (NSUInteger)self.selectedIndex : 0;
                [self triggerItem:self.liveItems[idx] rightClick:NO];
                return YES;
            }
            return NO;
        default: return NO;
    }
}

- (void)controlTextDidChange:(NSNotification *)obj {
    NSTextField *tf = obj.object;
    NSTextView *editor = (NSTextView *)[tf currentEditor];
    if (editor && [editor hasMarkedText]) return;
    self.searchQuery = tf.stringValue ?: @"";
    self.selectedIndex = -1;
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:YES];
}

- (BOOL)control:(NSControl * __unused)control textView:(NSTextView * __unused)textView doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(insertNewline:)) {
        if (self.liveItems.count > 0) {
            NSUInteger idx = (self.selectedIndex >= 0 && self.selectedIndex < (NSInteger)self.liveItems.count) ? (NSUInteger)self.selectedIndex : 0;
            [self triggerItem:self.liveItems[idx] rightClick:NO];
        }
        return YES;
    }
    if (commandSelector == @selector(moveDown:))  { [self moveSelectionByDelta:self.gridCols]; return YES; }
    if (commandSelector == @selector(moveUp:))    { [self moveSelectionByDelta:-self.gridCols]; return YES; }
    if (commandSelector == @selector(moveRight:) && self.selectedIndex >= 0) { [self moveSelectionByDelta:1]; return YES; }
    if (commandSelector == @selector(moveLeft:) && self.selectedIndex >= 0)  { [self moveSelectionByDelta:-1]; return YES; }
    if (commandSelector == @selector(cancelOperation:)) {
        if (self.searchQuery.length > 0) {
            self.searchQuery = @"";
            self.searchField.stringValue = @"";
            self.selectedIndex = -1;
            [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:YES];
        } else {
            [self closePanel];
        }
        return YES;
    }
    return NO;
}

// MARK: - Drag Commit & Menus
- (void)commitLiveOrderDraggedItem:(MCMenuBarItem *)draggedItem finalIndex:(NSUInteger)finalIdx {
    BOOL changedPin = NO;
    if (finalIdx != NSNotFound && self.liveItems.count > 1) {
        BOOL shouldPin = draggedItem.isPinned;
        if (!draggedItem.isPinned && finalIdx + 1 < self.liveItems.count && self.liveItems[finalIdx + 1].isPinned) {
            shouldPin = YES;
        } else if (draggedItem.isPinned && finalIdx > 0 && !self.liveItems[finalIdx - 1].isPinned) {
            shouldPin = NO;
        }
        if (shouldPin != draggedItem.isPinned) {
            draggedItem.isPinned = shouldPin;
            if (shouldPin) [self.preferences.pinnedKeys addObject:draggedItem.stableKey];
            else [self.preferences.pinnedKeys removeObject:draggedItem.stableKey];
            [self.preferences savePinnedKeys];
            changedPin = YES;
        }
    }

    NSMutableArray<NSString *> *order = [NSMutableArray array];
    BOOL isFiltered = (self.showHiddenOnly || self.searchQuery.length > 0);
    if (!isFiltered) {
        for (MCMenuBarItem *m in self.liveItems) [order addObject:m.stableKey];
        for (NSString *k in self.preferences.customOrder) {
            if (![order containsObject:k]) [order addObject:k];
        }
    } else {
        for (MCMenuBarItem *m in self.items) {
            if (![order containsObject:m.stableKey]) [order addObject:m.stableKey];
        }
        for (NSString *k in self.preferences.customOrder) {
            if (![order containsObject:k]) [order addObject:k];
        }
        if (finalIdx != NSNotFound && self.liveItems.count > 1) {
            [order removeObject:draggedItem.stableKey];
            NSUInteger insertPos = NSNotFound;
            if (finalIdx == 0) {
                NSString *nextKey = self.liveItems[1].stableKey;
                insertPos = [order indexOfObject:nextKey];
            } else {
                NSString *prevKey = self.liveItems[finalIdx - 1].stableKey;
                NSUInteger prevIdx = [order indexOfObject:prevKey];
                if (prevIdx != NSNotFound) insertPos = prevIdx + 1;
            }
            if (insertPos != NSNotFound && insertPos <= order.count) {
                [order insertObject:draggedItem.stableKey atIndex:insertPos];
            } else {
                [order addObject:draggedItem.stableKey];
            }
        }
    }
    self.preferences.customOrder = order;
    [self.preferences saveCustomOrder];

    NSMutableArray<MCMenuBarItem *> *sorted = [self.items mutableCopy];
    MCSortItems(sorted, self.preferences.customOrder);
    self.items = sorted;

    if (changedPin) {
        [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
    } else if (finalIdx != NSNotFound && finalIdx < self.liveTiles.count && finalIdx < self.liveRects.count) {
        MCGlassPillButton *tile = self.liveTiles[finalIdx];
        NSRect dest = [self.liveRects[finalIdx] rectValue];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.14;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            tile.animator.frame = dest;
        } completionHandler:nil];
    }
}

- (void)showContextMenuForItem:(MCMenuBarItem *)item inView:(NSView *)view event:(NSEvent *)event {
    if (!view) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    NSMenuItem *pinItem = [[NSMenuItem alloc] initWithTitle:(item.isPinned ? MCLocalized(@"取消置顶", @"Unpin from Top") : MCLocalized(@"置顶到第一排", @"Pin to Top")) action:@selector(menuTogglePin:) keyEquivalent:@""];
    pinItem.target = self; pinItem.representedObject = item; [menu addItem:pinItem];

    NSMenuItem *moveItem = [[NSMenuItem alloc] initWithTitle:(item.isOffscreen ? MCLocalized(@"固定到外面菜单栏", @"Show on Menu Bar") : MCLocalized(@"收进面板隐藏", @"Hide in Panel")) action:@selector(menuToggleVisibility:) keyEquivalent:@""];
    moveItem.target = self; moveItem.representedObject = item; [menu addItem:moveItem];

    NSMenuItem *rightTrigger = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"右键触发此图标", @"Right-Click Icon") action:@selector(menuRightTrigger:) keyEquivalent:@""];
    rightTrigger.target = self; rightTrigger.representedObject = item; [menu addItem:rightTrigger];

    if (item.bundleID.length > 0 && !MCIsSystemMenuHostBundleID(item.bundleID)) {
        NSMenuItem *openAppItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"直接打开应用窗口", @"Open App Window") action:@selector(menuOpenApp:) keyEquivalent:@""];
        openAppItem.target = self; openAppItem.representedObject = item; [menu addItem:openAppItem];
    }

    if (item.hasRealAppIcon) {
        NSString *curOverride = self.preferences.iconOverrides[item.stableKey] ?: @"";
        NSMenu *iconSub = [[NSMenu alloc] initWithTitle:@""];
        NSArray<NSArray<NSString *> *> *opts = @[
            @[MCLocalized(@"自动（默认）", @"Auto (Default)"), @""],
            @[MCLocalized(@"始终使用应用图标", @"Always App Icon"), @"app"],
            @[MCLocalized(@"始终使用实时截图", @"Always Live Capture"), @"live"],
        ];
        for (NSArray<NSString *> *opt in opts) {
            NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:opt[0] action:@selector(menuSetIconOverride:) keyEquivalent:@""];
            mi.target = self;
            mi.representedObject = @{ @"item": item, @"mode": opt[1] };
            mi.state = [curOverride isEqualToString:opt[1]] ? NSControlStateValueOn : NSControlStateValueOff;
            [iconSub addItem:mi];
        }
        NSMenuItem *iconMenuParent = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"图标显示", @"Icon Display") action:nil keyEquivalent:@""];
        iconMenuParent.submenu = iconSub;
        [menu addItem:iconMenuParent];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *ignoreItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"在面板中忽略此图标", @"Ignore Icon") action:@selector(menuIgnoreItem:) keyEquivalent:@""];
    ignoreItem.target = self; ignoreItem.representedObject = item; [menu addItem:ignoreItem];

    [NSMenu popUpContextMenu:menu withEvent:event forView:view];
}

- (void)menuTogglePin:(NSMenuItem *)sender {
    MCMenuBarItem *item = sender.representedObject;
    if (!item) return;
    if ([self.preferences.pinnedKeys containsObject:item.stableKey]) {
        [self.preferences.pinnedKeys removeObject:item.stableKey];
        item.isPinned = NO;
    } else {
        [self.preferences.pinnedKeys addObject:item.stableKey];
        item.isPinned = YES;
    }
    [self.preferences savePinnedKeys];
    NSMutableArray<MCMenuBarItem *> *sorted = [self.items mutableCopy];
    MCSortItems(sorted, self.preferences.customOrder);
    self.items = sorted;
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
}

- (void)menuToggleVisibility:(NSMenuItem *)sender {
    MCMenuBarItem *item = sender.representedObject;
    if (item) [self moveItem:item toOutsideMenuBar:item.isOffscreen];
}

- (void)menuRightTrigger:(NSMenuItem *)sender {
    MCMenuBarItem *item = sender.representedObject;
    if (item) [self triggerItem:item rightClick:YES];
}

- (void)menuOpenApp:(NSMenuItem *)sender {
    MCMenuBarItem *item = sender.representedObject;
    if (!item) return;
    [self closePanel];
    [self.triggerEngine activateOwningApp:item];
}

- (void)menuSetIconOverride:(NSMenuItem *)sender {
    NSDictionary *payload = sender.representedObject;
    if (![payload isKindOfClass:[NSDictionary class]]) return;
    MCMenuBarItem *item = payload[@"item"];
    NSString *mode = payload[@"mode"];
    if (!item) return;
    if (mode.length == 0) [self.preferences.iconOverrides removeObjectForKey:item.stableKey];
    else self.preferences.iconOverrides[item.stableKey] = mode;
    [self.preferences saveIconOverrides];

    if ([mode isEqualToString:@"live"] && !self.iconService.liveIconCache[item.stableKey] && item.windowID > 0 && CGPreflightScreenCaptureAccess()) {
        __weak typeof(self) weakSelf = self;
        [self.iconService captureIconsForItems:@[item] preferColorfulAppIcons:self.preferences.preferColorfulAppIcons iconOverrides:self.preferences.iconOverrides completion:^{
            MCAppDelegate *s = weakSelf;
            if (!s) return;
            [s.iconService applyCachedLiveIconsToItems:s.items preferColorfulAppIcons:s.preferences.preferColorfulAppIcons iconOverrides:s.preferences.iconOverrides];
            if (s.panel && s.panel.isVisible) [s layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }];
    } else {
        [self.iconService applyCachedLiveIconsToItems:self.items preferColorfulAppIcons:self.preferences.preferColorfulAppIcons iconOverrides:self.preferences.iconOverrides];
        [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
    }
}

- (void)menuIgnoreItem:(NSMenuItem *)sender {
    MCMenuBarItem *item = sender.representedObject;
    if (!item) return;
    [self.preferences.ignoredKeys addObject:item.stableKey];
    [self.preferences saveIgnoredKeys];
    if ([self.preferences.pinnedKeys containsObject:item.stableKey]) {
        [self.preferences.pinnedKeys removeObject:item.stableKey];
        [self.preferences savePinnedKeys];
        item.isPinned = NO;
    }
    NSMutableArray<MCMenuBarItem *> *filtered = [self.items mutableCopy];
    [filtered removeObject:item];
    self.items = filtered;
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
}

- (void)showManageMenuFromView:(NSView *)view {
    if (!view) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];

    BOOL loginEnabled = NO;
    if (@available(macOS 13.0, *)) loginEnabled = ([SMAppService mainAppService].status == SMAppServiceStatusEnabled);
    NSMenuItem *loginItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"开机自动启动", @"Launch at Login") action:@selector(toggleLaunchAtLogin) keyEquivalent:@""];
    loginItem.target = self; loginItem.state = loginEnabled ? NSControlStateValueOn : NSControlStateValueOff; [menu addItem:loginItem];

    NSMenuItem *hoverItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"鼠标悬停自动呼出", @"Hover to Open") action:@selector(toggleHoverToOpen) keyEquivalent:@""];
    hoverItem.target = self; hoverItem.state = self.preferences.hoverToOpen ? NSControlStateValueOn : NSControlStateValueOff; [menu addItem:hoverItem];

    NSMenuItem *colorIconItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"优先显示彩色应用图标", @"Prefer Colorful App Icons") action:@selector(togglePreferColorfulAppIcons) keyEquivalent:@""];
    colorIconItem.target = self; colorIconItem.state = self.preferences.preferColorfulAppIcons ? NSControlStateValueOn : NSControlStateValueOff; [menu addItem:colorIconItem];

    NSMenu *themeSub = [[NSMenu alloc] initWithTitle:@""];
    NSArray<NSDictionary *> *modes = @[
        @{ @"title": MCLocalized(@"深色磨砂", @"Dark Glass"), @"val": @(MCAppearanceModeDark) },
        @{ @"title": MCLocalized(@"浅色磨砂", @"Light Glass"), @"val": @(MCAppearanceModeLight) },
        @{ @"title": MCLocalized(@"跟随系统", @"Follow System"), @"val": @(MCAppearanceModeSystem) },
    ];
    for (NSDictionary *m in modes) {
        NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:m[@"title"] action:@selector(selectAppearanceMode:) keyEquivalent:@""];
        mi.target = self; mi.tag = [m[@"val"] integerValue];
        mi.state = (self.preferences.appearanceMode == mi.tag) ? NSControlStateValueOn : NSControlStateValueOff;
        [themeSub addItem:mi];
    }
    [themeSub addItem:[NSMenuItem separatorItem]];
    NSArray<NSDictionary *> *opacities = @[
        @{ @"title": MCLocalized(@"通透 (38%)", @"Airy (38%)"), @"val": @(0.38) },
        @{ @"title": MCLocalized(@"标准 (52%)", @"Balanced (52%)"), @"val": @(0.52) },
        @{ @"title": MCLocalized(@"沉稳 (72%)", @"Solid (72%)"), @"val": @(0.72) },
    ];
    for (NSDictionary *o in opacities) {
        NSMenuItem *oi = [[NSMenuItem alloc] initWithTitle:o[@"title"] action:@selector(selectPanelOpacity:) keyEquivalent:@""];
        oi.target = self; oi.representedObject = o[@"val"];
        oi.state = (fabs(self.preferences.panelOpacity - [o[@"val"] doubleValue]) < 0.05) ? NSControlStateValueOn : NSControlStateValueOff;
        [themeSub addItem:oi];
    }
    NSMenuItem *themeMenu = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"外观与透明度", @"Appearance & Opacity") action:nil keyEquivalent:@""];
    themeMenu.submenu = themeSub;
    [menu addItem:themeMenu];

    NSString *hkTitle = [NSString stringWithFormat:@"%@ (%@)...", MCLocalized(@"设置全局快捷键", @"Global Hotkey"), MCHotKeyDisplayString(self.preferences.hotKeyCode, self.preferences.hotKeyCarbonModifiers)];
    NSMenuItem *hotKeyItem = [[NSMenuItem alloc] initWithTitle:hkTitle action:@selector(openHotKeyRecorder) keyEquivalent:@""];
    hotKeyItem.target = self; [menu addItem:hotKeyItem];

    if (self.preferences.customOrder.count > 0) {
        NSMenuItem *resetOrderItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"重置图标排序", @"Reset Icon Order") action:@selector(resetCustomOrder) keyEquivalent:@""];
        resetOrderItem.target = self; [menu addItem:resetOrderItem];
    }
    if (self.preferences.ignoredKeys.count > 0) {
        NSString *manageIgnoredTitle = [NSString stringWithFormat:@"%@ (%lu)...", MCLocalized(@"管理已忽略图标", @"Manage Ignored Icons"), (unsigned long)self.preferences.ignoredKeys.count];
        NSMenuItem *ignoredMgrItem = [[NSMenuItem alloc] initWithTitle:manageIgnoredTitle action:@selector(openIgnoredIconsManager) keyEquivalent:@""];
        ignoredMgrItem.target = self; [menu addItem:ignoredMgrItem];
    }

    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *exportItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"导出布局备份...", @"Export Layout...") action:@selector(exportLayoutBackup) keyEquivalent:@""];
    exportItem.target = self; [menu addItem:exportItem];
    NSMenuItem *importItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"导入布局备份...", @"Import Layout...") action:@selector(importLayoutBackup) keyEquivalent:@""];
    importItem.target = self; [menu addItem:importItem];

    NSMenuItem *updateItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"检查更新...", @"Check for Updates...") action:@selector(checkForUpdates) keyEquivalent:@""];
    updateItem.target = self; [menu addItem:updateItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"退出 MenuCenter", @"Quit MenuCenter") action:@selector(quitApp) keyEquivalent:@"q"];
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
    self.preferences.hoverToOpen = !self.preferences.hoverToOpen;
    [self.preferences saveHoverToOpen];
}

- (void)togglePreferColorfulAppIcons {
    self.preferences.preferColorfulAppIcons = !self.preferences.preferColorfulAppIcons;
    [self.preferences savePreferColorfulAppIcons];
    [self captureAllIconsWhileVisibleAndOpenPanel:YES];
}

- (void)resetCustomOrder {
    [self.preferences.customOrder removeAllObjects];
    [self.preferences saveCustomOrder];
    NSMutableArray<MCMenuBarItem *> *sorted = [self.items mutableCopy];
    MCSortItems(sorted, self.preferences.customOrder);
    self.items = sorted;
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:YES];
}

- (void)selectAppearanceMode:(NSMenuItem *)sender {
    self.preferences.appearanceMode = sender.tag;
    [self.preferences saveAppearanceMode];
    [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
}

- (void)selectPanelOpacity:(NSMenuItem *)sender {
    NSNumber *val = sender.representedObject;
    if (![val isKindOfClass:[NSNumber class]]) return;
    self.preferences.panelOpacity = (CGFloat)[val doubleValue];
    [self.preferences savePanelOpacity];
    [self applyPanelTheme];
}

- (void)openHotKeyRecorder {
    [self closePanel];
    if (self.hotKeyRef) {
        UnregisterEventHotKey(self.hotKeyRef);
        self.hotKeyRef = NULL;
    }
    __weak typeof(self) weakSelf = self;
    [MCSettingsPanels showHotKeyRecorderWithPreferences:self.preferences
                                              onChanged:^(uint32_t code, uint32_t mods) {
        MCAppDelegate *s = weakSelf;
        if (!s) return;
        [s registerGlobalHotKey];
        if (!s.hotKeyRegistered) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = MCLocalized(@"快捷键已被占用", @"Shortcut Unavailable");
            alert.informativeText = [NSString stringWithFormat:MCLocalized(@"%@ 已被系统或其他应用占用，请更换其他组合键。", @"%@ is already in use by macOS or another app. Please choose a different shortcut."), MCHotKeyDisplayString(code, mods)];
            [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
            [alert runModal];
        }
    }
                                               onClosed:^{
        [weakSelf registerGlobalHotKey];
    }];
}

- (void)openIgnoredIconsManager {
    [self closePanel];
    __weak typeof(self) weakSelf = self;
    [MCSettingsPanels showIgnoredIconsManagerWithPreferences:self.preferences onChanged:^{
        MCAppDelegate *s = weakSelf;
        if (!s) return;
        [s.scanner scanAsyncOnScreen:[s activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
            MCAppDelegate *s2 = weakSelf;
            if (!s2) return;
            s2.items = items;
            if (s2.panel && s2.panel.isVisible) [s2 layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }];
    }];
}

- (void)exportLayoutBackup {
    [self closePanel];
    [NSApp activate];
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = @"menucenter-layout.json";
    panel.allowedContentTypes = @[];
    if ([panel runModal] != NSModalResponseOK || !panel.URL) return;
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:[self.preferences exportLayoutDictionary]
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&err];
    if (!data || ![data writeToURL:panel.URL options:NSDataWritingAtomic error:&err]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = MCLocalized(@"导出失败", @"Export Failed");
        alert.informativeText = err.localizedDescription ?: @"";
        [alert runModal];
    }
}

- (void)importLayoutBackup {
    [self closePanel];
    [NSApp activate];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    if ([panel runModal] != NSModalResponseOK || !panel.URL) return;
    NSError *err = nil;
    NSData *data = [NSData dataWithContentsOfURL:panel.URL options:0 error:&err];
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&err] : nil;
    if (![parsed isKindOfClass:[NSDictionary class]] || ![self.preferences importLayoutDictionary:parsed error:&err]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = MCLocalized(@"导入失败", @"Import Failed");
        alert.informativeText = err.localizedDescription ?: MCLocalized(@"无法读取备份文件。", @"Could not read backup file.");
        [alert runModal];
        return;
    }
    [self registerGlobalHotKey];
    [self applyPanelTheme];
    __weak typeof(self) weakSelf = self;
    [self.scanner scanAsyncOnScreen:[self activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
        MCAppDelegate *s = weakSelf;
        if (!s) return;
        s.items = items;
        [s openPanel];
    }];
}

- (void)restoreIgnoredItems {
    [self.preferences.ignoredKeys removeAllObjects];
    [self.preferences saveIgnoredKeys];
    __weak typeof(self) weakSelf = self;
    [self.scanner scanAsyncOnScreen:[self activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
        weakSelf.items = items;
        [weakSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
    }];
}

- (void)checkForUpdates {
    [self closePanel];
    [MCUpdater checkForUpdatesInteractive];
}

- (void)quitApp { [NSApp terminate:nil]; }

// MARK: - Trigger & Move Actions
- (void)triggerItem:(MCMenuBarItem *)item rightClick:(BOOL)isRight {
    [self closePanel];
    [self.triggerEngine cancelPendingRehide];
    BOOL hasAX = AXIsProcessTrusted();

    if (item.isOnScreen) {
        CGRect clickRect = item.frame;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            [weakSelf.triggerEngine performClickAtRect:clickRect rightClick:isRight restoreCursor:YES];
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
        [weakSelf.scanner scanAsyncOnScreen:[weakSelf activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
            MCAppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.items = items;
            MCMenuBarItem *target = item;
            for (MCMenuBarItem *m in items) {
                if ([m.stableKey isEqualToString:item.stableKey] || (item.windowID > 0 && m.windowID == item.windowID)) {
                    target = m; break;
                }
            }
            if (target.isOnScreen) {
                CGRect clickRect = target.frame;
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                    [strongSelf.triggerEngine performClickAtRect:clickRect rightClick:isRight restoreCursor:YES];
                });
                if (wasHiding) [strongSelf.triggerEngine scheduleSmartRehideForTargetPID:target.ownerPID];
            } else {
                BOOL axSucceeded = NO;
                if (hasAX && target.axElement) {
                    AXUIElementRef el = (__bridge AXUIElementRef)target.axElement;
                    AXUIElementSetMessagingTimeout(el, 0.20f);
                    CFStringRef action = isRight ? kAXShowMenuAction : kAXPressAction;
                    AXError err = AXUIElementPerformAction(el, action);
                    if (err != kAXErrorSuccess && isRight) err = AXUIElementPerformAction(el, kAXPressAction);
                    axSucceeded = (err == kAXErrorSuccess);
                }
                if (!axSucceeded) [strongSelf.triggerEngine activateOwningApp:target];
                if (wasHiding) [strongSelf.triggerEngine scheduleSmartRehideForTargetPID:target.ownerPID];
            }
        }];
    });
}

- (void)moveItem:(MCMenuBarItem *)item toOutsideMenuBar:(BOOL)showOutside {
    if (self.isMovingItem) return;
    [self closePanel];
    [self.triggerEngine cancelPendingRehide];
    if (!AXIsProcessTrusted()) {
        [self openPanel];
        return;
    }

    self.isMovingItem = YES;
    if (self.isHidingEnabled) self.spacerItem.length = 18.0;

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MCAppDelegate *s0 = weakSelf;
        if (!s0) return;
        NSScreen *active = [s0 activeMenuBarScreen];
        [s0.scanner scanAsyncOnScreen:active forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
            MCAppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.items = items;
            MCMenuBarItem *target = item;
            for (MCMenuBarItem *m in items) {
                if ([m.stableKey isEqualToString:item.stableKey] || (item.windowID > 0 && m.windowID == item.windowID)) {
                    target = m; break;
                }
            }
            NSScreen *scr = [strongSelf activeMenuBarScreen];
            CGFloat screenMinX = scr ? scr.frame.origin.x : 0.0;
            CGFloat screenMaxX = scr ? NSMaxX(scr.frame) : 1440.0;
            NSRect auxLeft = scr ? scr.auxiliaryTopLeftArea : NSZeroRect;
            NSRect auxRight = scr ? scr.auxiliaryTopRightArea : NSZeroRect;
            CGRect fromRect = target.frame;
            BOOL inNotch = (!NSIsEmptyRect(auxLeft) && !NSIsEmptyRect(auxRight) &&
                            NSMaxX(auxLeft) < NSMinX(auxRight) &&
                            CGRectGetMaxX(fromRect) > NSMaxX(auxLeft) + 1.0 &&
                            CGRectGetMinX(fromRect) < NSMinX(auxRight) - 1.0);
            BOOL fromReachable = (target.isOnScreen && fromRect.size.width > 0.0 && !inNotch &&
                                  CGRectGetMinX(fromRect) >= screenMinX &&
                                  CGRectGetMaxX(fromRect) <= screenMaxX);

            NSWindow *spacerWin = strongSelf.spacerItem.button.window;
            NSWindow *triggerWin = strongSelf.triggerItem.button.window;
            if (!fromReachable || !spacerWin || !triggerWin) {
                [strongSelf updateSpacerLength];
                strongSelf.isMovingItem = NO;
                if (!fromReachable) {
                    [NSApp activate];
                    NSAlert *alert = [[NSAlert alloc] init];
                    alert.messageText = MCLocalized(@"无法移动此图标", @"Cannot Move Icon");
                    alert.informativeText = MCLocalized(@"该图标当前仍被刘海或屏幕边缘遮挡，请先临时隐藏部分图标后再重试。", @"This icon is still obscured by the notch or screen edge even when expanded.");
                    [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
                    [alert runModal];
                }
                return;
            }

            NSRect spacerFrame = spacerWin.frame;
            NSRect triggerFrame = triggerWin.frame;
            NSScreen *primaryScreen = [NSScreen screens].firstObject ?: scr;
            CGFloat primaryH = primaryScreen ? primaryScreen.frame.size.height : 982.0;
            CGFloat spacerMidY = primaryH - NSMidY(spacerFrame);
            CGFloat rawTargetX = showOutside ? (NSMinX(triggerFrame) - 2.0) : (NSMinX(spacerFrame) - 28.0);
            CGFloat targetX = MIN(MAX(rawTargetX, screenMinX + 8.0), screenMaxX - 8.0);
            if (!showOutside && targetX >= NSMinX(spacerFrame) - 4.0) {
                [strongSelf updateSpacerLength];
                strongSelf.isMovingItem = NO;
                return;
            }
            CGPoint fromPt = CGPointMake(CGRectGetMidX(fromRect), CGRectGetMidY(fromRect));
            CGPoint toPt = CGPointMake(targetX, spacerMidY);

            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                [strongSelf.triggerEngine performCommandDragFrom:fromPt to:toPt];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    MCAppDelegate *s2 = weakSelf;
                    if (!s2) return;
                    [s2 updateSpacerLength];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        MCAppDelegate *s3 = weakSelf;
                        if (!s3) return;
                        s3.isMovingItem = NO;
                        [s3 openPanel];
                    });
                });
            });
        }];
    });
}

@end
