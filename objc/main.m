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

static NSString *UrlEnc(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    NSMutableCharacterSet *cs = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
    [cs removeCharactersInString:@"&+=?#%"];
    return [s stringByAddingPercentEncodingWithAllowedCharacters:cs] ?: @"";
}

static NSString *Clamp(NSString *s) {
    return [s isKindOfClass:[NSString class]] ? s : @"";
}

// 去掉歌名里的 (Live)（DJ版）[片段] 这类备注，提高跨源命中率
static NSString *StripBrackets(NSString *s) {
    NSString *r = Clamp(s);
    NSArray *pairs = @[@[@"(", @")"], @[@"（", @"）"], @[@"[", @"]"], @[@"【", @"】"]];
    for (NSArray *p in pairs) {
        NSInteger guard = 0;
        while (guard++ < 8) {
            NSRange a = [r rangeOfString:p[0]];
            if (a.location == NSNotFound) break;
            NSRange tail = NSMakeRange(a.location, r.length - a.location);
            NSRange b = [r rangeOfString:p[1] options:0 range:tail];
            NSRange cut;
            if (b.location == NSNotFound) cut = a;
            else cut = NSMakeRange(a.location, NSMaxRange(b) - a.location);
            r = [r stringByReplacingCharactersInRange:cut withString:@""];
        }
    }
    return [r stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@interface Bridge : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) WKWebView *web;
- (NSInteger)durMs:(id)v;
- (NSDictionary *)bestCandidate:(NSArray *)cands target:(NSInteger)ms;
- (void)lyric:(NSDictionary *)args mid:(NSNumber *)mid;
- (void)lyricFallback:(NSNumber *)mid source:(NSString *)source srcId:(NSString *)srcId hash:(NSString *)hash;
- (void)lyricFinish:(NSNumber *)mid lrc:(NSString *)lrc hash:(NSString *)hash;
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
        [self resolveSong:args mid:mid];
    } else if ([action isEqualToString:@"search"]) {
        [self searchBySource:args[@"source"] keyword:args[@"keyword"] page:[args[@"page"] integerValue] mid:mid retry:1];
    } else if ([action isEqualToString:@"pickSource"]) {
        [self pickSource:args[@"current"] mid:mid];
    } else if ([action isEqualToString:@"diag"]) {
        [self runDiag:mid];
    } else if ([action isEqualToString:@"lyric"]) {
        [self lyric:args mid:mid];
    } else if ([action isEqualToString:@"kvGet"]) {
        NSString *key = args[@"key"];
        if (![key isKindOfClass:[NSString class]] || !key.length) {
            [self replyError:mid message:@"缺少 key"];
        } else {
            id v = [[NSUserDefaults standardUserDefaults] objectForKey:key];
            [self reply:mid payload:@{@"value": (v ?: @"")}];
        }
    } else if ([action isEqualToString:@"kvSet"]) {
        NSString *key = args[@"key"];
        id value = args[@"value"];
        if (![key isKindOfClass:[NSString class]] || !key.length) {
            [self replyError:mid message:@"缺少 key"];
        } else {
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            if (value == nil || value == [NSNull null]) [ud removeObjectForKey:key];
            else [ud setObject:value forKey:key];
            [ud synchronize];
            [self reply:mid payload:@{@"ok": @1}];
        }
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
            NSString *h = [it[@"hash"] isKindOfClass:[NSString class]] ? it[@"hash"] : @"";
            [songs addObject:@{
                @"index": @(base + idx + 1),
                @"title": title ?: @"",
                @"artist": artist ?: @"",
                @"duration": durText,
                @"hash": h,
                @"albumId": it[@"album_id"] ? [it[@"album_id"] description] : @"",
                @"srcId": h,
                @"source": @"kugou"
            }];
            idx++;
        }
        NSInteger loaded = base + (NSInteger)songs.count;
        BOOL hasMore = total > 0 ? (loaded < total) : (songs.count >= 30);
        [weakSelf reply:mid payload:@{@"songs": songs, @"total": @(total > 0 ? total : loaded), @"hasMore": @(hasMore), @"page": @(page)}];
    }];
}

