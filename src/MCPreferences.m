#import "MCPreferences.h"
#import <Carbon/Carbon.h>
#import "MCCommon.h"

@implementation MCPreferences

- (void)loadAndMigrate {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    self.ignoredKeys = [NSMutableSet setWithArray:([defaults arrayForKey:kMCIgnoredItemsKey] ?: @[])];
    self.pinnedKeys  = [NSMutableSet setWithArray:([defaults arrayForKey:kMCPinnedItemsKey] ?: @[])];
    self.customOrder = [NSMutableArray arrayWithArray:([defaults arrayForKey:kMCCustomOrderKey] ?: @[])];
    self.iconOverrides = [NSMutableDictionary dictionary];
    NSDictionary *rawOverrides = [defaults dictionaryForKey:kMCIconOverridesKey];
    if ([rawOverrides isKindOfClass:[NSDictionary class]]) {
        [rawOverrides enumerateKeysAndObjectsUsingBlock:^(id key, id val, BOOL * __unused stop) {
            if ([key isKindOfClass:[NSString class]] && [val isKindOfClass:[NSString class]] &&
                ([val isEqualToString:@"app"] || [val isEqualToString:@"live"])) {
                self.iconOverrides[key] = val;
            }
        }];
    }
    self.hoverToOpen = [defaults boolForKey:kMCHoverOpenKey];

    if ([defaults objectForKey:kMCPreferAppIconKey] == nil) {
        self.preferColorfulAppIcons = YES;
        [defaults setBool:YES forKey:kMCPreferAppIconKey];
    } else {
        self.preferColorfulAppIcons = [defaults boolForKey:kMCPreferAppIconKey];
    }

    if ([defaults objectForKey:kMCAppearanceModeKey] == nil) {
        self.appearanceMode = MCAppearanceModeDark;
    } else {
        NSInteger mode = [defaults integerForKey:kMCAppearanceModeKey];
        self.appearanceMode = (mode >= MCAppearanceModeDark && mode <= MCAppearanceModeSystem) ? mode : MCAppearanceModeDark;
    }

    if ([defaults objectForKey:kMCPanelOpacityKey] == nil) {
        self.panelOpacity = 0.52;
    } else {
        CGFloat op = (CGFloat)[defaults doubleForKey:kMCPanelOpacityKey];
        self.panelOpacity = MIN(MAX(op, 0.25), 0.90);
    }

    if ([defaults objectForKey:kMCHotKeyCodeKey] == nil || [defaults objectForKey:kMCHotKeyModifiersKey] == nil) {
        self.hotKeyCode = kVK_ANSI_M;
        self.hotKeyCarbonModifiers = optionKey;
    } else {
        self.hotKeyCode = (uint32_t)[defaults integerForKey:kMCHotKeyCodeKey];
        self.hotKeyCarbonModifiers = (uint32_t)[defaults integerForKey:kMCHotKeyModifiersKey];
    }

    NSInteger savedSchema = [defaults integerForKey:kMCSchemaVersionKey];
    if (savedSchema < kMCCurrentSchemaVersion) {
        NSMutableSet<NSString *> *cleanIgnored = [NSMutableSet set];
        for (NSString *k in self.ignoredKeys) {
            if (![k isKindOfClass:[NSString class]]) continue;
            NSString *norm = MCNormalizeLegacyKey(k);
            if (norm) [cleanIgnored addObject:norm];
        }
        NSMutableSet<NSString *> *cleanPinned = [NSMutableSet set];
        for (NSString *k in self.pinnedKeys) {
            if (![k isKindOfClass:[NSString class]]) continue;
            NSString *norm = MCNormalizeLegacyKey(k);
            if (norm) [cleanPinned addObject:norm];
        }
        NSMutableArray<NSString *> *cleanOrder = [NSMutableArray array];
        NSMutableSet<NSString *> *seenOrder = [NSMutableSet set];
        for (NSString *k in self.customOrder) {
            if (![k isKindOfClass:[NSString class]]) continue;
            NSString *norm = MCNormalizeLegacyKey(k);
            if (norm && ![seenOrder containsObject:norm]) {
                [seenOrder addObject:norm];
                [cleanOrder addObject:norm];
            }
        }
        self.ignoredKeys = cleanIgnored;
        self.pinnedKeys = cleanPinned;
        self.customOrder = cleanOrder;
        [defaults setObject:cleanIgnored.allObjects forKey:kMCIgnoredItemsKey];
        [defaults setObject:cleanPinned.allObjects forKey:kMCPinnedItemsKey];
        [defaults setObject:cleanOrder forKey:kMCCustomOrderKey];
        [defaults setInteger:kMCCurrentSchemaVersion forKey:kMCSchemaVersionKey];
    }

    if (![defaults objectForKey:kMCTriggerPositionKey]) {
        [defaults setDouble:1.0 forKey:kMCTriggerPositionKey];
    }
    if (![defaults objectForKey:kMCSpacerPositionKey]) {
        [defaults setDouble:2.0 forKey:kMCSpacerPositionKey];
    }
    [defaults synchronize];
}

