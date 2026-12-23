#import <AppKit/AppKit.h>
#import "MCPreferences.h"

NS_ASSUME_NONNULL_BEGIN

@interface MCSettingsPanels : NSObject

+ (void)showIgnoredIconsManagerWithPreferences:(MCPreferences *)preferences
                                     onChanged:(void (^)(void))onChanged;

+ (void)showHotKeyRecorderWithPreferences:(MCPreferences *)preferences
                                onChanged:(void (^)(uint32_t keyCode, uint32_t carbonModifiers))onChanged
                                 onClosed:(void (^ _Nullable)(void))onClosed;

@end

NS_ASSUME_NONNULL_END