- (NSArray *)parseSongs:(NSArray *)info base:(NSInteger)base source:(NSString *)source {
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
            @"albumId": it[@"album_id"] ? [it[@"album_id"] description] : @"",
            @"srcId": h,
            @"source": source ?: @"kugou"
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
        NSArray *songs = [weakSelf parseSongs:info base:base source:@"kugou"];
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

- (NSInteger)durMs:(id)v {
    if (![v isKindOfClass:[NSString class]]) return 0;
    NSString *s = [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!s.length) return 0;
    NSRange r = [s rangeOfString:@":"];
    if (r.location == NSNotFound) return [s integerValue];
    NSInteger m = [[s substringToIndex:r.location] integerValue];
    NSString *sec = [s substringFromIndex:r.location + 1];
    NSMutableString *digits = [NSMutableString string];
    for (NSUInteger i = 0; i < sec.length; i++) {
        unichar c = [sec characterAtIndex:i];
        if (c >= '0' && c <= '9') [digits appendFormat:@"%C", c];
        else break;
    }
    return (m * 60 + [digits integerValue]) * 1000;
}

- (NSDictionary *)bestCandidate:(NSArray *)cands target:(NSInteger)ms {
    if (![cands isKindOfClass:[NSArray class]] || !cands.count) return nil;
    NSDictionary *best = nil;
    NSInteger bestDiff = 0;
    for (id it in cands) {
        if (![it isKindOfClass:[NSDictionary class]]) continue;
        NSInteger d = [it[@"duration"] integerValue];
        NSInteger diff = (ms > 0 && d > 0) ? (d > ms ? d - ms : ms - d) : 0;
        if (!best || diff < bestDiff) {
            best = it;
            bestDiff = diff;
        }
    }
    return best;
}

- (void)lyric:(NSDictionary *)args mid:(NSNumber *)mid {
    NSString *hash = [args[@"hash"] isKindOfClass:[NSString class]] ? args[@"hash"] : @"";
    NSString *title = [args[@"title"] isKindOfClass:[NSString class]] ? args[@"title"] : @"";
    NSString *artist = [args[@"artist"] isKindOfClass:[NSString class]] ? args[@"artist"] : @"";
    NSString *source = [args[@"source"] isKindOfClass:[NSString class]] ? args[@"source"] : @"";
    NSString *srcId = [args[@"srcId"] isKindOfClass:[NSString class]] ? args[@"srcId"] : @"";
    NSInteger ms = [self durMs:args[@"duration"]];

    NSString *durStr = ms > 0 ? [NSString stringWithFormat:@"%ld", (long)ms] : @"";
    NSString *q = nil;
    if (hash.length) {
        q = [NSString stringWithFormat:@"https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&keyword=&duration=%@&hash=%@", durStr, hash];
    } else if (title.length) {
        NSString *kw = UrlEnc([NSString stringWithFormat:@"%@ %@", title, artist]);
        q = [NSString stringWithFormat:@"https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&keyword=%@&duration=%@&hash=", kw, durStr];
    }

    __weak typeof(self) weakSelf = self;
    if (!q) {
        [self lyricFallback:mid source:source srcId:srcId hash:hash];
        return;
    }
    [self getJSONAny:@[q] at:0 completion:^(id obj, NSString *errMsg) {
        NSDictionary *best = nil;
        if ([obj isKindOfClass:[NSDictionary class]]) {
            best = [weakSelf bestCandidate:obj[@"candidates"] target:ms];
        }
        if (!best) {
            [weakSelf lyricFallback:mid source:source srcId:srcId hash:hash];
            return;
        }
        NSString *du = [NSString stringWithFormat:@"https://lyrics.kugou.com/download?ver=1&client=pc&id=%@&accesskey=%@&fmt=lrc&charset=utf8", best[@"id"], best[@"accesskey"]];
        [weakSelf getJSONAny:@[du] at:0 completion:^(id o2, NSString *e2) {
            NSString *lrc = @"";
            if ([o2 isKindOfClass:[NSDictionary class]] && [o2[@"content"] isKindOfClass:[NSString class]]) {
                NSData *d = [[NSData alloc] initWithBase64EncodedString:o2[@"content"] options:NSDataBase64DecodingIgnoreUnknownCharacters];
                if (d.length) {
                    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
                    if (s) lrc = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                }
            }
            if (!lrc.length) {
                [weakSelf lyricFallback:mid source:source srcId:srcId hash:hash];
                return;
            }
            [weakSelf lyricFinish:mid lrc:lrc hash:hash];
        }];
    }];
}

- (void)lyricFallback:(NSNumber *)mid source:(NSString *)source srcId:(NSString *)srcId hash:(NSString *)hash {
    __weak typeof(self) weakSelf = self;
    if ([source isEqualToString:@"netease"] && srcId.length) {
        NSString *u = [NSString stringWithFormat:@"https://music.163.com/api/song/lyric?id=%@&lv=1&kv=1&tv=-1", srcId];
        [self getTextAny:@[u] at:0 headers:@{@"Referer": @"https://music.163.com/"} completion:^(NSString *txt, NSString *errMsg) {
            NSString *got = @"";
            NSData *d = [txt dataUsingEncoding:NSUTF8StringEncoding];
            id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
            if ([obj isKindOfClass:[NSDictionary class]]) {
                id l = obj[@"lrc"];
                if ([l isKindOfClass:[NSDictionary class]] && [l[@"lyric"] isKindOfClass:[NSString class]]) {
                    got = l[@"lyric"];
                }
            }
            if (got.length) {
                [weakSelf lyricFinish:mid lrc:got hash:hash];
            } else {
                [weakSelf lyricFinish:mid lrc:@"" hash:hash];
            }
        }];
        return;
    }
    [self lyricFinish:mid lrc:@"" hash:hash];
}

- (void)lyricFinish:(NSNumber *)mid lrc:(NSString *)lrc hash:(NSString *)hash {
    __weak typeof(self) weakSelf = self;
    if (!hash.length) {
        [self reply:mid payload:@{@"lrc": lrc ?: @"", @"pic": @""}];
        return;
    }
    NSString *u = [NSString stringWithFormat:@"https://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo&hash=%@", hash];
    [self getJSONAny:@[u] at:0 completion:^(id obj, NSString *errMsg) {
        NSString *pic = @"";
        if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"album_img"] isKindOfClass:[NSString class]]) {
            pic = [obj[@"album_img"] stringByReplacingOccurrencesOfString:@"{size}" withString:@"400"];
        }
        [weakSelf reply:mid payload:@{@"lrc": lrc ?: @"", @"pic": pic ?: @""}];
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

#pragma mark - 多音源

// 纯文本请求（可带 header），多线路回退
- (void)getTextAny:(NSArray<NSString *> *)urls at:(NSInteger)idx headers:(NSDictionary *)hdrs completion:(void (^)(NSString *text, NSString *errMsg))completion {
    if (idx >= (NSInteger)urls.count) { completion(nil, @"所有线路均失败"); return; }
    NSURL *url = [NSURL URLWithString:urls[idx]];
    if (!url) { [self getTextAny:urls at:idx + 1 headers:hdrs completion:completion]; return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 15;
    [req setValue:kUA forHTTPHeaderField:@"User-Agent"];
    for (NSString *k in hdrs) [req setValue:hdrs[k] forHTTPHeaderField:k];
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
        if (err || !data.length || code >= 400) {
            [weakSelf getTextAny:urls at:idx + 1 headers:hdrs completion:completion];
            return;
        }
        NSString *txt = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!txt.length) txt = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        if (!txt.length) { [weakSelf getTextAny:urls at:idx + 1 headers:hdrs completion:completion]; return; }
        completion(txt, nil);
    }] resume];
}

