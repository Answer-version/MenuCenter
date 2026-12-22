#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MCPreferences : NSObject
@property (nonatomic, strong) NSMutableSet<NSString *> *ignoredKeys;
@property (nonatomic, strong) NSMutableSet<NSString *> *pinnedKeys;
@property (nonatomic, strong) NSMutableArray<NSString *> *customOrder;
@property (nonatomic, assign) BOOL hoverToOpen;
@property (nonatomic, assign) BOOL preferColorfulAppIcons;

- (void)loadAndMigrate;
- (void)saveIgnoredKeys;
- (void)savePinnedKeys;
- (void)saveCustomOrder;
- (void)saveHoverToOpen;
- (void)savePreferColorfulAppIcons;
@end

NS_ASSUME_NONNULL_END
