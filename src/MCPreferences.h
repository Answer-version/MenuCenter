#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MCPreferences : NSObject
@property (nonatomic, strong) NSMutableSet<NSString *> *ignoredKeys;
@property (nonatomic, strong) NSMutableSet<NSString *> *pinnedKeys;
@property (nonatomic, strong) NSMutableArray<NSString *> *customOrder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *iconOverrides; // key -> "app" | "live"
@property (nonatomic, assign) BOOL hoverToOpen;
@property (nonatomic, assign) BOOL preferColorfulAppIcons;
@property (nonatomic, assign) NSInteger appearanceMode;
@property (nonatomic, assign) CGFloat panelOpacity;
@property (nonatomic, assign) uint32_t hotKeyCode;
@property (nonatomic, assign) uint32_t hotKeyCarbonModifiers;

- (void)loadAndMigrate;
- (void)saveIgnoredKeys;
- (void)savePinnedKeys;
- (void)saveCustomOrder;
- (void)saveIconOverrides;
- (void)saveHoverToOpen;
- (void)savePreferColorfulAppIcons;
- (void)saveAppearanceMode;
- (void)savePanelOpacity;
- (void)saveHotKey;
- (NSDictionary<NSString *, id> *)exportLayoutDictionary;
- (BOOL)importLayoutDictionary:(NSDictionary<NSString *, id> *)dict error:(NSError * _Nullable * _Nullable)error;
@end

NS_ASSUME_NONNULL_END