// HEAD 探测是不是真的音频（网易云版权受限会返回 HTML）
- (void)probeAudio:(NSString *)urlString headers:(NSDictionary *)hdrs completion:(void (^)(BOOL ok, NSString *finalUrl))completion {
    NSURL *u = [NSURL URLWithString:urlString];
    if (!u) { completion(NO, nil); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
    req.HTTPMethod = @"HEAD";
    req.timeoutInterval = 12;
    [req setValue:kUA forHTTPHeaderField:@"User-Agent"];
    for (NSString *k in hdrs) [req setValue:hdrs[k] forHTTPHeaderField:k];
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) { completion(NO, nil); return; }
        NSString *mime = Clamp(resp.MIMEType);
        NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
        BOOL ok = (code > 0 && code < 400) && ([mime containsString:@"audio"] || [mime containsString:@"mpeg"] || [mime containsString:@"octet"]);
        completion(ok, ok ? Clamp(resp.URL.absoluteString) : nil);
    }] resume];
}

- (void)pickSource:(NSString *)current mid:(NSNumber *)mid {
    NSString *cur = Clamp(current);
    NSArray *list = @[
        @{@"id": @"kugou", @"name": @"酷狗音乐"},
        @{@"id": @"kuwo", @"name": @"酷我音乐"},
        @{@"id": @"netease", @"name": @"网易云音乐"},
        @{@"id": @"migu", @"name": @"咪咕音乐"},
        @{@"id": @"qq", @"name": @"QQ音乐"}
    ];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *root = weakSelf.web.window.rootViewController;
        if (!root) { [weakSelf reply:mid payload:@{@"source": @"kugou"}]; return; }
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择音源"
                                                                       message:@"咪咕、QQ 在未登录时只提供曲库，播放会自动换源"
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSDictionary *it in list) {
            NSString *sid = it[@"id"];
            BOOL on = [sid isEqualToString:cur];
            NSString *label = on ? [NSString stringWithFormat:@"✓ %@", it[@"name"]] : it[@"name"];
            [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [weakSelf reply:mid payload:@{@"source": sid}];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            [weakSelf reply:mid payload:@{@"source": cur.length ? cur : @"kugou", @"cancel": @YES}];
        }]];
        id pop = [sheet popoverPresentationController];
        if (pop) {
            [pop setSourceView:weakSelf.web];
            [pop setSourceRect:CGRectMake(weakSelf.web.bounds.size.width / 2.0, 70, 1, 1)];
            [pop setPermittedArrowDirections:0];
        }
        [root presentViewController:sheet animated:YES completion:nil];
    });
}

