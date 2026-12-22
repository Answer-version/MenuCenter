#import <AppKit/AppKit.h>
#import "MCModels.h"

NS_ASSUME_NONNULL_BEGIN

@interface MCIconService : NSObject
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString *, NSImage *> *liveIconCache;

- (NSImage *)cachedAppIconForBundleID:(NSString *)bundleID
                                  app:(nullable NSRunningApplication *)app
                         fallbackName:(NSString *)fallbackName
                          hasRealIcon:(nullable BOOL *)outHasReal;

- (NSArray<MCMenuBarItem *> *)itemsNeedingLiveCaptureFrom:(NSArray<MCMenuBarItem *> *)models
                                  preferColorfulAppIcons:(BOOL)preferColorful;

- (void)captureIconsForItems:(NSArray<MCMenuBarItem *> *)models
      preferColorfulAppIcons:(BOOL)preferColorful
                  completion:(void (^ _Nullable)(void))completion;

- (void)applyCachedLiveIconsToItems:(NSArray<MCMenuBarItem *> *)items
             preferColorfulAppIcons:(BOOL)preferColorful;
@end

NS_ASSUME_NONNULL_END
