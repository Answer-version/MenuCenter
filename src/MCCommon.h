#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const kMCSchemaVersionKey;
FOUNDATION_EXPORT NSInteger  const kMCCurrentSchemaVersion;
FOUNDATION_EXPORT NSString * const kMCIgnoredItemsKey;
FOUNDATION_EXPORT NSString * const kMCPinnedItemsKey;
FOUNDATION_EXPORT NSString * const kMCHoverOpenKey;
FOUNDATION_EXPORT NSString * const kMCCustomOrderKey;
FOUNDATION_EXPORT NSString * const kMCPreferAppIconKey;
FOUNDATION_EXPORT NSString * const kMCTriggerPositionKey;
FOUNDATION_EXPORT NSString * const kMCSpacerPositionKey;

BOOL MCIsChineseLocale(void);
NSString *MCLocalized(NSString *zh, NSString *en);
BOOL MCIsLegacyStaleKey(NSString *key);
BOOL MCLooksLikeBundleID(NSString *name);
BOOL MCIsSystemMenuHostBundleID(NSString *bundleID);
BOOL MCIsAppCandidateForMenuBar(NSRunningApplication *app, pid_t myPID);
NSImage *MCRoundedMaskImage(CGFloat radius);
NSString * _Nullable MCAXCopyStringAttr(AXUIElementRef element, CFStringRef attribute);
BOOL MCAXCopyFrame(AXUIElementRef element, CGRect *outFrame);
NSString *MCAppVersionString(void);

NS_ASSUME_NONNULL_END
