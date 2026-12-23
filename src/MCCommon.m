#import "MCCommon.h"
#import <Carbon/Carbon.h>

NSString * const kMCSchemaVersionKey   = @"com.menucenter.schemaVersion";
NSInteger  const kMCCurrentSchemaVersion = 3;
NSString * const kMCIgnoredItemsKey    = @"com.menucenter.ignoredKeys";
NSString * const kMCPinnedItemsKey     = @"com.menucenter.pinnedKeys";
NSString * const kMCHoverOpenKey       = @"com.menucenter.hoverToOpen";
NSString * const kMCCustomOrderKey     = @"com.menucenter.customOrder";
NSString * const kMCPreferAppIconKey   = @"com.menucenter.preferAppIcon";
NSString * const kMCIconOverridesKey   = @"com.menucenter.iconOverrides";
NSString * const kMCAppearanceModeKey  = @"com.menucenter.appearanceMode";
NSString * const kMCPanelOpacityKey    = @"com.menucenter.panelOpacity";
NSString * const kMCHotKeyCodeKey      = @"com.menucenter.hotKeyCode";
NSString * const kMCHotKeyModifiersKey = @"com.menucenter.hotKeyModifiers";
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

NSString * _Nullable MCNormalizeLegacyKey(NSString *key) {
    if (MCIsLegacyStaleKey(key)) return nil;
    if ([key isEqualToString:@"com.apple.controlcenter"] ||
        [key isEqualToString:@"com.apple.systemuiserver"]) {
        return nil;
    }
    if ([key isEqualToString:@"Battery"] || [key isEqualToString:@"com.apple.menuextra.battery"]) {
        return @"com.apple.controlcenter::com.apple.menuextra.battery";
    }
    if ([key isEqualToString:@"WiFi"] || [key isEqualToString:@"com.apple.menuextra.wifi"]) {
        return @"com.apple.controlcenter::com.apple.menuextra.wifi";
    }
    if ([key isEqualToString:@"com.apple.menuextra.vpn"]) {
        return @"com.apple.systemuiserver::VPN";
    }
    static NSRegularExpression *uuidRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        uuidRegex = [NSRegularExpression regularExpressionWithPattern:@"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"
                                                              options:0
                                                                error:nil];
    });
    if ([uuidRegex firstMatchInString:key options:0 range:NSMakeRange(0, key.length)] != nil) {
        return [NSString stringWithFormat:@"com.apple.controlcenter::%@", key];
    }
    return key;
}

NSString *MCNormalizeMatchText(NSString *text) {
    if (text.length == 0) return @"";
    NSMutableString *s = [text.lowercaseString mutableCopy];
    NSArray<NSString *> *hyphens = @[@"\u2010", @"\u2011", @"\u2012", @"\u2013", @"\u2014", @"\u2212"];
    for (NSString *h in hyphens) {
        [s replaceOccurrencesOfString:h withString:@"-" options:0 range:NSMakeRange(0, s.length)];
    }
    return s;
}

BOOL MCRectsOverlapHorizontally(CGRect a, CGRect b, CGFloat minRatio) {
    CGFloat minW = MIN(a.size.width, b.size.width);
    if (minW <= 0.0) return NO;
    CGFloat overlap = MIN(CGRectGetMaxX(a), CGRectGetMaxX(b)) - MAX(CGRectGetMinX(a), CGRectGetMinX(b));
    return (overlap >= minW * minRatio);
}

NSComparisonResult MCCompareSemanticVersions(NSString *lhs, NSString *rhs) {
    NSString *a = [lhs hasPrefix:@"v"] ? [lhs substringFromIndex:1] : (lhs ?: @"");
    NSString *b = [rhs hasPrefix:@"v"] ? [rhs substringFromIndex:1] : (rhs ?: @"");
    NSArray<NSString *> *partsA = [a componentsSeparatedByString:@"-"];
    NSArray<NSString *> *partsB = [b componentsSeparatedByString:@"-"];
    NSArray<NSString *> *numsA = [partsA.firstObject componentsSeparatedByString:@"."];
    NSArray<NSString *> *numsB = [partsB.firstObject componentsSeparatedByString:@"."];
    NSUInteger count = MAX(numsA.count, numsB.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger va = (i < numsA.count) ? [numsA[i] integerValue] : 0;
        NSInteger vb = (i < numsB.count) ? [numsB[i] integerValue] : 0;
        if (va < vb) return NSOrderedAscending;
        if (va > vb) return NSOrderedDescending;
    }
    BOOL preA = (partsA.count > 1);
    BOOL preB = (partsB.count > 1);
    if (preA != preB) return preA ? NSOrderedAscending : NSOrderedDescending;
    if (preA && preB) {
        NSString *tailA = [[partsA subarrayWithRange:NSMakeRange(1, partsA.count - 1)] componentsJoinedByString:@"-"];
        NSString *tailB = [[partsB subarrayWithRange:NSMakeRange(1, partsB.count - 1)] componentsJoinedByString:@"-"];
        return [tailA compare:tailB options:NSNumericSearch];
    }
    return NSOrderedSame;
}

