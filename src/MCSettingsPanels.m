#import "MCSettingsPanels.h"
#import <Carbon/Carbon.h>
#import "MCCommon.h"
#import "MCViews.h"

@interface MCHotKeyCaptureView : NSView
@property (nonatomic, assign) uint32_t capturedKeyCode;
@property (nonatomic, assign) uint32_t capturedModifiers;
@property (nonatomic, assign) BOOL isRecording;
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, strong) NSTextField *subLabel;
@property (nonatomic, copy, nullable) void (^onCaptured)(uint32_t keyCode, uint32_t modifiers);
- (void)startRecording;
- (void)stopRecordingWithDisplayText:(nullable NSString *)text hint:(nullable NSString *)hint;
- (BOOL)handleKeyEvent:(NSEvent *)event;
- (void)handleFlagsChanged:(NSEvent *)event;
@end

@implementation MCHotKeyCaptureView

- (instancetype)initWithFrame:(NSRect)frameRect keyCode:(uint32_t)keyCode modifiers:(uint32_t)modifiers {
    self = [super initWithFrame:frameRect];
    if (self) {
        _capturedKeyCode = keyCode;
        _capturedModifiers = modifiers;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 10.0;
        self.layer.borderWidth = 1.5;

        _label = [NSTextField labelWithString:MCHotKeyDisplayString(keyCode, modifiers)];
        _label.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
        _label.alignment = NSTextAlignmentCenter;
        _label.frame = NSMakeRect(8, frameRect.size.height - 32, frameRect.size.width - 16, 24);
        [self addSubview:_label];

        _subLabel = [NSTextField labelWithString:@""];
        _subLabel.font = [NSFont systemFontOfSize:10.5];
        _subLabel.textColor = [NSColor secondaryLabelColor];
        _subLabel.alignment = NSTextAlignmentCenter;
        _subLabel.frame = NSMakeRect(8, 7, frameRect.size.width - 16, 15);
        [self addSubview:_subLabel];

        [self updateVisualStateWithHint:nil];
    }
    return self;
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent * __unused)event { return YES; }

- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
}

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    return NSPointInRect(local, self.bounds) ? self : nil;
}

- (void)updateVisualStateWithHint:(nullable NSString *)hint {
    if (self.isRecording) {
        self.layer.borderColor = [[NSColor controlAccentColor] colorWithAlphaComponent:0.95].CGColor;
        self.layer.backgroundColor = [[NSColor controlAccentColor] colorWithAlphaComponent:0.14].CGColor;
        self.subLabel.stringValue = hint ?: MCLocalized(@"正在录制：请直接按下组合键（Esc 取消）", @"Recording: press shortcut (Esc cancels)");
    } else {
        self.layer.borderColor = [[NSColor separatorColor] colorWithAlphaComponent:0.85].CGColor;
        self.layer.backgroundColor = [[NSColor controlBackgroundColor] colorWithAlphaComponent:0.85].CGColor;
        self.subLabel.stringValue = hint ?: MCLocalized(@"点击此处或下方「录制」重新设置", @"Click here or Record to change");
    }
}

- (void)startRecording {
    self.isRecording = YES;
    self.label.stringValue = MCLocalized(@"请按下快捷键…", @"Press Shortcut…");
    if (self.window) [self.window makeFirstResponder:self];
    [self updateVisualStateWithHint:nil];
}

- (void)stopRecordingWithDisplayText:(nullable NSString *)text hint:(nullable NSString *)hint {
    self.isRecording = NO;
    self.label.stringValue = text ?: MCHotKeyDisplayString(self.capturedKeyCode, self.capturedModifiers);
    [self updateVisualStateWithHint:hint];
}

- (void)mouseDown:(NSEvent * __unused)event {
    [self startRecording];
}

- (uint32_t)carbonModifiersFromEvent:(NSEvent *)event {
    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    uint32_t carbon = 0;
    if (flags & NSEventModifierFlagControl) carbon |= controlKey;
    if (flags & NSEventModifierFlagOption)  carbon |= optionKey;
    if (flags & NSEventModifierFlagShift)   carbon |= shiftKey;
    if (flags & NSEventModifierFlagCommand) carbon |= cmdKey;
    return carbon;
}

