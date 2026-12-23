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
FOUNDATION_EXPORT NSString * const kMCIconOverridesKey;
FOUNDATION_EXPORT NSString * const kMCAppearanceModeKey;
FOUNDATION_EXPORT NSString * const kMCPanelOpacityKey;
FOUNDATION_EXPORT NSString * const kMCHotKeyCodeKey;
FOUNDATION_EXPORT NSString * const kMCHotKeyModifiersKey;
FOUNDATION_EXPORT NSString * const kMCTriggerPositionKey;
FOUNDATION_EXPORT NSString * const kMCSpacerPositionKey;

typedef NS_ENUM(NSInteger, MCAppearanceMode) {
    MCAppearanceModeDark   = 0,
    MCAppearanceModeLight  = 1,
    MCAppearanceModeSystem = 2,
};

BOOL MCIsChineseLocale(void);
NSString *MCLocalized(NSString *zh, NSString *en);
BOOL MCIsLegacyStaleKey(NSString *key);
NSString * _Nullable MCNormalizeLegacyKey(NSString *key);
NSString *MCNormalizeMatchText(NSString *text);
BOOL MCRectsOverlapHorizontally(CGRect a, CGRect b, CGFloat minRatio);
NSComparisonResult MCCompareSemanticVersions(NSString *lhs, NSString *rhs);
NSString *MCHotKeyDisplayString(uint32_t keyCode, uint32_t carbonModifiers);
BOOL MCLooksLikeBundleID(NSString *name);
BOOL MCIsSystemMenuHostBundleID(NSString *bundleID);
BOOL MCIsAppCandidateForMenuBar(NSRunningApplication *app, pid_t myPID);
NSImage *MCRoundedMaskImage(CGFloat radius);
NSString * _Nullable MCAXCopyStringAttr(AXUIElementRef element, CFStringRef attribute);
BOOL MCAXCopyFrame(AXUIElementRef element, CGRect *outFrame);
NSString *MCAppVersionString(void);

NS_ASSUME_NONNULL_END
