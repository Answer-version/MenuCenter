#import <AppKit/AppKit.h>
#import "MCModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface MCTriggerEngine : NSObject
@property (nonatomic, copy, nullable) void (^onRequestRehide)(void);
@property (nonatomic, copy, nullable) NSScreen * _Nullable (^activeScreenProvider)(void);

- (BOOL)activateOwningApp:(MCMenuBarItem *)item;
- (void)performClickAtRect:(CGRect)rect rightClick:(BOOL)isRight restoreCursor:(BOOL)restoreCursor;
- (void)performCommandDragFrom:(CGPoint)fromPt to:(CGPoint)toPt;
- (void)scheduleSmartRehideForTargetPID:(pid_t)targetPID;
- (void)cancelPendingRehide;
@end

NS_ASSUME_NONNULL_END