- (void)searchBySource:(NSString *)source keyword:(NSString *)kw page:(NSInteger)page mid:(NSNumber *)mid retry:(NSInteger)retry {
    NSString *s = Clamp(source);
    if ([s isEqualToString:@"kuwo"]) { [self searchKuwo:kw page:page mid:mid]; return; }
    if ([s isEqualToString:@"netease"]) { [self searchNetease:kw page:page mid:mid]; return; }
    if ([s isEqualToString:@"migu"]) { [self searchMigu:kw page:page mid:mid]; return; }
    if ([s isEqualToString:@"qq"]) { [self searchQQ:kw page:page mid:mid]; return; }
    [self searchKeyword:kw page:page mid:mid retry:retry];
}

- (NSString *)cleanOddText:(NSString *)s {
    NSString *r = Clamp(s);
    r = [r stringByReplacingOccurrencesOfString:@"\\u0026" withString:@"&"];
    r = [r stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
    r = [r stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"];
    return [r stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// ===== 酷我 =====
- (void)searchKuwo:(NSString *)kw page:(NSInteger)page mid:(NSNumber *)mid {
    NSString *k = [Clamp(kw) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!k.length) { [self replyError:mid message:@"请输入歌名或歌手"]; return; }
    if (page < 1) page = 1;
    NSString *u = [NSString stringWithFormat:@"http://search.kuwo.cn/r.s?all=%@&ft=music&itemset=web_2013&client=kt&pn=%ld&rn=30&rformat=json&encoding=utf8", UrlEnc(k), (long)(page - 1)];
    __weak typeof(self) weakSelf = self;
    [self getTextAny:@[u] at:0 headers:@{@"Referer": @"http://www.kuwo.cn/"} completion:^(NSString *txt, NSString *errMsg) {
        if (!txt.length) { [weakSelf replyError:mid message:[NSString stringWithFormat:@"酷我搜索失败(%@)", errMsg ?: @"空响应"]]; return; }
        NSString *json = [txt stringByReplacingOccurrencesOfString:@"'" withString:@"\""];
        NSData *d = [json dataUsingEncoding:NSUTF8StringEncoding];
        id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if (![obj isKindOfClass:[NSDictionary class]]) { [weakSelf replyError:mid message:@"酷我返回格式异常"]; return; }
        NSArray *list = [obj[@"abslist"] isKindOfClass:[NSArray class]] ? obj[@"abslist"] : @[];
        NSInteger total = [obj[@"TOTAL"] integerValue];
        NSInteger base = (page - 1) * 30;
        NSMutableArray *songs = [NSMutableArray array];
        NSInteger idx = 0;
        for (NSDictionary *it in list) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            NSString *name = [weakSelf cleanOddText:it[@"SONGNAME"]];
            NSString *artist = [weakSelf cleanOddText:it[@"ARTIST"]];
            NSString *rid = [it[@"MUSICRID"] isKindOfClass:[NSString class]] ? it[@"MUSICRID"] : @"";
            if (!name.length || !rid.length) continue;
            NSInteger dur = [it[@"DURATION"] integerValue];
            NSString *durText = dur > 0 ? [NSString stringWithFormat:@"%ld:%02ld", (long)(dur / 60), (long)(dur % 60)] : @"--:--";
            [songs addObject:@{@"index": @(base + idx + 1), @"title": name, @"artist": artist,
                               @"duration": durText, @"hash": @"", @"albumId": @"",
                               @"srcId": rid, @"source": @"kuwo"}];
            idx++;
        }
        NSInteger loaded = base + (NSInteger)songs.count;
        BOOL hasMore = total > 0 ? (loaded < total) : (list.count >= 30);
        [weakSelf reply:mid payload:@{@"songs": songs, @"total": @(total > 0 ? total : loaded),
                                     @"hasMore": @(hasMore), @"page": @(page), @"keyword": k}];
    }];
}

// ===== 网易云 =====
- (void)searchNetease:(NSString *)kw page:(NSInteger)page mid:(NSNumber *)mid {
    NSString *k = [Clamp(kw) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!k.length) { [self replyError:mid message:@"请输入歌名或歌手"]; return; }
    if (page < 1) page = 1;
    NSString *u = [NSString stringWithFormat:@"https://music.163.com/api/search/get/web?s=%@&type=1&limit=30&offset=%ld", UrlEnc(k), (long)((page - 1) * 30)];
    __weak typeof(self) weakSelf = self;
    [self getTextAny:@[u] at:0 headers:@{@"Referer": @"https://music.163.com/", @"Cookie": @"appver=2.0.2"} completion:^(NSString *txt, NSString *errMsg) {
        if (!txt.length) { [weakSelf replyError:mid message:[NSString stringWithFormat:@"网易云搜索失败(%@)", errMsg ?: @"空响应"]]; return; }
        NSData *d = [txt dataUsingEncoding:NSUTF8StringEncoding];
        id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if (![obj isKindOfClass:[NSDictionary class]]) { [weakSelf replyError:mid message:@"网易云返回格式异常"]; return; }
        NSDictionary *res = [obj[@"result"] isKindOfClass:[NSDictionary class]] ? obj[@"result"] : @{};
        NSArray *list = [res[@"songs"] isKindOfClass:[NSArray class]] ? res[@"songs"] : @[];
        NSInteger total = [res[@"songCount"] integerValue];
        NSInteger base = (page - 1) * 30;
        NSMutableArray *songs = [NSMutableArray array];
        NSInteger idx = 0;
        for (NSDictionary *it in list) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            NSString *name = Clamp(it[@"name"]);
            if (!name.length) continue;
            NSMutableArray *names = [NSMutableArray array];
            if ([it[@"artists"] isKindOfClass:[NSArray class]]) {
                for (NSDictionary *a in it[@"artists"]) {
                    if ([a isKindOfClass:[NSDictionary class]] && Clamp(a[@"name"]).length) [names addObject:Clamp(a[@"name"])];
                }
            }
            NSString *artist = [names componentsJoinedByString:@"/"];
            id sidv = it[@"id"];
            NSString *sid = sidv ? [sidv description] : @"";
            if (!sid.length) continue;
            NSInteger ms = [it[@"duration"] integerValue];
            NSInteger dur = ms / 1000;
            NSString *durText = dur > 0 ? [NSString stringWithFormat:@"%ld:%02ld", (long)(dur / 60), (long)(dur % 60)] : @"--:--";
            [songs addObject:@{@"index": @(base + idx + 1), @"title": name, @"artist": artist,
                               @"duration": durText, @"hash": @"", @"albumId": @"",
                               @"srcId": sid, @"source": @"netease"}];
            idx++;
        }
        NSInteger loaded = base + (NSInteger)songs.count;
        BOOL hasMore = total > 0 ? (loaded < total) : (list.count >= 30);
        [weakSelf reply:mid payload:@{@"songs": songs, @"total": @(total > 0 ? total : loaded),
                                     @"hasMore": @(hasMore), @"page": @(page), @"keyword": k}];
    }];
}

// ===== 咪咕（能搜，播放需换源） =====
- (void)searchMigu:(NSString *)kw page:(NSInteger)page mid:(NSNumber *)mid {
    NSString *k = [Clamp(kw) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!k.length) { [self replyError:mid message:@"请输入歌名或歌手"]; return; }
    if (page < 1) page = 1;
    NSString *u = [NSString stringWithFormat:@"https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/search_all.do?text=%@&pageNo=%ld&pageSize=30&isCopyright=1&sort=1&searchSwitch=%%7B%%22song%%22%%3A1%%7D", UrlEnc(k), (long)page];
    __weak typeof(self) weakSelf = self;
    [self getTextAny:@[u] at:0 headers:@{@"channel": @"014000D", @"Referer": @"https://music.migu.cn/"} completion:^(NSString *txt, NSString *errMsg) {
        if (!txt.length) { [weakSelf replyError:mid message:[NSString stringWithFormat:@"咪咕搜索失败(%@)", errMsg ?: @"空响应"]]; return; }
        NSData *d = [txt dataUsingEncoding:NSUTF8StringEncoding];
        id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if (![obj isKindOfClass:[NSDictionary class]]) { [weakSelf replyError:mid message:@"咪咕返回格式异常"]; return; }
        NSDictionary *sr = [obj[@"songResultData"] isKindOfClass:[NSDictionary class]] ? obj[@"songResultData"] : @{};
        NSArray *list = [sr[@"result"] isKindOfClass:[NSArray class]] ? sr[@"result"] : @[];
        NSInteger total = [sr[@"totalCount"] integerValue];
        NSInteger base = (page - 1) * 30;
        NSMutableArray *songs = [NSMutableArray array];
        NSInteger idx = 0;
        for (NSDictionary *it in list) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            NSString *name = Clamp(it[@"name"]);
            if (!name.length) continue;
            NSMutableArray *names = [NSMutableArray array];
            if ([it[@"singerList"] isKindOfClass:[NSArray class]]) {
                for (NSDictionary *a in it[@"singerList"]) {
                    if ([a isKindOfClass:[NSDictionary class]] && Clamp(a[@"name"]).length) [names addObject:Clamp(a[@"name"])];
                }
            }
            NSString *artist = [names componentsJoinedByString:@"/"];
            NSString *cid = Clamp(it[@"contentId"]);
            NSString *crid = Clamp(it[@"copyrightId"]);
            if (!cid.length && !crid.length) continue;
            [songs addObject:@{@"index": @(base + idx + 1), @"title": name, @"artist": artist,
                               @"duration": @"--:--", @"hash": @"", @"albumId": @"",
                               @"srcId": cid.length ? cid : crid, @"source": @"migu"}];
            idx++;
        }
        NSInteger loaded = base + (NSInteger)songs.count;
        BOOL hasMore = total > 0 ? (loaded < total) : (list.count >= 30);
        [weakSelf reply:mid payload:@{@"songs": songs, @"total": @(total > 0 ? total : loaded),
                                     @"hasMore": @(hasMore), @"page": @(page), @"keyword": k}];
    }];
}

// ===== QQ（联想搜索，播放需换源） =====
- (void)searchQQ:(NSString *)kw page:(NSInteger)page mid:(NSNumber *)mid {
    NSString *k = [Clamp(kw) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!k.length) { [self replyError:mid message:@"请输入歌名或歌手"]; return; }
    NSString *u = [NSString stringWithFormat:@"https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?key=%@&format=json&g_tk=5381&loginUin=0&hostUin=0&inCharset=utf8&outCharset=utf-8&notice=0&platform=yqq&needNewCode=0", UrlEnc(k)];
    __weak typeof(self) weakSelf = self;
    [self getTextAny:@[u] at:0 headers:@{@"Referer": @"https://y.qq.com/"} completion:^(NSString *txt, NSString *errMsg) {
        if (!txt.length) { [weakSelf replyError:mid message:[NSString stringWithFormat:@"QQ音乐搜索失败(%@)", errMsg ?: @"空响应"]]; return; }
        NSData *d = [txt dataUsingEncoding:NSUTF8StringEncoding];
        id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if (![obj isKindOfClass:[NSDictionary class]]) { [weakSelf replyError:mid message:@"QQ音乐返回格式异常"]; return; }
        NSDictionary *root = obj[@"data"];
        NSDictionary *sg = (root && [root[@"song"] isKindOfClass:[NSDictionary class]]) ? root[@"song"] : @{};
        NSArray *list = [sg[@"itemlist"] isKindOfClass:[NSArray class]] ? sg[@"itemlist"] : @[];
        NSMutableArray *songs = [NSMutableArray array];
        NSInteger idx = 0;
        for (NSDictionary *it in list) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            NSString *name = Clamp(it[@"name"]);
            NSString *artist = Clamp(it[@"singer"]);
            NSString *smid = Clamp(it[@"mid"]);
            if (!name.length || !smid.length) continue;
            [songs addObject:@{@"index": @(idx + 1), @"title": name, @"artist": artist,
                               @"duration": @"--:--", @"hash": @"", @"albumId": @"",
                               @"srcId": smid, @"source": @"qq"}];
            idx++;
        }
        [weakSelf reply:mid payload:@{@"songs": songs, @"total": @((NSInteger)songs.count),
                                     @"hasMore": @NO, @"page": @1, @"keyword": k}];
    }];
}

