#import <AppKit/AppKit.h>
#import "MCAppDelegate.h"

int main(int __unused argc, const char * __unused argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        MCAppDelegate *delegate = [[MCAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
