#import "MCCommon.h"

NSString * const kMCSchemaVersionKey   = @"com.menucenter.schemaVersion";
NSInteger  const kMCCurrentSchemaVersion = 2;
NSString * const kMCIgnoredItemsKey    = @"com.menucenter.ignoredKeys";
NSString * const kMCPinnedItemsKey     = @"com.menucenter.pinnedKeys";
NSString * const kMCHoverOpenKey       = @"com.menucenter.hoverToOpen";
NSString * const kMCCustomOrderKey     = @"com.menucenter.customOrder";
NSString * const kMCPreferAppIconKey   = @"com.menucenter.preferAppIcon";
NSString * const kMCTriggerPositionKey = @"NSStatusItem Preferred Position com.menucenter.trigger";
NSString * const kMCSpacerPositionKey  = @"NSStatusItem Preferred Position com.menucenter.spacer";

BOOL MCIsChineseLocale(void) {
    static BOOL isZh = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *lang = [NSLocale preferredLanguages].firstObject ?: @"en";
        isZh = [lang hasPrefix:@"zh"];
    });
    return isZh;
}

NSString *MCLocalized(NSString *zh, NSString *en) {
    return MCIsChineseLocale() ? zh : en;
}

BOOL MCIsLegacyStaleKey(NSString *key) {
    if (key.length == 0) return YES;
    if ([key hasPrefix:@"com.menucenter."]) return YES;
    if ([key hasPrefix:@"wid-"]) return YES;
    static NSRegularExpression *legacyRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        legacyRegex = [NSRegularExpression regularExpressionWithPattern:@"^(控制中心|ControlCenter)-\\d+-\\d+$"
                                                                options:0
                                                                  error:nil];
    });
    return ([legacyRegex firstMatchInString:key options:0 range:NSMakeRange(0, key.length)] != nil);
}

BOOL MCLooksLikeBundleID(NSString *name) {
    if (name.length < 4) return NO;
    if ([name hasPrefix:@"Item-"] || [name hasPrefix:@"BentoBox"]) return NO;
    return ([name rangeOfString:@"."].location != NSNotFound);
}

BOOL MCIsSystemMenuHostBundleID(NSString *bundleID) {
    return ([bundleID isEqualToString:@"com.apple.controlcenter"] ||
            [bundleID isEqualToString:@"com.apple.systemuiserver"] ||
            [bundleID isEqualToString:@"com.apple.TextInputMenuAgent"]);
}

BOOL MCIsAppCandidateForMenuBar(NSRunningApplication *app, pid_t myPID) {
    if (!app || app.processIdentifier == myPID) return NO;
    NSString *bundleID = app.bundleIdentifier ?: @"";
    if ([bundleID isEqualToString:@"com.menucenter.app"]) return NO;
    if (app.activationPolicy == NSApplicationActivationPolicyProhibited) return NO;
    NSString *name = app.localizedName ?: @"";
    if ([name containsString:@"AutoFill"] || [name containsString:@"自动填充"] ||
        [name containsString:@"Web Content"] || [name containsString:@"网页内容"] ||
        [name containsString:@"Open and Save Panel"] || [name containsString:@"QuickLook"] ||
        [name containsString:@"ViewService"]) {
        return NO;
    }
    return YES;
}

NSImage *MCRoundedMaskImage(CGFloat radius) {
    CGFloat edge = radius * 2.0 + 2.0;
    NSImage *mask = [NSImage imageWithSize:NSMakeSize(edge, edge) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        [[NSColor blackColor] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:dstRect xRadius:radius yRadius:radius] fill];
        return YES;
    }];
    mask.capInsets = NSEdgeInsetsMake(radius, radius, radius, radius);
    mask.resizingMode = NSImageResizingModeStretch;
    return mask;
}

NSString * _Nullable MCAXCopyStringAttr(AXUIElementRef element, CFStringRef attribute) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(element, attribute, &val) == kAXErrorSuccess && val) {
        if (CFGetTypeID(val) == CFStringGetTypeID()) {
            return (__bridge_transfer NSString *)val;
        }
        CFRelease(val);
    }
    return nil;
}

BOOL MCAXCopyFrame(AXUIElementRef element, CGRect *outFrame) {
    CFTypeRef posVal = NULL, sizeVal = NULL;
    CGPoint pt = CGPointZero;
    CGSize sz = CGSizeZero;
    BOOL ok = NO;
    if (AXUIElementCopyAttributeValue(element, kAXPositionAttribute, &posVal) == kAXErrorSuccess && posVal) {
        if (AXUIElementCopyAttributeValue(element, kAXSizeAttribute, &sizeVal) == kAXErrorSuccess && sizeVal) {
            if (AXValueGetValue((AXValueRef)posVal, kAXValueCGPointType, &pt) &&
                AXValueGetValue((AXValueRef)sizeVal, kAXValueCGSizeType, &sz)) {
                *outFrame = CGRectMake(pt.x, pt.y, sz.width, sz.height);
                ok = YES;
            }
            CFRelease(sizeVal);
        }
        CFRelease(posVal);
    }
    return ok;
}

NSString *MCAppVersionString(void) {
    NSString *ver = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    return (ver.length > 0) ? ver : @"0.0.0";
}
