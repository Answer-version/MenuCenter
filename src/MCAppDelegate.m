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
    self.triggerEngine.activeScreenProvider = ^NSScreen * _Nullable {
        return [weakSelf activeMenuBarScreen];
    };
    self.triggerEngine.onRequestRehide = ^{
        weakSelf.isHidingEnabled = YES;
        [weakSelf updateSpacerLength];
    };

    [self setupTriggerItem];
    [self setupSpacerItem];
    [self registerGlobalHotKey];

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

- (void)registerGlobalHotKey {
    EventTypeSpec eventType = { kEventClassKeyboard, kEventHotKeyPressed };
    OSStatus handlerStatus = InstallApplicationEventHandler(&MCHotKeyHandler, 1, &eventType, (__bridge void *)self, &_hotKeyHandlerRef);
    if (handlerStatus != noErr) {
        NSLog(@"[MenuCenter] Failed to install hotkey handler: %d", (int)handlerStatus);
        return;
    }
    EventHotKeyID hotKeyID = { 'MCTR', 1 };
    OSStatus regStatus = RegisterEventHotKey(kVK_ANSI_M, optionKey, hotKeyID, GetApplicationEventTarget(), 0, &_hotKeyRef);
    if (regStatus != noErr) {
        NSLog(@"[MenuCenter] Global hotkey Option+M registration failed: %d", (int)regStatus);
    }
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
        weakSelf.items = items;
        NSArray<MCMenuBarItem *> *needed = [weakSelf.iconService itemsNeedingLiveCaptureFrom:items preferColorfulAppIcons:weakSelf.preferences.preferColorfulAppIcons];
        if (needed.count > 0 && CGPreflightScreenCaptureAccess()) {
            [weakSelf captureAllIconsWhileVisibleAndOpenPanel:NO];
        } else if (weakSelf.panel && weakSelf.panel.isVisible && !weakSelf.isDraggingAnyTile) {
            [weakSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        }
    }];
}

- (void)appDidTerminate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app) [self.scanner removeKnownPID:app.processIdentifier];
}

- (void)appDidLaunch:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t launchedPID = app.processIdentifier;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf.scanner probeLaunchedPID:launchedPID onDetected:^{
            [weakSelf.scanner scanAsyncOnScreen:[weakSelf activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
                weakSelf.items = items;
                NSMutableArray<MCMenuBarItem *> *missing = [NSMutableArray array];
                for (MCMenuBarItem *m in [weakSelf.iconService itemsNeedingLiveCaptureFrom:items preferColorfulAppIcons:weakSelf.preferences.preferColorfulAppIcons]) {
                    if (!weakSelf.iconService.liveIconCache[m.stableKey]) [missing addObject:m];
                }
                if (missing.count > 0) {
                    [weakSelf.iconService captureIconsForItems:missing preferColorfulAppIcons:weakSelf.preferences.preferColorfulAppIcons completion:nil];
                }
            }];
        }];
    });
}