- (void)saveIgnoredKeys {
    [[NSUserDefaults standardUserDefaults] setObject:self.ignoredKeys.allObjects forKey:kMCIgnoredItemsKey];
}

- (void)savePinnedKeys {
    [[NSUserDefaults standardUserDefaults] setObject:self.pinnedKeys.allObjects forKey:kMCPinnedItemsKey];
}

- (void)saveCustomOrder {
    [[NSUserDefaults standardUserDefaults] setObject:self.customOrder forKey:kMCCustomOrderKey];
}

- (void)saveIconOverrides {
    [[NSUserDefaults standardUserDefaults] setObject:self.iconOverrides forKey:kMCIconOverridesKey];
}

- (void)saveHoverToOpen {
    [[NSUserDefaults standardUserDefaults] setBool:self.hoverToOpen forKey:kMCHoverOpenKey];
}

- (void)savePreferColorfulAppIcons {
    [[NSUserDefaults standardUserDefaults] setBool:self.preferColorfulAppIcons forKey:kMCPreferAppIconKey];
}

- (void)saveAppearanceMode {
    [[NSUserDefaults standardUserDefaults] setInteger:self.appearanceMode forKey:kMCAppearanceModeKey];
}

- (void)savePanelOpacity {
    CGFloat clamped = MIN(MAX(self.panelOpacity, 0.25), 0.90);
    self.panelOpacity = clamped;
    [[NSUserDefaults standardUserDefaults] setDouble:clamped forKey:kMCPanelOpacityKey];
}

- (void)saveHotKey {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setInteger:(NSInteger)self.hotKeyCode forKey:kMCHotKeyCodeKey];
    [defaults setInteger:(NSInteger)self.hotKeyCarbonModifiers forKey:kMCHotKeyModifiersKey];
}

- (NSDictionary<NSString *, id> *)exportLayoutDictionary {
    return @{
        @"schemaVersion": @(kMCCurrentSchemaVersion),
        @"customOrder": [self.customOrder copy],
        @"pinnedKeys": [self.pinnedKeys.allObjects sortedArrayUsingSelector:@selector(compare:)],
        @"ignoredKeys": [self.ignoredKeys.allObjects sortedArrayUsingSelector:@selector(compare:)],
        @"iconOverrides": [self.iconOverrides copy],
        @"preferColorfulAppIcons": @(self.preferColorfulAppIcons),
        @"hoverToOpen": @(self.hoverToOpen),
        @"appearanceMode": @(self.appearanceMode),
        @"panelOpacity": @(self.panelOpacity),
        @"hotKeyCode": @(self.hotKeyCode),
        @"hotKeyCarbonModifiers": @(self.hotKeyCarbonModifiers),
    };
}