static NSString *MCKeyNameForCode(uint32_t code) {
    switch (code) {
        case kVK_ANSI_A: return @"A"; case kVK_ANSI_B: return @"B"; case kVK_ANSI_C: return @"C";
        case kVK_ANSI_D: return @"D"; case kVK_ANSI_E: return @"E"; case kVK_ANSI_F: return @"F";
        case kVK_ANSI_G: return @"G"; case kVK_ANSI_H: return @"H"; case kVK_ANSI_I: return @"I";
        case kVK_ANSI_J: return @"J"; case kVK_ANSI_K: return @"K"; case kVK_ANSI_L: return @"L";
        case kVK_ANSI_M: return @"M"; case kVK_ANSI_N: return @"N"; case kVK_ANSI_O: return @"O";
        case kVK_ANSI_P: return @"P"; case kVK_ANSI_Q: return @"Q"; case kVK_ANSI_R: return @"R";
        case kVK_ANSI_S: return @"S"; case kVK_ANSI_T: return @"T"; case kVK_ANSI_U: return @"U";
        case kVK_ANSI_V: return @"V"; case kVK_ANSI_W: return @"W"; case kVK_ANSI_X: return @"X";
        case kVK_ANSI_Y: return @"Y"; case kVK_ANSI_Z: return @"Z";
        case kVK_ANSI_0: return @"0"; case kVK_ANSI_1: return @"1"; case kVK_ANSI_2: return @"2";
        case kVK_ANSI_3: return @"3"; case kVK_ANSI_4: return @"4"; case kVK_ANSI_5: return @"5";
        case kVK_ANSI_6: return @"6"; case kVK_ANSI_7: return @"7"; case kVK_ANSI_8: return @"8";
        case kVK_ANSI_9: return @"9";
        case kVK_Space: return @"Space";
        case kVK_ANSI_Grave: return @"`";
        case kVK_ANSI_Minus: return @"-";
        case kVK_ANSI_Equal: return @"=";
        case kVK_ANSI_LeftBracket: return @"[";
        case kVK_ANSI_RightBracket: return @"]";
        case kVK_ANSI_Semicolon: return @";";
        case kVK_ANSI_Quote: return @"'";
        case kVK_ANSI_Comma: return @",";
        case kVK_ANSI_Period: return @".";
        case kVK_ANSI_Slash: return @"/";
        case kVK_ANSI_Backslash: return @"\\";
        case kVK_F1: return @"F1"; case kVK_F2: return @"F2"; case kVK_F3: return @"F3";
        case kVK_F4: return @"F4"; case kVK_F5: return @"F5"; case kVK_F6: return @"F6";
        case kVK_F7: return @"F7"; case kVK_F8: return @"F8"; case kVK_F9: return @"F9";
        case kVK_F10: return @"F10"; case kVK_F11: return @"F11"; case kVK_F12: return @"F12";
        default: return [NSString stringWithFormat:@"#%u", code];
    }
}

NSString *MCHotKeyDisplayString(uint32_t keyCode, uint32_t carbonModifiers) {
    NSMutableString *s = [NSMutableString string];
    if (carbonModifiers & controlKey) [s appendString:@"⌃"];
    if (carbonModifiers & optionKey)  [s appendString:@"⌥"];
    if (carbonModifiers & shiftKey)   [s appendString:@"⇧"];
    if (carbonModifiers & cmdKey)     [s appendString:@"⌘"];
    [s appendString:MCKeyNameForCode(keyCode)];
    return s;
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
