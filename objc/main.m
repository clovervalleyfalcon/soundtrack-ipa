#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonCrypto.h>

static NSString *MD5Hex(NSString *s) {
    const char *c = [s UTF8String];
    unsigned char d[CC_MD5_DIGEST_LENGTH];
    CC_MD5(c, (CC_LONG)strlen(c), d);
    NSMutableString *out = [NSMutableString string];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [out appendFormat:@"%02x", d[i]];
    return out;
}

@interface Bridge : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) WKWebView *web;
@end

@implementation Bridge

- (void)userContentController:(WKUserContentController *)ucc didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.body isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *body = message.body;
    NSNumber *mid = body[@"id"];
    NSString *action = body[@"action"];
    NSDictionary *args = [body[@"args"] isKindOfClass:[NSDictionary class]] ? body[@"args"] : @{};

    if ([action isEqualToString:@"charts"]) {
        [self reply:mid payload:@[
            @{@"id": @"douyin", @"name": @"抖音热歌"},
            @{@"id": @"huayu", @"name": @"华语热歌"},
            @{@"id": @"dj", @"name": @"DJ热歌"},
            @{@"id": @"top500", @"name": @"酷狗TOP500"}
        ]];
    } else if ([action isEqualToString:@"chart"]) {
        [self fetchChart:args[@"id"] page:[args[@"page"] integerValue] mid:mid];
    } else if ([action isEqualToString:@"resolve"]) {
        [self resolveTitle:args[@"title"] artist:args[@"artist"] hash:args[@"hash"] mid:mid];
    }
}

- (void)reply:(NSNumber *)mid payload:(id)payload {
    NSDictionary *obj = @{@"id": mid ?: @0, @"data": payload ?: @{}};
    [self sendJSON:obj];
}

- (void)replyError:(NSNumber *)mid message:(NSString *)msg {
    [self sendJSON:@{@"id": mid ?: @0, @"error": msg ?: @"unknown"}];
}

- (void)sendJSON:(NSDictionary *)obj {
    NSData *d = [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    if (!d) return;
    NSString *json = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    NSString *js = [NSString stringWithFormat:@"window.__bridgeReply(%@);", json];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.web evaluateJavaScript:js completionHandler:nil];
    });
}

- (void)getJSON:(NSString *)urlString completion:(void (^)(id obj, NSError *err))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { completion(nil, [NSError errorWithDomain:@"bridge" code:1 userInfo:nil]); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 15_4_1 like Mac OS X) AppleWebKit/605.1.15" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 15;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err || !data) { completion(nil, err ?: [NSError errorWithDomain:@"bridge" code:2 userInfo:nil]); return; }
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        completion(obj, obj ? nil : [NSError errorWithDomain:@"bridge" code:3 userInfo:nil]);
    }];
    [task resume];
}

- (void)fetchChart:(NSString *)cid page:(NSInteger)page mid:(NSNumber *)mid {
    if (page < 1) page = 1;
    NSString *url = nil;
    if ([cid isEqualToString:@"douyin"]) {
        url = [NSString stringWithFormat:@"http://mobilecdn.kugou.com/api/v3/special/song?specialid=8540649&page=%ld&pagesize=30&version=9108", (long)page];
    } else if ([cid isEqualToString:@"huayu"]) {
        url = [NSString stringWithFormat:@"http://mobilecdn.kugou.com/api/v3/special/song?specialid=1534571&page=%ld&pagesize=30&version=9108", (long)page];
    } else if ([cid isEqualToString:@"dj"]) {
        url = [NSString stringWithFormat:@"http://mobilecdn.kugou.com/api/v3/rank/song?rankid=24971&page=%ld&pagesize=30&version=9108", (long)page];
    } else {
        url = [NSString stringWithFormat:@"http://mobilecdn.kugou.com/api/v3/rank/song?rankid=8888&page=%ld&pagesize=30&version=9108", (long)page];
    }
    [self getJSON:url completion:^(id obj, NSError *err) {
        if (err || ![obj isKindOfClass:[NSDictionary class]]) { [self replyError:mid message:@"榜单请求失败"]; return; }
        NSDictionary *data = obj[@"data"];
        NSArray *info = [data[@"info"] isKindOfClass:[NSArray class]] ? data[@"info"] : @[];
        NSInteger total = [data[@"total"] integerValue];
        NSInteger base = (page - 1) * 30;
        NSMutableArray *songs = [NSMutableArray array];
        NSInteger idx = 0;
        for (NSDictionary *it in info) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            NSString *filename = [it[@"filename"] isKindOfClass:[NSString class]] ? it[@"filename"] : @"";
            NSString *title = filename;
            NSString *artist = @"";
            NSRange r = [filename rangeOfString:@" - "];
            if (r.location != NSNotFound) {
                artist = [filename substringToIndex:r.location];
                title = [filename substringFromIndex:NSMaxRange(r)];
            }
            NSInteger duration = [it[@"duration"] integerValue];
            NSString *durText = [NSString stringWithFormat:@"%ld:%02ld", (long)(duration / 60), (long)(duration % 60)];
            [songs addObject:@{
                @"index": @(base + idx + 1),
                @"title": title ?: @"",
                @"artist": artist ?: @"",
                @"duration": durText,
                @"hash": [it[@"hash"] isKindOfClass:[NSString class]] ? it[@"hash"] : @"",
                @"albumId": it[@"album_id"] ? [it[@"album_id"] description] : @""
            }];
            idx++;
        }
        NSInteger loaded = base + (NSInteger)info.count;
        BOOL hasMore = total > 0 ? (loaded < total) : (info.count >= 30);
        [self reply:mid payload:@{@"songs": songs, @"total": @(total > 0 ? total : loaded), @"hasMore": @(hasMore), @"page": @(page)}];
    }];
}

