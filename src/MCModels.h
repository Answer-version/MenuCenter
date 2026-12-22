#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@interface MCMenuBarItem : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, copy) NSString *ownerName;
@property (nonatomic, copy, nullable) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *stableKey;
@property (nonatomic, assign) CGRect frame;
@property (nonatomic, assign) BOOL isOnScreen;
@property (nonatomic, assign) BOOL isOffscreen;
@property (nonatomic, assign) BOOL isPinned;
@property (nonatomic, strong, nullable) NSImage *iconImage;
@property (nonatomic, assign) BOOL isLiveCaptured;
@property (nonatomic, assign) BOOL hasRealAppIcon;
@property (nonatomic, strong, nullable) id axElement; // Bridged AXUIElementRef
@end

void MCSortItems(NSMutableArray<MCMenuBarItem *> *items, NSArray<NSString *> *customOrder);
BOOL MCItemsListDiffers(NSArray<MCMenuBarItem *> *a, NSArray<MCMenuBarItem *> *b);

NS_ASSUME_NONNULL_END