// ===== 播放解析：按队列逐个源尝试 =====
- (void)resolveSong:(NSDictionary *)song mid:(NSNumber *)mid {
    NSString *source = Clamp(song[@"source"]);
    if (!source.length) source = @"kugou";
    NSString *srcId = Clamp(song[@"srcId"]);
    if (!srcId.length) srcId = Clamp(song[@"hash"]);
    NSString *title = Clamp(song[@"title"]);
    NSString *artist = Clamp(song[@"artist"]);

    NSMutableArray *plan = [NSMutableArray array];
    BOOL directable = ([source isEqualToString:@"kugou"] || [source isEqualToString:@"kuwo"] || [source isEqualToString:@"netease"]);
    if (directable && srcId.length) {
        [plan addObject:@{@"src": source, @"id": srcId, @"direct": @YES}];
    }
    for (NSString *s in @[@"kugou", @"kuwo", @"netease"]) {
        BOOL dup = NO;
        for (NSDictionary *p in plan) {
            if ([p[@"src"] isEqualToString:s] && [p[@"direct"] boolValue]) dup = YES;
        }
        if (!dup) [plan addObject:@{@"src": s, @"id": @"", @"direct": @NO}];
    }
    [self runPlan:plan index:0 title:title artist:artist mid:mid];
}

