#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MCGlassPillButton : NSView
@property (nonatomic, copy, nullable) NSString *stableKey;
@property (nonatomic, strong, nullable) NSImageView *tileIconView;
@property (nonatomic, strong, nullable) NSTextField *tileLabel;
@property (nonatomic, strong, nullable) NSView *tileDotView;
@property (nonatomic, copy, nullable) void (^onClick)(void);
@property (nonatomic, copy, nullable) void (^onRightClick)(NSEvent *event);
@property (nonatomic, copy, nullable) void (^onDragMoved)(NSPoint currentCenterInSuperview);
@property (nonatomic, copy, nullable) void (^onDragEnded)(void);
@property (nonatomic, assign) BOOL isDraggable;
@property (nonatomic, assign) BOOL isHovering;
@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) BOOL isActive;
@property (nonatomic, assign) BOOL isSelected;
@property (nonatomic, assign) BOOL isDropTarget;
@property (nonatomic, assign) BOOL isLightGlass;
@property (nonatomic, assign) CGFloat pillRadius;
@property (nonatomic, strong, nullable) NSColor *baseTintColor;
@property (nonatomic, strong, nullable) NSColor *hoverTintColor;
@property (nonatomic, strong, nullable) NSColor *borderTintColor;

- (instancetype)initWithFrame:(NSRect)frameRect radius:(CGFloat)radius;
- (void)clearCallbacks;
- (void)updateAppearanceAnimated:(BOOL)animated;
@end

@interface MCFlippedView : NSView
@end

@interface MCHoverTrackerView : NSView
@property (nonatomic, copy, nullable) void (^onHoverTriggered)(void);
@end

@interface MCFloatingControlPanel : NSPanel
@property (nonatomic, copy, nullable) void (^onEscape)(void);
@property (nonatomic, copy, nullable) BOOL (^onKeyDownEvent)(NSEvent *event);
@end

NS_ASSUME_NONNULL_END
