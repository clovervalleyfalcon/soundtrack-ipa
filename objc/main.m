#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonCrypto.h>

static NSString *const kUA = @"Mozilla/5.0 (iPhone; CPU iPhone OS 15_4_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.4 Mobile/15E148 Safari/604.1";

static NSString *HTTPSify(NSString *u) {
    if ([u hasPrefix:@"http://"]) return [@"https://" stringByAppendingString:[u substringFromIndex:7]];
    return u;
}

static NSString *StripTags(NSString *s) {
    if (s.length == 0 || [s rangeOfString:@"<"].location == NSNotFound) return s ?: @"";
    NSString *r = s;
    for (NSString *t in @[@"<em>", @"</em>", @"<b>", @"</b>", @"<span>", @"</span>", @"<i>", @"</i>", @"<strong>", @"</strong>"]) {
        r = [r stringByReplacingOccurrencesOfString:t withString:@""];
    }
    return r;
}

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
        [self fetchChart:args[@"id"] page:[args[@"page"] integerValue] mid:mid retry:1];
    } else if ([action isEqualToString:@"resolve"]) {
        [self resolveTitle:args[@"title"] artist:args[@"artist"] hash:args[@"hash"] mid:mid];
    } else if ([action isEqualToString:@"search"]) {
        [self searchKeyword:args[@"keyword"] page:[args[@"page"] integerValue] mid:mid retry:1];
    } else if ([action isEqualToString:@"diag"]) {
        [self runDiag:mid];
    }
}

- (void)reply:(NSNumber *)mid payload:(id)payload {
    [self sendJSON:@{@"id": mid ?: @0, @"data": payload ?: @{}}];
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

// 依次尝试多条线路，任一成功即返回；失败原因串起来给前端看
- (void)getJSONAny:(NSArray<NSString *> *)urls at:(NSInteger)idx completion:(void (^)(id obj, NSString *errMsg))completion {
    if (idx >= (NSInteger)urls.count) {
        completion(nil, @"所有线路均失败");
        return;
    }
    NSString *u = urls[idx];
    NSURL *url = [NSURL URLWithString:u];
    if (!url) { [self getJSONAny:urls at:idx + 1 completion:completion]; return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 12;
    [req setValue:kUA forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"*/*" forHTTPHeaderField:@"Accept"];
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSString *why = nil;
        id obj = nil;
        if (err) {
            why = [NSString stringWithFormat:@"%@%ld", err.domain, (long)err.code];
        } else {
            NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
            if (code >= 400) {
                why = [NSString stringWithFormat:@"HTTP%ld", (long)code];
            } else if (!data.length) {
                why = @"空响应";
            } else {
                obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if (!obj) why = @"非JSON";
            }
        }
        if (obj) { completion(obj, nil); return; }
        NSLog(@"[bridge] fallback %@ -> %@", u, why);
        [weakSelf getJSONAny:urls at:idx + 1 completion:completion];
    }] resume];
}