- (void)handleFlagsChanged:(NSEvent *)event {
    if (!self.isRecording) return;
    uint32_t carbon = [self carbonModifiersFromEvent:event];
    if (carbon == 0) {
        self.label.stringValue = MCLocalized(@"请按下快捷键…", @"Press Shortcut…");
        return;
    }
    NSMutableString *preview = [NSMutableString string];
    if (carbon & controlKey) [preview appendString:@"⌃"];
    if (carbon & optionKey)  [preview appendString:@"⌥"];
    if (carbon & shiftKey)   [preview appendString:@"⇧"];
    if (carbon & cmdKey)     [preview appendString:@"⌘"];
    [preview appendString:@"…"];
    self.label.stringValue = preview;
}

- (BOOL)handleKeyEvent:(NSEvent *)event {
    uint32_t keyCode = (uint32_t)event.keyCode;
    if (keyCode == 53) { // Escape
        if (self.isRecording) {
            [self stopRecordingWithDisplayText:nil hint:nil];
        } else {
            [self.window close];
        }
        return YES;
    }
    if (!self.isRecording) return NO;

    uint32_t carbon = [self carbonModifiersFromEvent:event];
    BOOL hasPrimaryMod = ((carbon & (cmdKey | optionKey | controlKey)) != 0);
    BOOL isFunctionKey = (keyCode >= 96 && keyCode <= 122);
    if (!hasPrimaryMod && !isFunctionKey) {
        self.label.stringValue = MCLocalized(@"需包含 ⌘ / ⌥ / ⌃ 或 F1–F12", @"Use ⌘ / ⌥ / ⌃ or F1–F12");
        return YES;
    }
    self.capturedKeyCode = keyCode;
    self.capturedModifiers = carbon;
    [self stopRecordingWithDisplayText:MCHotKeyDisplayString(keyCode, carbon)
                                  hint:MCLocalized(@"已捕获，点击「保存」生效", @"Captured — click Save to apply")];
    if (self.onCaptured) self.onCaptured(keyCode, carbon);
    return YES;
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.isRecording) return [self handleKeyEvent:event];
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    if (![self handleKeyEvent:event]) [super keyDown:event];
}

- (void)flagsChanged:(NSEvent *)event {
    [self handleFlagsChanged:event];
}

@end

@interface MCIgnoredRowHandler : NSObject
@property (nonatomic, strong) MCPreferences *preferences;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy) void (^onChanged)(void);
- (void)restoreOne:(id)sender;
- (void)restoreAll:(id)sender;
@end

@implementation MCIgnoredRowHandler
- (void)restoreOne:(id __unused)sender {
    [self.preferences.ignoredKeys removeObject:self.key];
    [self.preferences saveIgnoredKeys];
    if (self.onChanged) self.onChanged();
    [self.window close];
    if (self.preferences.ignoredKeys.count > 0) {
        [MCSettingsPanels showIgnoredIconsManagerWithPreferences:self.preferences onChanged:self.onChanged];
    }
}
- (void)restoreAll:(id __unused)sender {
    [self.preferences.ignoredKeys removeAllObjects];
    [self.preferences saveIgnoredKeys];
    if (self.onChanged) self.onChanged();
    [self.window close];
}
@end

@interface MCHotKeySaveHandler : NSObject
@property (nonatomic, strong) MCPreferences *preferences;
@property (nonatomic, strong) MCHotKeyCaptureView *captureView;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, copy) void (^onChanged)(uint32_t keyCode, uint32_t carbonModifiers);
- (void)record:(id)sender;
- (void)save:(id)sender;
- (void)resetDefault:(id)sender;
- (void)cancel:(id)sender;
@end

@implementation MCHotKeySaveHandler
- (void)record:(id __unused)sender {
    [self.captureView startRecording];
}
- (void)save:(id __unused)sender {
    self.preferences.hotKeyCode = self.captureView.capturedKeyCode;
    self.preferences.hotKeyCarbonModifiers = self.captureView.capturedModifiers;
    [self.preferences saveHotKey];
    if (self.onChanged) self.onChanged(self.preferences.hotKeyCode, self.preferences.hotKeyCarbonModifiers);
    [self.window close];
}
- (void)resetDefault:(id __unused)sender {
    self.captureView.capturedKeyCode = kVK_ANSI_M;
    self.captureView.capturedModifiers = optionKey;
    [self.captureView stopRecordingWithDisplayText:MCHotKeyDisplayString(kVK_ANSI_M, optionKey)
                                              hint:MCLocalized(@"已恢复默认，点击「保存」生效", @"Reset to default — click Save")];
}
- (void)cancel:(id __unused)sender {
    [self.window close];
}
@end