- (BOOL)importLayoutDictionary:(NSDictionary<NSString *, id> *)dict error:(NSError * _Nullable * _Nullable)error {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        if (error) *error = [NSError errorWithDomain:@"com.menucenter.prefs" code:1 userInfo:@{ NSLocalizedDescriptionKey: MCLocalized(@"备份文件格式无效。", @"Invalid backup format.") }];
        return NO;
    }

    id rawOrder = dict[@"customOrder"];
    if (rawOrder && ![rawOrder isKindOfClass:[NSArray class]]) {
        if (error) *error = [NSError errorWithDomain:@"com.menucenter.prefs" code:2 userInfo:@{ NSLocalizedDescriptionKey: MCLocalized(@"customOrder 字段格式无效。", @"Invalid customOrder field.") }];
        return NO;
    }
    if ([rawOrder isKindOfClass:[NSArray class]]) {
        NSMutableArray<NSString *> *cleanOrder = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (id obj in (NSArray *)rawOrder) {
            if (![obj isKindOfClass:[NSString class]]) continue;
            NSString *norm = MCNormalizeLegacyKey(obj);
            if (norm && ![seen containsObject:norm]) { [seen addObject:norm]; [cleanOrder addObject:norm]; }
        }
        self.customOrder = cleanOrder;
        [self saveCustomOrder];
    }

    id rawPinned = dict[@"pinnedKeys"];
    if ([rawPinned isKindOfClass:[NSArray class]]) {
        NSMutableSet<NSString *> *cleanPinned = [NSMutableSet set];
        for (id obj in (NSArray *)rawPinned) {
            if (![obj isKindOfClass:[NSString class]]) continue;
            NSString *norm = MCNormalizeLegacyKey(obj);
            if (norm) [cleanPinned addObject:norm];
        }
        self.pinnedKeys = cleanPinned;
        [self savePinnedKeys];
    }

    id rawIgnored = dict[@"ignoredKeys"];
    if ([rawIgnored isKindOfClass:[NSArray class]]) {
        NSMutableSet<NSString *> *cleanIgnored = [NSMutableSet set];
        for (id obj in (NSArray *)rawIgnored) {
            if (![obj isKindOfClass:[NSString class]]) continue;
            NSString *norm = MCNormalizeLegacyKey(obj);
            if (norm && ![self.pinnedKeys containsObject:norm]) [cleanIgnored addObject:norm];
        }
        self.ignoredKeys = cleanIgnored;
        [self saveIgnoredKeys];
    }

    id rawOverrides = dict[@"iconOverrides"];
    if ([rawOverrides isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary<NSString *, NSString *> *cleanOverrides = [NSMutableDictionary dictionary];
        [(NSDictionary *)rawOverrides enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL * __unused stop) {
            if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]] &&
                ([v isEqualToString:@"app"] || [v isEqualToString:@"live"])) {
                NSString *norm = MCNormalizeLegacyKey(k);
                if (norm) cleanOverrides[norm] = v;
            }
        }];
        self.iconOverrides = cleanOverrides;
        [self saveIconOverrides];
    }

    if ([dict[@"preferColorfulAppIcons"] isKindOfClass:[NSNumber class]]) {
        self.preferColorfulAppIcons = [dict[@"preferColorfulAppIcons"] boolValue];
        [self savePreferColorfulAppIcons];
    }
    if ([dict[@"hoverToOpen"] isKindOfClass:[NSNumber class]]) {
        self.hoverToOpen = [dict[@"hoverToOpen"] boolValue];
        [self saveHoverToOpen];
    }
    if ([dict[@"appearanceMode"] isKindOfClass:[NSNumber class]]) {
        NSInteger m = [dict[@"appearanceMode"] integerValue];
        if (m >= MCAppearanceModeDark && m <= MCAppearanceModeSystem) {
            self.appearanceMode = m;
            [self saveAppearanceMode];
        }
    }
    if ([dict[@"panelOpacity"] isKindOfClass:[NSNumber class]]) {
        self.panelOpacity = (CGFloat)[dict[@"panelOpacity"] doubleValue];
        [self savePanelOpacity];
    }
    if ([dict[@"hotKeyCode"] isKindOfClass:[NSNumber class]] && [dict[@"hotKeyCarbonModifiers"] isKindOfClass:[NSNumber class]]) {
        self.hotKeyCode = [dict[@"hotKeyCode"] unsignedIntValue];
        self.hotKeyCarbonModifiers = [dict[@"hotKeyCarbonModifiers"] unsignedIntValue];
        [self saveHotKey];
    }
    return YES;
}

@end