- (void)fetchChart:(NSString *)cid page:(NSInteger)page mid:(NSNumber *)mid retry:(NSInteger)retry {
    if (page < 1) page = 1;
    NSString *path = nil;
    if ([cid isEqualToString:@"douyin"]) {
        path = [NSString stringWithFormat:@"/api/v3/special/song?specialid=8540649&page=%ld&pagesize=30&version=9108", (long)page];
    } else if ([cid isEqualToString:@"huayu"]) {
        path = [NSString stringWithFormat:@"/api/v3/special/song?specialid=1534571&page=%ld&pagesize=30&version=9108", (long)page];
    } else if ([cid isEqualToString:@"dj"]) {
        path = [NSString stringWithFormat:@"/api/v3/rank/song?rankid=24971&page=%ld&pagesize=30&version=9108", (long)page];
    } else {
        path = [NSString stringWithFormat:@"/api/v3/rank/song?rankid=8888&page=%ld&pagesize=30&version=9108", (long)page];
    }
    NSArray *bases = @[@"https://mobileservice.kugou.com", @"https://mobiles.kugou.com", @"http://mobilecdn.kugou.com"];
    NSMutableArray *urls = [NSMutableArray array];
    for (NSString *b in bases) [urls addObject:[b stringByAppendingString:path]];

    __weak typeof(self) weakSelf = self;
    [self getJSONAny:urls at:0 completion:^(id obj, NSString *errMsg) {
        if (errMsg || ![obj isKindOfClass:[NSDictionary class]]) {
            if (retry > 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf fetchChart:cid page:page mid:mid retry:retry - 1];
                });
                return;
            }
            [weakSelf replyError:mid message:[NSString stringWithFormat:@"榜单请求失败(%@)", errMsg ?: @"格式异常"]];
            return;
        }
        NSDictionary *d = obj[@"data"];
        NSArray *info = ([d isKindOfClass:[NSDictionary class]] && [d[@"info"] isKindOfClass:[NSArray class]]) ? d[@"info"] : @[];
        NSInteger total = [d isKindOfClass:[NSDictionary class]] ? [d[@"total"] integerValue] : 0;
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
            if (title.length == 0 && [it[@"songname"] isKindOfClass:[NSString class]]) title = it[@"songname"];
            if (artist.length == 0 && [it[@"singername"] isKindOfClass:[NSString class]]) artist = it[@"singername"];
            NSInteger duration = [it[@"duration"] integerValue];
            if (duration <= 0 && it[@"timelength"]) duration = [it[@"timelength"] integerValue] / 1000;
            NSString *durText = duration > 0 ? [NSString stringWithFormat:@"%ld:%02ld", (long)(duration / 60), (long)(duration % 60)] : @"--:--";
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
        NSInteger loaded = base + (NSInteger)songs.count;
        BOOL hasMore = total > 0 ? (loaded < total) : (songs.count >= 30);
        [weakSelf reply:mid payload:@{@"songs": songs, @"total": @(total > 0 ? total : loaded), @"hasMore": @(hasMore), @"page": @(page)}];
    }];
}

- (NSArray *)parseSongs:(NSArray *)info base:(NSInteger)base {
    NSMutableArray *songs = [NSMutableArray array];
    NSInteger idx = 0;
    for (NSDictionary *it in info) {
        if (![it isKindOfClass:[NSDictionary class]]) continue;
        NSString *filename = StripTags([it[@"filename"] isKindOfClass:[NSString class]] ? it[@"filename"] : @"");
        NSString *title = filename;
        NSString *artist = @"";
        NSRange r = [filename rangeOfString:@" - "];
        if (r.location != NSNotFound) {
            artist = StripTags([filename substringToIndex:r.location]);
            title = StripTags([filename substringFromIndex:NSMaxRange(r)]);
        }
        if (title.length == 0 && [it[@"songname"] isKindOfClass:[NSString class]]) title = StripTags(it[@"songname"]);
        if (artist.length == 0 && [it[@"singername"] isKindOfClass:[NSString class]]) artist = StripTags(it[@"singername"]);
        NSInteger duration = [it[@"duration"] integerValue];
        if (duration <= 0 && it[@"timelength"]) duration = [it[@"timelength"] integerValue] / 1000;
        NSString *durText = duration > 0 ? [NSString stringWithFormat:@"%ld:%02ld", (long)(duration / 60), (long)(duration % 60)] : @"--:--";
        NSString *h = [it[@"hash"] isKindOfClass:[NSString class]] ? it[@"hash"] : @"";
        if (h.length == 0) continue;
        [songs addObject:@{
            @"index": @(base + idx + 1),
            @"title": title ?: @"",
            @"artist": artist ?: @"",
            @"duration": durText,
            @"hash": h,
            @"albumId": it[@"album_id"] ? [it[@"album_id"] description] : @""
        }];
        idx++;
    }
    return songs;
}

