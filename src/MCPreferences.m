#import "MCPreferences.h"
#import "MCCommon.h"

@implementation MCPreferences

- (void)loadAndMigrate {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    self.ignoredKeys = [NSMutableSet setWithArray:([defaults arrayForKey:kMCIgnoredItemsKey] ?: @[])];
    self.pinnedKeys  = [NSMutableSet setWithArray:([defaults arrayForKey:kMCPinnedItemsKey] ?: @[])];
    self.customOrder = [NSMutableArray arrayWithArray:([defaults arrayForKey:kMCCustomOrderKey] ?: @[])];
    self.hoverToOpen = [defaults boolForKey:kMCHoverOpenKey];

    if ([defaults objectForKey:kMCPreferAppIconKey] == nil) {
        self.preferColorfulAppIcons = YES;
        [defaults setBool:YES forKey:kMCPreferAppIconKey];
    } else {
        self.preferColorfulAppIcons = [defaults boolForKey:kMCPreferAppIconKey];
    }

    NSInteger savedSchema = [defaults integerForKey:kMCSchemaVersionKey];
    if (savedSchema < kMCCurrentSchemaVersion) {
        NSMutableSet<NSString *> *cleanIgnored = [NSMutableSet set];
        for (NSString *k in self.ignoredKeys) {
            if ([k isKindOfClass:[NSString class]] && !MCIsLegacyStaleKey(k)) [cleanIgnored addObject:k];
        }
        NSMutableSet<NSString *> *cleanPinned = [NSMutableSet set];
        for (NSString *k in self.pinnedKeys) {
            if ([k isKindOfClass:[NSString class]] && !MCIsLegacyStaleKey(k)) [cleanPinned addObject:k];
        }
        NSMutableArray<NSString *> *cleanOrder = [NSMutableArray array];
        NSMutableSet<NSString *> *seenOrder = [NSMutableSet set];
        for (NSString *k in self.customOrder) {
            if ([k isKindOfClass:[NSString class]] && !MCIsLegacyStaleKey(k) && ![seenOrder containsObject:k]) {
                [seenOrder addObject:k];
                [cleanOrder addObject:k];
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

- (void)saveHoverToOpen {
    [[NSUserDefaults standardUserDefaults] setBool:self.hoverToOpen forKey:kMCHoverOpenKey];
}

- (void)savePreferColorfulAppIcons {
    [[NSUserDefaults standardUserDefaults] setBool:self.preferColorfulAppIcons forKey:kMCPreferAppIconKey];
}

@end
