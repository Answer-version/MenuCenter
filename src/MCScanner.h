#import <AppKit/AppKit.h>
#import "MCModels.h"
#import "MCPreferences.h"
#import "MCIconService.h"

NS_ASSUME_NONNULL_BEGIN

@interface MCScanner : NSObject
@property (nonatomic, copy, nullable) NSScreen * _Nullable (^activeScreenProvider)(void);
- (instancetype)initWithPreferences:(MCPreferences *)preferences iconService:(MCIconService *)iconService;
- (void)registerKnownPID:(pid_t)pid;
- (void)removeKnownPID:(pid_t)pid;
- (void)probeLaunchedPID:(pid_t)pid onDetected:(void (^)(void))onDetected;
- (void)scanAsyncOnScreen:(nullable NSScreen *)activeScreen
           forceFullProbe:(BOOL)forceFullProbe
               completion:(void (^)(NSArray<MCMenuBarItem *> *items))completion;
@end

NS_ASSUME_NONNULL_END
