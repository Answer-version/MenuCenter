#import "MCViews.h"
#import <QuartzCore/QuartzCore.h>

@interface MCGlassPillButton ()
@property (nonatomic, assign) NSPoint dragStartPointInWindow;
@property (nonatomic, assign) NSPoint originalOrigin;
@property (nonatomic, assign) BOOL didDrag;
@end

@implementation MCGlassPillButton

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
    [self setFrameOrigin:NSMakePoint(self.originalOrigin.x + dx, self.originalOrigin.y + (flipped ? -dy : dy))];
    if (self.onDragMoved) self.onDragMoved(NSMakePoint(NSMidX(self.frame), NSMidY(self.frame)));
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

- (void)setBaseTintColor:(NSColor *)baseTintColor {
    _baseTintColor = baseTintColor;
    [self updateAppearanceAnimated:NO];
}

- (void)setIsSelected:(BOOL)isSelected {
    if (_isSelected == isSelected) return;
    _isSelected = isSelected;
    [self updateAppearanceAnimated:YES];
}

- (void)setIsDropTarget:(BOOL)isDropTarget {
    if (_isDropTarget == isDropTarget) return;
    _isDropTarget = isDropTarget;
    [self updateAppearanceAnimated:YES];
}

- (void)setIsLightGlass:(BOOL)isLightGlass {
    if (_isLightGlass == isLightGlass) return;
    _isLightGlass = isLightGlass;
    [self updateAppearanceAnimated:NO];
}

- (void)updateAppearanceAnimated:(BOOL)animated {
    NSColor *neutral = self.isLightGlass ? [NSColor blackColor] : [NSColor whiteColor];
    CGColorRef bgColor;
    if (self.baseTintColor) {
        if (self.isPressed) {
            bgColor = [self.baseTintColor colorWithAlphaComponent:MIN(1.0, self.baseTintColor.alphaComponent + 0.14)].CGColor;
        } else if (self.isHovering || self.isActive || self.isSelected) {
            NSColor *hover = self.hoverTintColor ?: [self.baseTintColor colorWithAlphaComponent:MIN(1.0, self.baseTintColor.alphaComponent + 0.08)];
            bgColor = hover.CGColor;
        } else {
            bgColor = self.baseTintColor.CGColor;
        }
    } else if (self.isLightGlass) {
        CGFloat bgAlpha = self.isPressed ? 0.16 : ((self.isHovering || self.isActive || self.isSelected) ? 0.11 : 0.06);
        bgColor = [neutral colorWithAlphaComponent:bgAlpha].CGColor;
    } else {
        CGFloat bgAlpha = self.isPressed ? 0.30 : ((self.isHovering || self.isActive || self.isSelected) ? 0.22 : 0.13);
        bgColor = [neutral colorWithAlphaComponent:bgAlpha].CGColor;
    }

    CGColorRef borderColor;
    CGFloat borderWidth = 0.85;
    if (self.isDropTarget) {
        borderColor = [[NSColor controlAccentColor] colorWithAlphaComponent:0.92].CGColor;
        borderWidth = 2.0;
    } else if (self.isSelected) {
        borderColor = [[NSColor controlAccentColor] colorWithAlphaComponent:0.85].CGColor;
        borderWidth = 1.6;
    } else if (self.borderTintColor) {
        CGFloat alpha = (self.isHovering || self.isActive) ? MIN(1.0, self.borderTintColor.alphaComponent + 0.18) : self.borderTintColor.alphaComponent;
        borderColor = [self.borderTintColor colorWithAlphaComponent:alpha].CGColor;
    } else {
        CGFloat borderAlpha = self.isLightGlass
            ? ((self.isHovering || self.isActive) ? 0.26 : 0.14)
            : ((self.isHovering || self.isActive) ? 0.45 : 0.24);
        borderColor = [neutral colorWithAlphaComponent:borderAlpha].CGColor;
    }

    CGFloat scale = self.isPressed ? 0.96 : (self.isHovering ? 1.025 : 1.0);
    void (^apply)(void) = ^{
        self.layer.backgroundColor = bgColor;
        self.layer.borderColor = borderColor;
        self.layer.borderWidth = borderWidth;

        CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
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

@implementation MCFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface MCHoverTrackerView ()
@property (nonatomic, strong, nullable) dispatch_block_t pendingBlock;
@end

@implementation MCHoverTrackerView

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

@implementation MCFloatingControlPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)cancelOperation:(id __unused)sender { if (self.onEscape) self.onEscape(); }
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53 && self.onEscape) { self.onEscape(); return; }
    if (self.onKeyDownEvent && self.onKeyDownEvent(event)) return;
    [super keyDown:event];
}
@end
