#import "MCTriggerEngine.h"
#import <CoreGraphics/CoreGraphics.h>
#import "MCCommon.h"

@interface MCTriggerEngine ()
@property (nonatomic, strong, nullable) id rehideClickMonitor;
@property (nonatomic, strong, nullable) dispatch_block_t autoRehideFallback;
@property (nonatomic, assign) pid_t activeRehideTargetPID;
@end

@implementation MCTriggerEngine

- (BOOL)activateOwningApp:(MCMenuBarItem *)item {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:item.ownerPID];
    if (app && !MCIsSystemMenuHostBundleID(app.bundleIdentifier ?: @"")) {
        if (app.bundleURL) {
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            cfg.activates = YES;
            [[NSWorkspace sharedWorkspace] openApplicationAtURL:app.bundleURL configuration:cfg completionHandler:nil];
        }
        return [app activateWithOptions:0];
    }
    if (item.bundleID.length > 0 && !MCIsSystemMenuHostBundleID(item.bundleID)) {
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
    if (move && down && up) {
        CGEventPost(kCGHIDEventTap, move); usleep(20000);
        CGEventPost(kCGHIDEventTap, down); usleep(30000);
        CGEventPost(kCGHIDEventTap, up);
    }
    if (move) CFRelease(move);
    if (down) CFRelease(down);
    if (up) CFRelease(up);

    if (restoreCursor) {
        usleep(40000);
        CGEventRef restore = CGEventCreateMouseEvent(source, kCGEventMouseMoved, originalPos, kCGMouseButtonLeft);
        if (restore) {
            CGEventPost(kCGHIDEventTap, restore);
            CFRelease(restore);
        }
    }
    CFRelease(source);
}

- (void)performCommandDragFrom:(CGPoint)fromPt to:(CGPoint)toPt {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) return;
    CGEventRef origEvt = CGEventCreate(source);
    CGPoint originalPos = origEvt ? CGEventGetLocation(origEvt) : fromPt;
    if (origEvt) CFRelease(origEvt);

    CGEventRef moveStart = CGEventCreateMouseEvent(source, kCGEventMouseMoved, fromPt, kCGMouseButtonLeft);
    if (moveStart) { CGEventPost(kCGHIDEventTap, moveStart); CFRelease(moveStart); }
    usleep(25000);
    CGEventRef cmdDown = CGEventCreateKeyboardEvent(source, (CGKeyCode)55, true);
    if (cmdDown) { CGEventSetFlags(cmdDown, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, cmdDown); CFRelease(cmdDown); }
    usleep(30000);
    CGEventRef down = CGEventCreateMouseEvent(source, kCGEventLeftMouseDown, fromPt, kCGMouseButtonLeft);
    if (down) { CGEventSetFlags(down, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, down); CFRelease(down); }
    usleep(45000);
    int steps = 16;
    for (int i = 1; i <= steps; i++) {
        CGFloat t = (CGFloat)i / (CGFloat)steps;
        CGPoint cur = CGPointMake(fromPt.x + (toPt.x - fromPt.x) * t, fromPt.y + (toPt.y - fromPt.y) * t);
        CGEventRef drag = CGEventCreateMouseEvent(source, kCGEventLeftMouseDragged, cur, kCGMouseButtonLeft);
        if (drag) { CGEventSetFlags(drag, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, drag); CFRelease(drag); }
        usleep(14000);
    }
    usleep(80000);
    CGEventRef up = CGEventCreateMouseEvent(source, kCGEventLeftMouseUp, toPt, kCGMouseButtonLeft);
    if (up) { CGEventSetFlags(up, kCGEventFlagMaskCommand); CGEventPost(kCGHIDEventTap, up); CFRelease(up); }
    usleep(25000);
    CGEventRef cmdUp = CGEventCreateKeyboardEvent(source, (CGKeyCode)55, false);
    if (cmdUp) { CGEventPost(kCGHIDEventTap, cmdUp); CFRelease(cmdUp); }
    usleep(20000);

    CGEventRef restoreMove = CGEventCreateMouseEvent(source, kCGEventMouseMoved, originalPos, kCGMouseButtonLeft);
    if (restoreMove) { CGEventPost(kCGHIDEventTap, restoreMove); CFRelease(restoreMove); }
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
        if (layer < 25 || layer > 102) continue;
        CGRect r = CGRectZero;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], &r)) continue;
        CGFloat minH = (layer >= 100) ? 20.0 : 48.0;
        if (r.size.height <= minH) continue;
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

- (void)scheduleSmartRehideForTargetPID:(pid_t)targetPID {
    [self cancelPendingRehide];
    self.activeRehideTargetPID = targetPID;
    __weak typeof(self) weakSelf = self;
    self.rehideClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent * __unused event) {
        MCTriggerEngine *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSPoint loc = [NSEvent mouseLocation];
        NSScreen *scr = strongSelf.activeScreenProvider ? strongSelf.activeScreenProvider() : [NSScreen mainScreen];
        CGFloat topY = scr ? NSMaxY(scr.frame) : 900.0;
        BOOL inMenuBarStrip = scr ? (loc.x >= NSMinX(scr.frame) && loc.x <= NSMaxX(scr.frame) && loc.y >= topY - 40.0) : (loc.y >= topY - 40.0);
        if (inMenuBarStrip) return;

        CGFloat primaryH = [NSScreen screens].firstObject.frame.size.height;
        if ([strongSelf isPointInsideAnyPopupOrMenuWindow:CGPointMake(loc.x, primaryH - loc.y)]) {
            return;
        }
        [strongSelf cancelPendingRehide];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (strongSelf.onRequestRehide) strongSelf.onRequestRehide();
        });
    }];

    dispatch_block_t fallback = dispatch_block_create(0, ^{
        MCTriggerEngine *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf cancelPendingRehide];
        if (strongSelf.onRequestRehide) strongSelf.onRequestRehide();
    });
    self.autoRehideFallback = fallback;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), fallback);
}

@end
