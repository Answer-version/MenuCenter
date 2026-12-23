#import "MCUpdater.h"
#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import "MCCommon.h"

static BOOL MCIsAllowedGitHubHTTPSURL(NSURL * _Nullable url) {
    if (!url) return NO;
    if (![url.scheme.lowercaseString isEqualToString:@"https"]) return NO;
    NSString *host = url.host.lowercaseString ?: @"";
    return ([host isEqualToString:@"github.com"] ||
            [host hasSuffix:@".github.com"] ||
            [host isEqualToString:@"githubusercontent.com"] ||
            [host hasSuffix:@".githubusercontent.com"]);
}

static NSString * _Nullable MCSHA256HexForFile(NSString *path) {
    NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:path];
    if (!stream) return nil;
    [stream open];
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t buf[32768];
    NSInteger readBytes = 0;
    while ((readBytes = [stream read:buf maxLength:sizeof(buf)]) > 0) {
        CC_SHA256_Update(&ctx, buf, (CC_LONG)readBytes);
    }
    [stream close];
    if (readBytes < 0) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static BOOL MCRunTool(NSString *launchPath, NSArray<NSString *> *args) {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:launchPath];
    task.arguments = args;
    task.standardOutput = [NSPipe pipe];
    task.standardError = [NSPipe pipe];
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) return NO;
    [task waitUntilExit];
    return (task.terminationStatus == 0);
}

@implementation MCUpdater

+ (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp activate];
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = title;
        alert.informativeText = message;
        [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
        [alert runModal];
    });
}