@implementation MCSettingsPanels

static NSMutableArray<id> *sActiveHandlers = nil;

+ (void)retainHandler:(id)handler forWindow:(NSWindow *)window {
    if (!sActiveHandlers) sActiveHandlers = [NSMutableArray array];
    [sActiveHandlers addObject:handler];
    __block id observer = nil;
    observer = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                               object:window
                                                                queue:[NSOperationQueue mainQueue]
                                                           usingBlock:^(NSNotification * __unused note) {
        [sActiveHandlers removeObject:handler];
        if (observer) {
            [[NSNotificationCenter defaultCenter] removeObserver:observer];
            observer = nil;
        }
    }];
}

+ (void)showIgnoredIconsManagerWithPreferences:(MCPreferences *)preferences
                                     onChanged:(void (^)(void))onChanged {
    [NSApp activate];
    NSArray<NSString *> *keys = [preferences.ignoredKeys.allObjects sortedArrayUsingSelector:@selector(compare:)];
    CGFloat w = 420.0;
    CGFloat rowH = 34.0;
    CGFloat listH = keys.count > 0 ? MIN((CGFloat)keys.count * rowH + 8.0, 260.0) : 64.0;
    CGFloat h = 58.0 + listH + 54.0;

    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = MCLocalized(@"管理已忽略图标", @"Manage Ignored Icons");
    win.releasedWhenClosed = NO;
    [win center];

    NSView *content = win.contentView;
    NSTextField *header = [NSTextField labelWithString:MCLocalized(@"点击单个图标右侧「恢复」即可重新显示在面板中：", @"Click Restore next to an item to show it again:")];
    header.font = [NSFont systemFontOfSize:12];
    header.textColor = [NSColor secondaryLabelColor];
    header.frame = NSMakeRect(16, h - 42, w - 32, 20);
    [content addSubview:header];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(16, 52, w - 32, listH)];
    scroll.hasVerticalScroller = NO;
    scroll.borderType = NSBezelBorder;
    CGFloat docH = MAX(listH, keys.count * rowH + 8.0);
    MCFlippedView *doc = [[MCFlippedView alloc] initWithFrame:NSMakeRect(0, 0, w - 36, docH)];
    scroll.documentView = doc;
    [content addSubview:scroll];

    if (keys.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:MCLocalized(@"当前没有已忽略的图标", @"No ignored icons")];
        empty.alignment = NSTextAlignmentCenter;
        empty.textColor = [NSColor secondaryLabelColor];
        empty.frame = NSMakeRect(0, 22, w - 36, 20);
        [doc addSubview:empty];
    } else {
        for (NSUInteger i = 0; i < keys.count; i++) {
            NSString *key = keys[i];
            CGFloat y = 4.0 + i * rowH;
            NSTextField *lbl = [NSTextField labelWithString:key];
            lbl.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
            lbl.lineBreakMode = NSLineBreakByTruncatingMiddle;
            lbl.frame = NSMakeRect(10, y + 8, w - 126, 18);
            [doc addSubview:lbl];

            MCIgnoredRowHandler *handler = [[MCIgnoredRowHandler alloc] init];
            handler.preferences = preferences;
            handler.key = key;
            handler.window = win;
            handler.onChanged = onChanged;
            [self retainHandler:handler forWindow:win];

            NSButton *btn = [NSButton buttonWithTitle:MCLocalized(@"恢复", @"Restore") target:handler action:@selector(restoreOne:)];
            btn.frame = NSMakeRect(w - 110, y + 4, 64, 24);
            [doc addSubview:btn];
        }
    }

    if (keys.count > 0) {
        MCIgnoredRowHandler *allHandler = [[MCIgnoredRowHandler alloc] init];
        allHandler.preferences = preferences;
        allHandler.window = win;
        allHandler.onChanged = onChanged;
        [self retainHandler:allHandler forWindow:win];
        NSButton *allBtn = [NSButton buttonWithTitle:MCLocalized(@"全部恢复", @"Restore All") target:allHandler action:@selector(restoreAll:)];
        allBtn.frame = NSMakeRect(16, 14, 96, 26);
        [content addSubview:allBtn];
    }

    NSButton *closeBtn = [NSButton buttonWithTitle:MCLocalized(@"完成", @"Done") target:win action:@selector(close)];
    closeBtn.keyEquivalent = @"\r";
    closeBtn.frame = NSMakeRect(w - 92, 14, 76, 26);
    [content addSubview:closeBtn];

    [win makeKeyAndOrderFront:nil];
}