- (void)captureAllIconsWhileVisibleAndOpenPanel:(BOOL)shouldOpen {
    NSArray<MCMenuBarItem *> *targets = [self.iconService itemsNeedingLiveCaptureFrom:self.items preferColorfulAppIcons:self.preferences.preferColorfulAppIcons];
    if (!CGPreflightScreenCaptureAccess() || targets.count == 0) {
        if (shouldOpen) [self openPanel];
        else if (self.panel && self.panel.isVisible && !self.isDraggingAnyTile) [self layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
        return;
    }

    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) self.spacerItem.length = 18.0;

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf.scanner scanAsyncOnScreen:[weakSelf activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
            weakSelf.items = items;
            [weakSelf.iconService captureIconsForItems:items preferColorfulAppIcons:weakSelf.preferences.preferColorfulAppIcons completion:^{
                if (restoreHiding) weakSelf.spacerItem.length = [weakSelf computedHideSpacerLength];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf.iconService applyCachedLiveIconsToItems:weakSelf.items preferColorfulAppIcons:weakSelf.preferences.preferColorfulAppIcons];
                    if (shouldOpen) [weakSelf openPanel];
                    else if (weakSelf.panel && weakSelf.panel.isVisible && !weakSelf.isDraggingAnyTile) [weakSelf layoutPanelAndRebuildGridWithWidth:344.0 resetScroll:NO];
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
    scrollView.hasVerticalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.scrollerStyle = NSScrollerStyleOverlay;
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

- (void)layoutPanelAndRebuildGridWithWidth:(CGFloat)width resetScroll:(BOOL)resetScroll {
    [self ensurePanelShellWithWidth:width];

    CGFloat pad = 14.0, innerW = width - pad * 2;
    BOOL hasAX = AXIsProcessTrusted();
    BOOL hasScreenCap = CGPreflightScreenCaptureAccess();
    NSPoint prevScroll = self.gridScrollView.contentView.bounds.origin;

    self.toggleBadge.layer.backgroundColor = self.isHidingEnabled ? [NSColor controlAccentColor].CGColor : [[NSColor labelColor] colorWithAlphaComponent:0.14].CGColor;
    self.toggleEyeIcon.image = [NSImage imageWithSystemSymbolName:(self.isHidingEnabled ? @"eye.slash.fill" : @"eye.fill") accessibilityDescription:nil];
    self.toggleEyeIcon.contentTintColor = self.isHidingEnabled ? [NSColor whiteColor] : [NSColor labelColor];
    self.toggleSubLabel.stringValue = self.isHidingEnabled ? MCLocalized(@"已自动隐藏 · ⌥M", @"Auto-Hidden · ⌥M") : MCLocalized(@"全部展开 · ⌥M", @"Expanded · ⌥M");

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

    __weak typeof(self) weakSelf = self;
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

            MCGlassPillButton *tile = [[MCGlassPillButton alloc] initWithFrame:tileFrame radius:20.0];
            tile.isDraggable = YES;
            tile.toolTip = [NSString stringWithFormat:@"%@ (%@)", item.displayName, MCLocalized(@"左键打开 / 拖动排序 / 右键更多", @"Click / Drag / Right-click")];
            tile.onClick = ^{ [weakSelf triggerItem:item rightClick:NO]; };
            __weak MCGlassPillButton *weakTile = tile;
            tile.onRightClick = ^(NSEvent *event) { [weakSelf showContextMenuForItem:item inView:weakTile event:event]; };
            tile.onDragMoved = ^(NSPoint centerPt) {
                MCAppDelegate *strongSelf = weakSelf;
                MCGlassPillButton *strongTile = weakTile;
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
        for (MCMenuBarItem *m in [strongSelf.iconService itemsNeedingLiveCaptureFrom:strongSelf.items preferColorfulAppIcons:strongSelf.preferences.preferColorfulAppIcons]) {
            if (!strongSelf.iconService.liveIconCache[m.stableKey] && m.isOnScreen) [missingOnScreen addObject:m];
        }
        if (missingOnScreen.count > 0) {
            [strongSelf.iconService captureIconsForItems:missingOnScreen preferColorfulAppIcons:strongSelf.preferences.preferColorfulAppIcons completion:^{
                MCAppDelegate *s2 = weakSelf;
                if (!s2 || !s2.panel || !s2.panel.isVisible || s2.isDraggingAnyTile) return;
                [s2.iconService applyCachedLiveIconsToItems:s2.items preferColorfulAppIcons:s2.preferences.preferColorfulAppIcons];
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

// MARK: - Search Delegate
- (void)controlTextDidChange:(NSNotification *)obj {
    NSTextField *tf = obj.object;
    NSTextView *editor = (NSTextView *)[tf currentEditor];
    if (editor && [editor hasMarkedText]) return;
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

// MARK: - Drag Commit & Menus
- (void)commitLiveOrderDraggedItem:(MCMenuBarItem *)draggedItem finalIndex:(NSUInteger)finalIdx {
    BOOL changedPin = NO;
    if (finalIdx != NSNotFound && self.liveItems.count > 1) {
        BOOL neighborPinned = NO;
        if (finalIdx > 0 && self.liveItems[finalIdx - 1].isPinned) neighborPinned = YES;
        if (finalIdx + 1 < self.liveItems.count && self.liveItems[finalIdx + 1].isPinned) neighborPinned = YES;
        if (finalIdx == 0 && self.liveItems.count > 1 && self.liveItems[1].isPinned && !draggedItem.isPinned) neighborPinned = YES;
        if (finalIdx + 1 < self.liveItems.count && !self.liveItems[finalIdx + 1].isPinned &&
            (finalIdx == 0 || !self.liveItems[finalIdx - 1].isPinned) && draggedItem.isPinned) {
            neighborPinned = NO;
        }
        if (neighborPinned && !draggedItem.isPinned) {
            draggedItem.isPinned = YES;
            [self.preferences.pinnedKeys addObject:draggedItem.stableKey];
            changedPin = YES;
        } else if (!neighborPinned && draggedItem.isPinned) {
            draggedItem.isPinned = NO;
            [self.preferences.pinnedKeys removeObject:draggedItem.stableKey];
            changedPin = YES;
        }
        if (changedPin) [self.preferences savePinnedKeys];
    }

    NSMutableArray<NSString *> *order = [NSMutableArray arrayWithCapacity:self.liveItems.count];
    for (MCMenuBarItem *m in self.liveItems) [order addObject:m.stableKey];
    for (NSString *k in self.preferences.customOrder) {
        if (![order containsObject:k]) [order addObject:k];
    }
    self.preferences.customOrder = order;
    [self.preferences saveCustomOrder];

    if (changedPin) {
        NSMutableArray<MCMenuBarItem *> *sorted = [self.items mutableCopy];
        MCSortItems(sorted, self.preferences.customOrder);
        self.items = sorted;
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

    if (item.bundleID.length > 0 && ![item.bundleID isEqualToString:@"com.apple.controlcenter"]) {
        NSMenuItem *openAppItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"直接打开应用窗口", @"Open App Window") action:@selector(menuOpenApp:) keyEquivalent:@""];
        openAppItem.target = self; openAppItem.representedObject = item; [menu addItem:openAppItem];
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

- (void)menuIgnoreItem:(NSMenuItem *)sender {
    MCMenuBarItem *item = sender.representedObject;
    if (!item) return;
    [self.preferences.ignoredKeys addObject:item.stableKey];
    [self.preferences saveIgnoredKeys];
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

    if (self.preferences.customOrder.count > 0) {
        NSMenuItem *resetOrderItem = [[NSMenuItem alloc] initWithTitle:MCLocalized(@"重置图标排序", @"Reset Icon Order") action:@selector(resetCustomOrder) keyEquivalent:@""];
        resetOrderItem.target = self; [menu addItem:resetOrderItem];
    }
    if (self.preferences.ignoredKeys.count > 0) {
        NSString *restoreTitle = [NSString stringWithFormat:@"%@ (%lu)", MCLocalized(@"恢复已忽略图标", @"Restore Ignored Icons"), (unsigned long)self.preferences.ignoredKeys.count];
        NSMenuItem *restoreItem = [[NSMenuItem alloc] initWithTitle:restoreTitle action:@selector(restoreIgnoredItems) keyEquivalent:@""];
        restoreItem.target = self; [menu addItem:restoreItem];
    }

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

    if (item.isOnScreen && item.frame.origin.x >= 0) {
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
            if (target.isOnScreen && target.frame.origin.x >= 0) {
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
    [self closePanel];
    [self.triggerEngine cancelPendingRehide];
    if (!AXIsProcessTrusted()) {
        [self openPanel];
        return;
    }

    BOOL restoreHiding = self.isHidingEnabled;
    if (restoreHiding) self.spacerItem.length = 18.0;

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf.scanner scanAsyncOnScreen:[weakSelf activeMenuBarScreen] forceFullProbe:NO completion:^(NSArray<MCMenuBarItem *> *items) {
            MCAppDelegate *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.items = items;
            CGRect fromRect = item.frame;
            for (MCMenuBarItem *m in items) {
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
                    [strongSelf.triggerEngine performCommandDragFrom:fromPt to:toPt];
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

@end