- (void)searchKeyword:(NSString *)kw page:(NSInteger)page mid:(NSNumber *)mid retry:(NSInteger)retry {
    NSString *k = [kw isKindOfClass:[NSString class]] ? [kw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (k.length == 0) { [self replyError:mid message:@"请输入歌名或歌手"]; return; }
    if (page < 1) page = 1;
    NSString *enc = [k stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *path = [NSString stringWithFormat:@"/api/v3/search/song?keyword=%@&page=%ld&pagesize=30&format=json&showtype=1", enc, (long)page];
    NSArray *bases = @[@"https://mobileservice.kugou.com", @"https://mobiles.kugou.com", @"http://mobilecdn.kugou.com"];
    NSMutableArray *urls = [NSMutableArray array];
    for (NSString *b in bases) [urls addObject:[b stringByAppendingString:path]];
    __weak typeof(self) weakSelf = self;
    [self getJSONAny:urls at:0 completion:^(id obj, NSString *errMsg) {
        if (errMsg || ![obj isKindOfClass:[NSDictionary class]]) {
            if (retry > 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf searchKeyword:k page:page mid:mid retry:retry - 1];
                });
                return;
            }
            [weakSelf replyError:mid message:[NSString stringWithFormat:@"搜索失败(%@)", errMsg ?: @"格式异常"]];
            return;
        }
        NSDictionary *d = obj[@"data"];
        NSArray *info = ([d isKindOfClass:[NSDictionary class]] && [d[@"info"] isKindOfClass:[NSArray class]]) ? d[@"info"] : @[];
        NSInteger total = [d isKindOfClass:[NSDictionary class]] ? [d[@"total"] integerValue] : 0;
        NSInteger base = (page - 1) * 30;
        NSArray *songs = [weakSelf parseSongs:info base:base];
        if (!songs) songs = @[];
        NSInteger loaded = base + (NSInteger)songs.count;
        BOOL hasMore = total > 0 ? (loaded < total) : (info.count >= 30);
        [weakSelf reply:mid payload:@{@"songs": songs, @"total": @(total > 0 ? total : loaded), @"hasMore": @(hasMore), @"page": @(page), @"keyword": k}];
    }];
}