- (void)runPlan:(NSArray *)plan index:(NSInteger)i title:(NSString *)title artist:(NSString *)artist mid:(NSNumber *)mid {
    if (i >= (NSInteger)plan.count) {
        [self replyError:mid message:@"各家都没找到可播版本"];
        return;
    }
    NSDictionary *step = plan[i];
    NSString *src = step[@"src"];
    NSString *sid = Clamp(step[@"id"]);
    BOOL direct = [step[@"direct"] boolValue];
    __weak typeof(self) weakSelf = self;

    void (^next)(void) = ^{
        [weakSelf runPlan:plan index:i + 1 title:title artist:artist mid:mid];
    };

    void (^playWith)(NSString *ident) = ^(NSString *ident) {
        if (!ident.length) { next(); return; }
        if ([src isEqualToString:@"kugou"]) {
            [weakSelf kugouPlayByHash:ident mid:mid done:^(BOOL ok) { if (!ok) next(); }];
        } else if ([src isEqualToString:@"kuwo"]) {
            [weakSelf kuwoPlayByRid:ident mid:mid done:^(BOOL ok) { if (!ok) next(); }];
        } else {
            [weakSelf neteasePlayById:ident mid:mid done:^(BOOL ok) { if (!ok) next(); }];
        }
    };

    if (direct) { playWith(sid); return; }
    [self searchFirstIdIn:src title:title artist:artist completion:^(NSString *foundId) {
        playWith(foundId);
    }];
}