+ (void)downloadAndInstallZipURL:(NSURL *)zipURL shaURL:(NSURL *)shaURL releaseVersion:(NSString *)latestVer {
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *parentDir = [bundlePath stringByDeletingLastPathComponent];
    if (![bundlePath hasSuffix:@".app"] || ![fm isWritableFileAtPath:parentDir]) {
        [self showAlertWithTitle:MCLocalized(@"无法原地更新", @"Cannot Update in Place")
                         message:MCLocalized(@"当前安装目录不可写，请前往 GitHub Releases 手动下载替换。", @"Current install directory is not writable. Please download from GitHub Releases.")];
        return;
    }

    NSURLSession *session = [NSURLSession sharedSession];
    [[session dataTaskWithURL:shaURL completionHandler:^(NSData * _Nullable shaData, NSURLResponse * _Nullable shaResp, NSError * _Nullable shaErr) {
        NSInteger shaStatus = [shaResp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)shaResp).statusCode : 0;
        if (shaErr || !shaData || shaStatus != 200 || !MCIsAllowedGitHubHTTPSURL(shaResp.URL)) {
            [self showAlertWithTitle:MCLocalized(@"更新校验失败", @"Update Verification Failed")
                             message:MCLocalized(@"未能获取有效的 SHA-256 校验文件，已中止自动更新。", @"Could not fetch a valid SHA-256 checksum file. Update aborted.")];
            return;
        }
        NSString *shaText = [[NSString alloc] initWithData:shaData encoding:NSUTF8StringEncoding] ?: @"";
        NSArray<NSString *> *tokens = [[shaText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *expectedSHA = tokens.firstObject.lowercaseString ?: @"";
        if (expectedSHA.length != 64) {
            [self showAlertWithTitle:MCLocalized(@"更新校验失败", @"Update Verification Failed")
                             message:MCLocalized(@"校验文件格式异常，已中止自动更新。", @"Checksum file format is invalid. Update aborted.")];
            return;
        }

        [[session downloadTaskWithURL:zipURL completionHandler:^(NSURL * _Nullable location, NSURLResponse * _Nullable zipResp, NSError * _Nullable zipErr) {
            NSInteger zipStatus = [zipResp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)zipResp).statusCode : 0;
            if (zipErr || !location || zipStatus != 200 || !MCIsAllowedGitHubHTTPSURL(zipResp.URL)) {
                [self showAlertWithTitle:MCLocalized(@"下载更新失败", @"Download Failed")
                                 message:MCLocalized(@"无法从 GitHub 下载安装包，请稍后重试。", @"Could not download the package from GitHub.")];
                return;
            }

            NSString *tmpRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"MenuCenterUpdate-%@", [NSUUID UUID].UUIDString]];
            NSString *zipPath = [tmpRoot stringByAppendingPathComponent:@"MenuCenter-macOS-universal.zip"];
            NSString *extractDir = [tmpRoot stringByAppendingPathComponent:@"extracted"];
            NSError *fsErr = nil;
            if (![fm createDirectoryAtPath:extractDir withIntermediateDirectories:YES attributes:nil error:&fsErr] ||
                ![fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:zipPath] error:&fsErr]) {
                [fm removeItemAtPath:tmpRoot error:nil];
                [self showAlertWithTitle:MCLocalized(@"更新失败", @"Update Failed")
                                 message:MCLocalized(@"创建临时更新目录失败。", @"Failed to prepare temporary update directory.")];
                return;
            }

            NSString *actualSHA = MCSHA256HexForFile(zipPath);
            if (!actualSHA || ![actualSHA isEqualToString:expectedSHA]) {
                [fm removeItemAtPath:tmpRoot error:nil];
                [self showAlertWithTitle:MCLocalized(@"SHA-256 校验失败", @"SHA-256 Checksum Mismatch")
                                 message:MCLocalized(@"安装包哈希不匹配，已自动丢弃并停止更新。", @"Downloaded archive failed SHA-256 verification and was discarded.")];
                return;
            }

            NSString *newApp = [extractDir stringByAppendingPathComponent:@"MenuCenter.app"];
            if (!MCRunTool(@"/usr/bin/ditto", @[@"-x", @"-k", zipPath, extractDir]) ||
                ![fm fileExistsAtPath:newApp] ||
                !MCRunTool(@"/usr/bin/codesign", @[@"--verify", @"--deep", @"--strict", newApp])) {
                [fm removeItemAtPath:tmpRoot error:nil];
                [self showAlertWithTitle:MCLocalized(@"安装包校验失败", @"Package Verification Failed")
                                 message:MCLocalized(@"解压或签名校验未通过，已停止更新。", @"Archive extraction or code signature verification failed.")];
                return;
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                [NSApp activate];
                NSAlert *confirm = [[NSAlert alloc] init];
                confirm.messageText = [NSString stringWithFormat:MCLocalized(@"v%@ 已下载并校验通过", @"v%@ Ready to Install"), latestVer];
                confirm.informativeText = MCLocalized(@"SHA-256 与签名校验已通过。确认后将替换当前应用并重启。\n\n注意：若你此前使用本地自签证书安装，替换为 GitHub 通用包后系统可能提示重新授权「辅助功能 / 录屏」。", @"SHA-256 and signature checks passed. Click Install & Relaunch to replace the app.\n\nNote: If your current build uses a local self-signed certificate, macOS may ask you to re-grant Accessibility/Screen Recording once.");
                [confirm addButtonWithTitle:MCLocalized(@"安装并重启", @"Install & Relaunch")];
                [confirm addButtonWithTitle:MCLocalized(@"取消", @"Cancel")];
                if ([confirm runModal] != NSAlertFirstButtonReturn) {
                    [fm removeItemAtPath:tmpRoot error:nil];
                    return;
                }

                // Safe positional arguments prevent shell injection
                NSTask *swap = [[NSTask alloc] init];
                swap.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
                swap.arguments = @[
                    @"-c",
                    @"sleep 0.6; rm -rf \"$2\" && mv \"$1\" \"$2\" && open \"$2\"; rm -rf \"$3\"",
                    @"menucenter-updater",
                    newApp,
                    bundlePath,
                    tmpRoot
                ];
                NSError *launchErr = nil;
                if ([swap launchAndReturnError:&launchErr]) {
                    [NSApp terminate:nil];
                } else {
                    [fm removeItemAtPath:tmpRoot error:nil];
                    [self showAlertWithTitle:MCLocalized(@"重启安装失败", @"Install Failed")
                                     message:MCLocalized(@"无法启动替换脚本，请手动前往 GitHub Releases 更新。", @"Could not launch replacement helper.")];
                }
            });
        }] resume];
    }] resume];
}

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
            NSString *rawURL = [json[@"html_url"] isKindOfClass:[NSString class]] ? json[@"html_url"] : nil;
            NSURL *releaseURL = rawURL ? [NSURL URLWithString:rawURL] : nil;
            if (!MCIsAllowedGitHubHTTPSURL(releaseURL)) {
                releaseURL = [NSURL URLWithString:@"https://github.com/Answer-version/MenuCenter/releases"];
            }
            if (![tagName isKindOfClass:[NSString class]] || tagName.length == 0) {
                alert.messageText = MCLocalized(@"检查更新失败", @"Update Check Failed");
                alert.informativeText = MCLocalized(@"未获取到有效的最新版本信息。", @"No valid release tag returned.");
                [alert addButtonWithTitle:MCLocalized(@"好", @"OK")];
                [alert runModal];
                return;
            }

            NSURL *zipURL = nil;
            NSURL *shaURL = nil;
            NSArray *assets = [json[@"assets"] isKindOfClass:[NSArray class]] ? json[@"assets"] : @[];
            for (id a in assets) {
                if (![a isKindOfClass:[NSDictionary class]]) continue;
                NSString *name = [a[@"name"] isKindOfClass:[NSString class]] ? a[@"name"] : @"";
                NSString *dl = [a[@"browser_download_url"] isKindOfClass:[NSString class]] ? a[@"browser_download_url"] : nil;
                NSURL *dlURL = dl ? [NSURL URLWithString:dl] : nil;
                if (!MCIsAllowedGitHubHTTPSURL(dlURL)) continue;
                if ([name isEqualToString:@"MenuCenter-macOS-universal.zip"]) zipURL = dlURL;
                else if ([name isEqualToString:@"MenuCenter-macOS-universal.zip.sha256"]) shaURL = dlURL;
            }

            NSString *latestVer = [tagName hasPrefix:@"v"] ? [tagName substringFromIndex:1] : tagName;
            if (MCCompareSemanticVersions(latestVer, currentVer) == NSOrderedDescending) {
                NSString *body = [json[@"body"] isKindOfClass:[NSString class]] ? json[@"body"] : @"";
                if (body.length > 360) {
                    body = [[body substringToIndex:360] stringByAppendingString:@"…"];
                }
                alert.messageText = [NSString stringWithFormat:MCLocalized(@"发现新版本 v%@", @"New Version Available: v%@"), latestVer];
                if (body.length > 0) {
                    alert.informativeText = [NSString stringWithFormat:MCLocalized(@"当前版本：v%@\n最新版本：v%@\n\n%@", @"Current: v%@\nLatest: v%@\n\n%@"), currentVer, latestVer, body];
                } else {
                    alert.informativeText = [NSString stringWithFormat:MCLocalized(@"当前版本：v%@\n最新版本：v%@", @"Current: v%@\nLatest: v%@"), currentVer, latestVer];
                }
                BOOL canInApp = (zipURL != nil && shaURL != nil);
                if (canInApp) {
                    [alert addButtonWithTitle:MCLocalized(@"一键更新", @"Update Now")];
                    [alert addButtonWithTitle:MCLocalized(@"打开页面", @"Open Releases")];
                    [alert addButtonWithTitle:MCLocalized(@"稍后", @"Later")];
                    NSModalResponse r = [alert runModal];
                    if (r == NSAlertFirstButtonReturn) {
                        [self downloadAndInstallZipURL:zipURL shaURL:shaURL releaseVersion:latestVer];
                    } else if (r == NSAlertSecondButtonReturn) {
                        [[NSWorkspace sharedWorkspace] openURL:releaseURL];
                    }
                } else {
                    [alert addButtonWithTitle:MCLocalized(@"前往下载", @"Download")];
                    [alert addButtonWithTitle:MCLocalized(@"稍后", @"Later")];
                    if ([alert runModal] == NSAlertFirstButtonReturn) {
                        [[NSWorkspace sharedWorkspace] openURL:releaseURL];
                    }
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
