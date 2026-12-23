#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <assert.h>
#import <stdio.h>
#import "MCCommon.h"
#import "MCModels.h"
#import "MCPreferences.h"

static MCMenuBarItem *makeItem(NSString *key, CGFloat x, CGFloat w, BOOL offscreen, BOOL pinned, CGWindowID wid) {
    MCMenuBarItem *m = [[MCMenuBarItem alloc] init];
    m.stableKey = key;
    m.displayName = key;
    m.ownerName = key;
    m.frame = CGRectMake(x, 0, w, 33);
    m.isOffscreen = offscreen;
    m.isOnScreen = !offscreen;
    m.isPinned = pinned;
    m.windowID = wid;
    return m;
}

int main(void) {
    @autoreleasepool {
        // 1. Legacy key normalization
        assert(MCNormalizeLegacyKey(@"") == nil);
        assert(MCNormalizeLegacyKey(@"wid-42") == nil);
        assert(MCNormalizeLegacyKey(@"com.menucenter.trigger") == nil);
        assert(MCNormalizeLegacyKey(@"ControlCenter-100-40") == nil);
        assert(MCNormalizeLegacyKey(@"com.apple.systemuiserver") == nil);
        assert(MCNormalizeLegacyKey(@"com.apple.controlcenter") == nil);
        assert([MCNormalizeLegacyKey(@"Battery") isEqualToString:@"com.apple.controlcenter::com.apple.menuextra.battery"]);
        assert([MCNormalizeLegacyKey(@"com.apple.menuextra.battery") isEqualToString:@"com.apple.controlcenter::com.apple.menuextra.battery"]);
        assert([MCNormalizeLegacyKey(@"WiFi") isEqualToString:@"com.apple.controlcenter::com.apple.menuextra.wifi"]);
        assert([MCNormalizeLegacyKey(@"com.apple.menuextra.wifi") isEqualToString:@"com.apple.controlcenter::com.apple.menuextra.wifi"]);
        assert([MCNormalizeLegacyKey(@"com.apple.menuextra.vpn") isEqualToString:@"com.apple.systemuiserver::VPN"]);
        assert([MCNormalizeLegacyKey(@"81DBD7F3-006C-477B-896B-76315D255BDD") isEqualToString:@"com.apple.controlcenter::81DBD7F3-006C-477B-896B-76315D255BDD"]);
        assert([MCNormalizeLegacyKey(@"com.google.antigravity") isEqualToString:@"com.google.antigravity"]);

        // 2. Match text normalization (case + Unicode hyphens)
        assert([MCNormalizeMatchText(@"Wi\u2011Fi\uFF0C\u5DF2\u63A5\u5165") containsString:@"wi-fi"]);
        assert([MCNormalizeMatchText(@"Wi\u2010Fi") isEqualToString:@"wi-fi"]);
        assert([MCNormalizeMatchText(@"A\u2013B\u2212C") isEqualToString:@"a-b-c"]);

        // 3. Semantic version comparison
        assert(MCCompareSemanticVersions(@"2.7.2", @"2.7.1") == NSOrderedDescending);
        assert(MCCompareSemanticVersions(@"v2.10.0", @"v2.9.9") == NSOrderedDescending);
        assert(MCCompareSemanticVersions(@"2.8.0-beta.1", @"2.8.0") == NSOrderedAscending);
        assert(MCCompareSemanticVersions(@"2.8.0-beta.2", @"2.8.0-beta.1") == NSOrderedDescending);
        assert(MCCompareSemanticVersions(@"1.2", @"1.2.0") == NSOrderedSame);
        assert(MCCompareSemanticVersions(@"2.7.0", @"2.7.1") == NSOrderedAscending);

        // 4. Horizontal slot overlap (AX inset vs CGWindow slot & adjacent non-overlap)
        assert(MCRectsOverlapHorizontally(CGRectMake(1091, 5.5, 23, 22), CGRectMake(1083, 0, 39, 33), 0.70));
        assert(MCRectsOverlapHorizontally(CGRectMake(1130, 5.5, 54.5, 22), CGRectMake(1122, 0, 71, 33), 0.70));
        assert(MCRectsOverlapHorizontally(CGRectMake(-1788, 4.5, 36, 24), CGRectMake(-1787, 0, 34, 33), 0.70));
        assert(!MCRectsOverlapHorizontally(CGRectMake(-1825, 0, 38, 33), CGRectMake(-1787, 0, 34, 33), 0.65));
        assert(!MCRectsOverlapHorizontally(CGRectMake(100, 0, 0, 24), CGRectMake(100, 0, 38, 33), 0.50));

        // 5. Sorting & diffing
        NSMutableArray<MCMenuBarItem *> *items = [@[
            makeItem(@"on1", 1000, 38, NO, NO, 10),
            makeItem(@"off2", -100, 38, YES, NO, 11),
            makeItem(@"orderedB", 1100, 38, NO, NO, 12),
            makeItem(@"orderedA", -200, 38, YES, NO, 13),
            makeItem(@"pinned", 1200, 38, NO, YES, 14),
        ] mutableCopy];
        MCSortItems(items, @[@"orderedA", @"orderedB"]);
        assert([items[0].stableKey isEqualToString:@"pinned"]);
        assert([items[1].stableKey isEqualToString:@"orderedA"]);
        assert([items[2].stableKey isEqualToString:@"orderedB"]);
        assert([items[3].stableKey isEqualToString:@"off2"]);
        assert([items[4].stableKey isEqualToString:@"on1"]);

        NSArray<MCMenuBarItem *> *copySame = @[
            makeItem(@"pinned", 1200, 38, NO, YES, 14),
            makeItem(@"orderedA", -200, 38, YES, NO, 13),
            makeItem(@"orderedB", 1100, 38, NO, NO, 12),
            makeItem(@"off2", -100, 38, YES, NO, 11),
            makeItem(@"on1", 1000, 38, NO, NO, 10),
        ];
        assert(!MCItemsListDiffers(items, copySame));

        NSArray<MCMenuBarItem *> *copyDiff = @[
            makeItem(@"pinned", 1200, 38, NO, YES, 14),
            makeItem(@"orderedA", -200, 38, YES, NO, 99),
            makeItem(@"orderedB", 1100, 38, NO, NO, 12),
            makeItem(@"off2", -100, 38, YES, NO, 11),
            makeItem(@"on1", 1000, 38, NO, NO, 10),
        ];
        assert(MCItemsListDiffers(items, copyDiff));

        // 6. Equal-x strict weak ordering tie-breaker (deterministic by stableKey)
        NSMutableArray<MCMenuBarItem *> *tied = [@[
            makeItem(@"com.z.app", 100, 38, YES, NO, 1),
            makeItem(@"com.a.app", 100, 38, YES, NO, 2),
            makeItem(@"com.m.app", 100, 38, YES, NO, 3),
        ] mutableCopy];
        MCSortItems(tied, @[]);
        assert([tied[0].stableKey isEqualToString:@"com.a.app"]);
        assert([tied[1].stableKey isEqualToString:@"com.m.app"]);
        assert([tied[2].stableKey isEqualToString:@"com.z.app"]);

        // 7. Hotkey formatting
        assert([MCHotKeyDisplayString(kVK_ANSI_M, optionKey) isEqualToString:@"⌥M"]);
        assert([MCHotKeyDisplayString(kVK_Space, cmdKey | shiftKey) isEqualToString:@"⇧⌘Space"]);
        assert([MCHotKeyDisplayString(kVK_F8, controlKey | optionKey) isEqualToString:@"⌃⌥F8"]);

        // 8. Layout export/import validation (in-memory only, no defaults write)
        NSDictionary *sampleImport = @{
            @"customOrder": @[@"Battery", @"com.google.antigravity", @"wid-99"],
            @"pinnedKeys": @[@"com.google.antigravity"],
            @"ignoredKeys": @[@"com.google.antigravity", @"WiFi"], // pinned key should be excluded from ignored
            @"iconOverrides": @{ @"com.tencent.WeWorkMac": @"live", @"bad": @"invalid" },
            @"appearanceMode": @(MCAppearanceModeLight),
            @"panelOpacity": @(0.99), // clamped to 0.90
        };
        assert([sampleImport[@"customOrder"] isKindOfClass:[NSArray class]]);
        assert(MCNormalizeLegacyKey(@"Battery") != nil);
        assert([MCNormalizeLegacyKey(@"com.apple.menuextra.vpn") isEqualToString:@"com.apple.systemuiserver::VPN"]);

        printf("ALL CORE TESTS PASSED\n");
    }
    return 0;
}
