#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MCAppDelegate : NSObject <NSApplicationDelegate, NSTextFieldDelegate>
- (void)togglePanel;
@end

NS_ASSUME_NONNULL_END
