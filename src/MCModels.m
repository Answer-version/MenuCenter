#import "MCModels.h"

@implementation MCMenuBarItem
@end

void MCSortItems(NSMutableArray<MCMenuBarItem *> *items, NSArray<NSString *> *customOrder) {
    NSArray<NSString *> *order = [customOrder copy];
    [items sortUsingComparator:^NSComparisonResult(MCMenuBarItem *a, MCMenuBarItem *b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? NSOrderedAscending : NSOrderedDescending;
        NSUInteger idxA = [order indexOfObject:a.stableKey];
        NSUInteger idxB = [order indexOfObject:b.stableKey];
        if (idxA != NSNotFound && idxB != NSNotFound && idxA != idxB) {
            return (idxA < idxB) ? NSOrderedAscending : NSOrderedDescending;
        }
        if (idxA != NSNotFound && idxB == NSNotFound) return NSOrderedAscending;
        if (idxA == NSNotFound && idxB != NSNotFound) return NSOrderedDescending;
        if (a.isOffscreen != b.isOffscreen) return a.isOffscreen ? NSOrderedAscending : NSOrderedDescending;
        if (a.frame.origin.x < b.frame.origin.x) return NSOrderedAscending;
        if (a.frame.origin.x > b.frame.origin.x) return NSOrderedDescending;
        return [a.stableKey compare:b.stableKey];
    }];
}

BOOL MCItemsListDiffers(NSArray<MCMenuBarItem *> *a, NSArray<MCMenuBarItem *> *b) {
    if (a.count != b.count) return YES;
    for (NSUInteger i = 0; i < a.count; i++) {
        MCMenuBarItem *x = a[i], *y = b[i];
        if (![x.stableKey isEqualToString:y.stableKey]) return YES;
        if (x.isOffscreen != y.isOffscreen) return YES;
        if (x.isPinned != y.isPinned) return YES;
        if (x.windowID != y.windowID) return YES;
        if (fabs(x.frame.size.width - y.frame.size.width) > 4.0) return YES;
    }
    return NO;
}