- (void)resolveTitle:(NSString *)title artist:(NSString *)artist hash:(NSString *)hash mid:(NSNumber *)mid {
    if (hash.length == 0) {
        NSString *kw = [NSString stringWithFormat:@"%@ %@", title ?: @"", artist ?: @""];
        NSCharacterSet *allowed = [NSCharacterSet URLQueryAllowedCharacterSet];
        NSString *enc = [kw stringByAddingPercentEncodingWithAllowedCharacters:allowed];
        NSString *url = [NSString stringWithFormat:@"http://mobilecdn.kugou.com/api/v3/search/song?keyword=%@&page=1&pagesize=10&format=json&showtype=1", enc];
        [self getJSON:url completion:^(id obj, NSError *err) {
            NSArray *info = [obj isKindOfClass:[NSDictionary class]] ? obj[@"data"][@"info"] : nil;
            if (![info isKindOfClass:[NSArray class]] || info.count == 0) {
                [self replyError:mid message:@"没搜到这首歌"];
                return;
            }
            NSDictionary *best = info[0];
            NSString *h = [best[@"hash"] isKindOfClass:[NSString class]] ? best[@"hash"] : @"";
            if (h.length == 0) { [self replyError:mid message:@"这首歌没有可用音源"]; return; }
            [self resolveByHash:h albumId:best[@"album_id"] mid:mid source:best[@"source"] ?: @""];
        }];
        return;
    }
    [self resolveByHash:hash albumId:nil mid:mid source:@""];
}

- (void)resolveByHash:(NSString *)hash albumId:(id)albumId mid:(NSNumber *)mid source:(NSString *)source {
    NSString *key = MD5Hex([hash stringByAppendingString:@"kgcloudv2"]);
    NSString *url = [NSString stringWithFormat:@"http://trackercdn.kugou.com/i/v2/?key=%@&hash=%@&br=hq&appid=1005&pid=2&cmd=25&behavior=play", key, hash];
    [self getJSON:url completion:^(id obj, NSError *err) {
        NSString *play = nil;
        if ([obj isKindOfClass:[NSDictionary class]]) {
            id u = obj[@"url"];
            if ([u isKindOfClass:[NSArray class]] && [u count] > 0) play = u[0];
            else if ([u isKindOfClass:[NSString class]]) play = u;
        }
        if (play.length > 0) {
            [self reply:mid payload:@{@"playUrl": play, @"source": source.length ? source : @"酷狗"}];
            return;
        }
        NSString *mid32 = MD5Hex([NSString stringWithFormat:@"%@%.0f", hash, [[NSDate date] timeIntervalSince1970]]);
        NSString *album = albumId ? [albumId description] : @"0";
        NSString *fb = [NSString stringWithFormat:@"https://wwwapi.kugou.com/yy/index.php?r=play/getdata&hash=%@&album_id=%@&mid=%@&platid=4&_=%.0f", hash, album, mid32, [[NSDate date] timeIntervalSince1970] * 1000];
        [self getJSON:fb completion:^(id obj2, NSError *err2) {
            NSString *p2 = nil;
            if ([obj2 isKindOfClass:[NSDictionary class]]) {
                id d = obj2[@"data"];
                if ([d isKindOfClass:[NSDictionary class]] && [d[@"play_url"] isKindOfClass:[NSString class]]) p2 = d[@"play_url"];
            }
            if (p2.length > 0) {
                [self reply:mid payload:@{@"playUrl": p2, @"source": source.length ? source : @"酷狗"}];
            } else {
                [self replyError:mid message:@"该曲目暂无可用音源"];
            }
        }];
    }];
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) Bridge *bridge;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback error:nil];
    [session setActive:YES error:nil];

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];

    WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
    cfg.allowsInlineMediaPlayback = YES;
    cfg.allowsAirPlayForMediaPlayback = YES;
    cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    @try {
        [cfg setValue:@YES forKey:@"allowUniversalAccessFromFileURLs"];
        [cfg setValue:@YES forKey:@"allowFileAccessFromFileURLs"];
    } @catch (NSException *e) {
    }

    self.bridge = [[Bridge alloc] init];
    [cfg.userContentController addScriptMessageHandler:self.bridge name:@"api"];

    self.webView = [[WKWebView alloc] initWithFrame:self.window.bounds configuration:cfg];
    self.bridge.web = self.webView;
    self.webView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.webView.backgroundColor = [UIColor blackColor];

    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor blackColor];
    [vc.view addSubview:self.webView];

    NSString *path = [[NSBundle mainBundle] pathForResource:@"index" ofType:@"html"];
    NSURL *url = [NSURL fileURLWithPath:path];
    [self.webView loadFileURL:url allowingReadAccessToURL:[NSURL fileURLWithPath:[[NSBundle mainBundle] bundlePath]]];

    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    return YES;
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
