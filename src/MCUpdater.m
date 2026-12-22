#import "MCUpdater.h"
#import <AppKit/AppKit.h>
#import "MCCommon.h"

@implementation MCUpdater

+ (void)checkForUpdatesInteractive {
    NSString *currentVer = MCAppVersionString();
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/Answer-version/MenuCenter/releases/latest"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"MenuCenter-Updater" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 10.0;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSApp activate];
            NSAlert *alert = [[NSAlert alloc] init];
            NSInteger statusCode = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;

            if (error || !data) {
                alert.messageText = MCLocalized(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = MCLocalized(@"无法连接到 GitHub，请稍后重试。", @"Could not connect to GitHub. Please try again later.");
                [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
                [alert runModal];
                return;
            }
            if (statusCode != 200) {
                alert.messageText = MCLocalized(@"检查更新失败", @"Update Check Failed");
                if (statusCode == 403 || statusCode == 429) {
                    alert.informativeText = MCLocalized(@"GitHub API 请求频率受限，请稍后再试。", @"GitHub API rate limit reached. Please try again later.");
                } else {
                    alert.informativeText = [NSString stringWithFormat:MCLocalized(@"服务器返回异常状态码（HTTP %ld）。", @"Unexpected server response (HTTP %ld)."), (long)statusCode];
                }
                [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
                [alert runModal];
                return;
            }

            NSError *jsonErr = nil;
            id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonErr];
            if (jsonErr || ![parsed isKindOfClass:[NSDictionary class]]) {
                alert.messageText = MCLocalized(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = MCLocalized(@"解析版本信息失败，请稍后重试。", @"Failed to parse release metadata.");
                [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
                [alert runModal];
                return;
            }

            NSDictionary *json = (NSDictionary *)parsed;
            NSString *tagName = json[@"tag_name"];
            NSString *htmlURL = json[@"html_url"] ?: @"https://github.com/Answer-version/MenuCenter/releases";
            if (![tagName isKindOfClass:[NSString class]] || tagName.length == 0) {
                alert.messageText = MCLocalized(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = MCLocalized(@"未获取到有效的最新版本信息。", @"No valid release tag returned.");
                [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
                [alert runModal];
                return;
            }

            NSString *latestVer = [tagName hasPrefix:@"v"] ? [tagName substringFromIndex:1] : tagName;
            if ([latestVer compare:currentVer options:NSNumericSearch] == NSOrderedDescending) {
                NSString *body = [json[@"body"] isKindOfClass:[NSString class]] ? json[@"body"] : @"";
                if (body.length > 360) {
                    body = [[body substringToIndex:360] stringByAppendingString:@"…"];
                }
                alert.messageText = [NSString stringWithFormat:MCLocalized(@"发现新版本 v%@", @"New Version Available: v%@"), latestVer];
                if (body.length > 0) {
                    alert.informativeText = [NSString stringWithFormat:MCLocalized(@"当前版本：v%@\n最新版本：v%@\n\n%@\n\n是否前往 GitHub Releases 下载更新？", @"Current: v%@\nLatest: v%@\n\n%@\n\nOpen GitHub Releases to download?"), currentVer, latestVer, body];
                } else {
                    alert.informativeText = [NSString stringWithFormat:MCLocalized(@"当前版本：v%@\n最新版本：v%@\n\n是否前往 GitHub Releases 下载更新？", @"Current: v%@\nLatest: v%@\n\nOpen GitHub Releases to download?"), currentVer, latestVer];
                }
                [alert addButtonWithTitle:MCLocalized(@"前往下载", @"Download")];
                [alert addButtonWithTitle:MCLocalized(@"稍后", @"Later")];
                if ([alert runModal] == NSAlertFirstButtonReturn) {
                    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:htmlURL]];
                }
            } else {
                alert.messageText = MCLocalized(@"已是最新版本", @"You're Up to Date");
                alert.informativeText = [NSString stringWithFormat:MCLocalized(@"当前版本 v%@ 已是最新版本。", @"MenuCenter v%@ is currently the newest version."), currentVer];
                [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
                [alert runModal];
            }
        });
    }] resume];
}

@end