- (void)searchFirstIdIn:(NSString *)src title:(NSString *)title artist:(NSString *)artist completion:(void (^)(NSString *foundId))completion {
    NSString *base = StripBrackets(title);
    if (!base.length) base = Clamp(title);
    NSString *kw = [NSString stringWithFormat:@"%@ %@", base, StripBrackets(artist)];
    kw = [kw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!kw.length) { completion(nil); return; }
    NSString *enc = UrlEnc(kw);
    __weak typeof(self) weakSelf = self;

    if ([src isEqualToString:@"kugou"]) {
        NSString *path = [NSString stringWithFormat:@"/api/v3/search/song?keyword=%@&page=1&pagesize=5&format=json&showtype=1", enc];
        NSArray *bases = @[@"https://mobileservice.kugou.com", @"https://mobiles.kugou.com", @"http://mobilecdn.kugou.com"];
        NSMutableArray *urls = [NSMutableArray array];
        for (NSString *b in bases) [urls addObject:[b stringByAppendingString:path]];
        [self getJSONAny:urls at:0 completion:^(id obj, NSString *errMsg) {
            NSString *h = nil;
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = obj[@"data"];
                if ([d isKindOfClass:[NSDictionary class]] && [d[@"info"] isKindOfClass:[NSArray class]]) {
                    NSArray *arr = d[@"info"];
                    if (arr.count && [arr[0] isKindOfClass:[NSDictionary class]]) h = Clamp(arr[0][@"hash"]);
                }
            }
            completion(h.length ? h : nil);
        }];
        return;
    }

    if ([src isEqualToString:@"kuwo"]) {
        NSString *u = [NSString stringWithFormat:@"http://search.kuwo.cn/r.s?all=%@&ft=music&itemset=web_2013&client=kt&pn=0&rn=5&rformat=json&encoding=utf8", enc];
        [self getTextAny:@[u] at:0 headers:@{@"Referer": @"http://www.kuwo.cn/"} completion:^(NSString *txt, NSString *errMsg) {
            NSString *json = txt.length ? [txt stringByReplacingOccurrencesOfString:@"'" withString:@"\""] : @"";
            NSData *d = json.length ? [json dataUsingEncoding:NSUTF8StringEncoding] : nil;
            id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
            NSString *rid = nil;
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSArray *list = [obj[@"abslist"] isKindOfClass:[NSArray class]] ? obj[@"abslist"] : nil;
                if (list.count && [list[0] isKindOfClass:[NSDictionary class]]) rid = Clamp(list[0][@"MUSICRID"]);
            }
            completion(rid.length ? rid : nil);
        }];
        return;
    }

    NSString *u = [NSString stringWithFormat:@"https://music.163.com/api/search/get/web?s=%@&type=1&limit=5&offset=0", enc];
    [self getTextAny:@[u] at:0 headers:@{@"Referer": @"https://music.163.com/", @"Cookie": @"appver=2.0.2"} completion:^(NSString *txt, NSString *errMsg) {
        NSData *d = txt.length ? [txt dataUsingEncoding:NSUTF8StringEncoding] : nil;
        id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *sid = nil;
        if ([obj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *res = [obj[@"result"] isKindOfClass:[NSDictionary class]] ? obj[@"result"] : nil;
            NSArray *songs = (res && [res[@"songs"] isKindOfClass:[NSArray class]]) ? res[@"songs"] : nil;
            if (songs.count && [songs[0] isKindOfClass:[NSDictionary class]]) {
                id v = songs[0][@"id"];
                if (v) sid = [v description];
            }
        }
        completion(sid.length ? sid : nil);
    }];
}