- (void)resolveTitle:(NSString *)title artist:(NSString *)artist hash:(NSString *)hash mid:(NSNumber *)mid {
    if (hash.length > 0) {
        [self resolveByHash:hash albumId:nil mid:mid];
        return;
    }
    NSString *kw = [NSString stringWithFormat:@"%@ %@", title ?: @"", artist ?: @""];
    NSString *enc = [kw stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *path = [NSString stringWithFormat:@"/api/v3/search/song?keyword=%@&page=1&pagesize=10&format=json&showtype=1", enc];
    NSArray *bases = @[@"https://mobileservice.kugou.com", @"https://mobiles.kugou.com", @"http://mobilecdn.kugou.com"];
    NSMutableArray *urls = [NSMutableArray array];
    for (NSString *b in bases) [urls addObject:[b stringByAppendingString:path]];

    __weak typeof(self) weakSelf = self;
    [self getJSONAny:urls at:0 completion:^(id obj, NSString *errMsg) {
        NSArray *info = nil;
        if ([obj isKindOfClass:[NSDictionary class]]) {
            id dd = obj[@"data"];
            if ([dd isKindOfClass:[NSDictionary class]] && [dd[@"info"] isKindOfClass:[NSArray class]]) info = dd[@"info"];
        }
        if (!info.count) {
            [weakSelf replyError:mid message:[NSString stringWithFormat:@"没搜到音源(%@)", errMsg ?: @"0结果"]];
            return;
        }
        NSDictionary *best = info[0];
        NSString *h = [best[@"hash"] isKindOfClass:[NSString class]] ? best[@"hash"] : @"";
        if (h.length == 0) { [weakSelf replyError:mid message:@"这首歌没有可用音源"]; return; }
        [weakSelf resolveByHash:h albumId:best[@"album_id"] mid:mid];
    }];
}

- (void)resolveByHash:(NSString *)hash albumId:(id)albumId mid:(NSNumber *)mid {
    NSString *key = MD5Hex([hash stringByAppendingString:@"kgcloudv2"]);
    NSString *path = [NSString stringWithFormat:@"/i/v2/?key=%@&hash=%@&br=hq&appid=1005&pid=2&cmd=25&behavior=play", key, hash];
    NSArray *urls = @[[@"https://trackercdn.kugou.com" stringByAppendingString:path],
                      [@"http://trackercdn.kugou.com" stringByAppendingString:path]];
    __weak typeof(self) weakSelf = self;
    [self getJSONAny:urls at:0 completion:^(id obj, NSString *errMsg) {
        NSString *play = nil;
        if ([obj isKindOfClass:[NSDictionary class]]) {
            id u = obj[@"url"];
            if ([u isKindOfClass:[NSArray class]] && [u count] > 0) play = u[0];
            else if ([u isKindOfClass:[NSString class]]) play = u;
        }
        if (play.length > 0) {
            [weakSelf reply:mid payload:@{@"playUrl": HTTPSify(play), @"source": @"酷狗"}];
            return;
        }
        [weakSelf fallbackPlay:hash albumId:albumId mid:mid firstError:errMsg];
    }];
}

- (void)fallbackPlay:(NSString *)hash albumId:(id)albumId mid:(NSNumber *)mid firstError:(NSString *)firstError {
    NSString *mid32 = MD5Hex([NSString stringWithFormat:@"%@%.0f", hash, [[NSDate date] timeIntervalSince1970]]);
    NSString *album = albumId ? [albumId description] : @"0";
    NSString *path = [NSString stringWithFormat:@"/yy/index.php?r=play/getdata&hash=%@&album_id=%@&mid=%@&platid=4&_=%.0f", hash, album, mid32, [[NSDate date] timeIntervalSince1970] * 1000];
    NSArray *urls = @[[@"https://wwwapi.kugou.com" stringByAppendingString:path]];
    __weak typeof(self) weakSelf = self;
    [self getJSONAny:urls at:0 completion:^(id obj, NSString *errMsg) {
        NSString *p2 = nil;
        if ([obj isKindOfClass:[NSDictionary class]]) {
            id d = obj[@"data"];
            if ([d isKindOfClass:[NSDictionary class]]) {
                id pu = d[@"play_url"];
                if ([pu isKindOfClass:[NSString class]]) p2 = pu;
                id bu = d[@"backup_url"];
                if (p2.length == 0 && [bu isKindOfClass:[NSString class]]) p2 = bu;
            }
        }
        if (p2.length > 0) {
            [weakSelf reply:mid payload:@{@"playUrl": HTTPSify(p2), @"source": @"酷狗"}];
        } else {
            [weakSelf replyError:mid message:[NSString stringWithFormat:@"无可播音源(%@/%@)", firstError ?: @"-", errMsg ?: @"-"]];
        }
    }];
}

- (void)runDiag:(NSNumber *)mid {
    NSMutableArray *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"系统 %@", [[UIDevice currentDevice] systemVersion]]];
    [lines addObject:@"线路测试："];
    NSArray *urls = @[@"https://mobileservice.kugou.com/api/v3/rank/song?rankid=8888&page=1&pagesize=1&version=9108",
                      @"http://mobilecdn.kugou.com/api/v3/rank/song?rankid=8888&page=1&pagesize=1&version=9108"];
    __block NSInteger done = 0;
    for (NSString *u in urls) {
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
        req.timeoutInterval = 10;
        [req setValue:kUA forHTTPHeaderField:@"User-Agent"];
        [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            NSString *tag = [u hasPrefix:@"https"] ? @"HTTPS" : @"HTTP";
            NSString *res;
            if (err) res = [NSString stringWithFormat:@"%@ 失败 %@%ld", tag, err.domain, (long)err.code];
            else res = [NSString stringWithFormat:@"%@ %ld / %lu 字节", tag, (long)[(NSHTTPURLResponse *)resp statusCode], (unsigned long)data.length];
            @synchronized (lines) {
                [lines addObject:res];
                done++;
                if (done == (NSInteger)urls.count) {
                    [self reply:mid payload:@{@"text": [lines componentsJoinedByString:@"\n"]}];
                }
            }
        }] resume];
    }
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