+ (void)showHotKeyRecorderWithPreferences:(MCPreferences *)preferences
                                onChanged:(void (^)(uint32_t keyCode, uint32_t carbonModifiers))onChanged
                                 onClosed:(void (^ _Nullable)(void))onClosed {
    CGFloat w = 382.0, h = 178.0;
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                                styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.title = MCLocalized(@"设置全局快捷键", @"Global Hotkey");
    win.releasedWhenClosed = NO;
    win.hidesOnDeactivate = NO;
    win.level = NSFloatingWindowLevel;
    win.collectionBehavior = (NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary);
    [win center];

    NSView *content = win.contentView;
    NSTextField *hint = [NSTextField labelWithString:MCLocalized(@"点击「录制」或输入框，再按下组合键（需含 ⌘ / ⌥ / ⌃ 或 F1–F12）：", @"Click Record or the box, then press a shortcut (⌘ / ⌥ / ⌃ or F1–F12):")];
    hint.font = [NSFont systemFontOfSize:11.5];
    hint.textColor = [NSColor secondaryLabelColor];
    hint.lineBreakMode = NSLineBreakByWordWrapping;
    hint.frame = NSMakeRect(18, h - 46, w - 36, 28);
    [content addSubview:hint];

    MCHotKeyCaptureView *cap = [[MCHotKeyCaptureView alloc] initWithFrame:NSMakeRect(18, 60, w - 36, 60)
                                                                  keyCode:preferences.hotKeyCode
                                                                modifiers:preferences.hotKeyCarbonModifiers];
    [content addSubview:cap];

    MCHotKeySaveHandler *handler = [[MCHotKeySaveHandler alloc] init];
    handler.preferences = preferences;
    handler.captureView = cap;
    handler.window = win;
    handler.onChanged = onChanged;
    [self retainHandler:handler forWindow:win];

    __weak MCHotKeyCaptureView *weakCap = cap;
    __weak NSWindow *weakWin = win;
    id keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskKeyDown | NSEventMaskFlagsChanged) handler:^NSEvent * _Nullable(NSEvent *event) {
        MCHotKeyCaptureView *c = weakCap;
        NSWindow *wRef = weakWin;
        if (!c || !wRef || !wRef.isVisible || !c.isRecording) return event;
        if (event.window && event.window != wRef) return event;
        if (event.type == NSEventTypeFlagsChanged) {
            [c handleFlagsChanged:event];
            return event;
        }
        if ([c handleKeyEvent:event]) return nil;
        return event;
    }];

    __block id closeObs = nil;
    closeObs = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                                 object:win
                                                                  queue:[NSOperationQueue mainQueue]
                                                             usingBlock:^(NSNotification * __unused note) {
        if (keyMonitor) [NSEvent removeMonitor:keyMonitor];
        if (closeObs) {
            [[NSNotificationCenter defaultCenter] removeObserver:closeObs];
            closeObs = nil;
        }
        if (onClosed) onClosed();
    }];

    NSButton *recordBtn = [NSButton buttonWithTitle:MCLocalized(@"录制", @"Record") target:handler action:@selector(record:)];
    recordBtn.frame = NSMakeRect(18, 16, 66, 28);
    [content addSubview:recordBtn];

    NSButton *resetBtn = [NSButton buttonWithTitle:MCLocalized(@"默认 ⌥M", @"Default ⌥M") target:handler action:@selector(resetDefault:)];
    resetBtn.frame = NSMakeRect(90, 16, 86, 28);
    [content addSubview:resetBtn];

    NSButton *cancelBtn = [NSButton buttonWithTitle:MCLocalized(@"取消", @"Cancel") target:handler action:@selector(cancel:)];
    cancelBtn.frame = NSMakeRect(w - 164, 16, 70, 28);
    [content addSubview:cancelBtn];

    NSButton *saveBtn = [NSButton buttonWithTitle:MCLocalized(@"保存", @"Save") target:handler action:@selector(save:)];
    saveBtn.keyEquivalent = @"\r";
    saveBtn.frame = NSMakeRect(w - 88, 16, 70, 28);
    [content addSubview:saveBtn];

    // Defer activation until NSMenu dismissal unwinds on accessory apps
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSRunningApplication currentApplication] activateWithOptions:0];
        [NSApp activate];
        [win makeKeyAndOrderFront:nil];
        [cap startRecording];
    });
}

@end