- (void)kugouPlayByHash:(NSString *)hash mid:(NSNumber *)mid done:(void (^)(BOOL ok))done {
    if (!hash.length) { done(NO); return; }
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
            done(YES);
            return;
        }
        done(NO);
    }];
}

- (void)kuwoPlayByRid:(NSString *)rid mid:(NSNumber *)mid done:(void (^)(BOOL ok))done {
    if (!rid.length) { done(NO); return; }
    NSString *u = [NSString stringWithFormat:@"http://antiserver.kuwo.cn/anti.s?type=convert_url&format=mp3&response=url&rid=%@", UrlEnc(rid)];
    __weak typeof(self) weakSelf = self;
    [self getTextAny:@[u] at:0 headers:@{@"Referer": @"http://www.kuwo.cn/"} completion:^(NSString *txt, NSString *errMsg) {
        NSString *t = [Clamp(txt) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length > 10 && [t.lowercaseString hasPrefix:@"http"] && ([t containsString:@".mp3"] || [t containsString:@".m4a"])) {
            [weakSelf reply:mid payload:@{@"playUrl": HTTPSify(t), @"source": @"酷我"}];
            done(YES);
            return;
        }
        done(NO);
    }];
}

- (void)neteasePlayById:(NSString *)sid mid:(NSNumber *)mid done:(void (^)(BOOL ok))done {
    if (!sid.length) { done(NO); return; }
    NSString *u = [NSString stringWithFormat:@"https://music.163.com/song/media/outer/url?id=%@.mp3", sid];
    __weak typeof(self) weakSelf = self;
    [self probeAudio:u headers:@{@"Referer": @"https://music.163.com/"} completion:^(BOOL ok, NSString *finalUrl) {
        if (ok && finalUrl.length) {
            [weakSelf reply:mid payload:@{@"playUrl": HTTPSify(finalUrl), @"source": @"网易云"}];
            done(YES);
            return;
        }
        done(NO);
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
