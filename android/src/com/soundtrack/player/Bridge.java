package com.soundtrack.player;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.DialogInterface;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class Bridge {

    static final String UA = "Mozilla/5.0 (Linux; Android 12; Pixel 5) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36";

    private static final String[] KS_BASES = {
            "https://mobileservice.kugou.com",
            "https://mobiles.kugou.com",
            "http://mobilecdn.kugou.com"
    };

    private final Activity act;
    private final WebView web;
    private final ExecutorService pool = Executors.newFixedThreadPool(4);
    private final Handler ui = new Handler(Looper.getMainLooper());
    private PowerManager.WakeLock wake;

    Bridge(Activity a, WebView w) {
        this.act = a;
        this.web = w;
    }

    private android.content.SharedPreferences prefs() {
        return act.getSharedPreferences("soundtrack", Context.MODE_PRIVATE);
    }

    // ================= 入口 =================

    @JavascriptInterface
    public void postMessage(final String raw) {
        pool.execute(new Runnable() {
            @Override
            public void run() {
                try {
                    JSONObject o = new JSONObject(raw);
                    int id = o.optInt("id", 0);
                    String action = o.optString("action", "");
                    JSONObject args = o.optJSONObject("args");
                    if (args == null) args = new JSONObject();
                    handle(id, action, args);
                } catch (Throwable t) {
                    // 静默，避免 WebView 崩溃
                }
            }
        });
    }

    private void handle(int id, String action, JSONObject args) {        try {
            if ("charts".equals(action)) {
                JSONArray a = new JSONArray();
                a.put(chip("douyin", "抖音热歌"));
                a.put(chip("huayu", "华语热歌"));
                a.put(chip("dj", "DJ热歌"));
                a.put(chip("top500", "酷狗TOP500"));
                reply(id, a);
            } else if ("chart".equals(action)) {
                chart(id, args.optString("id", ""), args.optInt("page", 1));
            } else if ("search".equals(action)) {
                search(id, args.optString("source", ""), args.optString("keyword", ""), args.optInt("page", 1));
            } else if ("resolve".equals(action)) {
                resolve(id, args);
            } else if ("pickSource".equals(action)) {
                pickSource(id, args.optString("current", ""));
            } else if ("wake".equals(action)) {
                setWake(args.optBoolean("on", false));
            } else if ("lyric".equals(action)) {
                lyric(id, args);
            } else if ("diag".equals(action)) {
                JSONObject p = new JSONObject();
                p.put("text", "系统 Android " + android.os.Build.VERSION.RELEASE + " / SDK " + android.os.Build.VERSION.SDK_INT);
                reply(id, p);
            } else if ("kvGet".equals(action)) {
                String key = args.optString("key", "");
                if (key.length() == 0) {
                    replyError(id, "缺少 key");
                } else {
                    String v = prefs().getString(key, "");
                    JSONObject p = new JSONObject();
                    p.put("value", v == null ? "" : v);
                    reply(id, p);
                }
            } else if ("kvSet".equals(action)) {
                String key = args.optString("key", "");
                if (key.length() == 0) {
                    replyError(id, "缺少 key");
                } else {
                    String v = args.optString("value", "");
                    prefs().edit().putString(key, v).commit();
                    JSONObject p = new JSONObject();
                    p.put("ok", 1);
                    reply(id, p);
                }
            }
        } catch (Throwable t) {
            replyError(id, "处理失败");
        }
    }

    // ================= 歌词 =================

    private void lyric(int id, JSONObject args) {
        String hash = args.optString("hash", "");
        String title = args.optString("title", "");
        String artist = args.optString("artist", "");
        String source = args.optString("source", "");
        String srcId = args.optString("srcId", "");
        int ms = durMs(args.optString("duration", ""));

        String lrc = "";
        String pic = "";

        String q = null;
        if (hash.length() > 0) {
            q = "https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&keyword=&duration="
                    + (ms > 0 ? String.valueOf(ms) : "") + "&hash=" + hash;
        } else if (title.length() > 0) {
            q = "https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&keyword="
                    + enc(title + " " + artist) + "&duration="
                    + (ms > 0 ? String.valueOf(ms) : "") + "&hash=";
        }
        if (q != null) {
            String body = httpGet(q, null, 15000);
            JSONObject cand = pickCandidate(body, ms);
            if (cand != null) {
                String du = "https://lyrics.kugou.com/download?ver=1&client=pc&id=" + cand.optString("id", "")
                        + "&accesskey=" + cand.optString("accesskey", "") + "&fmt=lrc&charset=utf8";
                lrc = decodeLrc(httpGet(du, null, 15000));
            }
        }

        if (lrc.length() == 0 && "netease".equals(source) && srcId.length() > 0) {
            Map<String, String> h = new HashMap<String, String>();
            h.put("Referer", "https://music.163.com/");
            String nb = httpGet("https://music.163.com/api/song/lyric?id=" + enc(srcId) + "&lv=1&kv=1&tv=-1", h, 15000);
            lrc = jsonLrc(nb);
            pic = neteasePic(httpGet("https://music.163.com/api/song/detail?ids=[" + enc(srcId) + "]", h, 15000));
        }

        if (pic.length() == 0 && hash.length() > 0) {
            pic = kugouPic(httpGet("https://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo&hash=" + hash, null, 15000));
        }

        try {
            JSONObject p = new JSONObject();
            p.put("lrc", lrc);
            p.put("pic", pic);
            reply(id, p);
        } catch (Throwable t) {
            replyError(id, "歌词解析失败");
        }
    }

    private static int durMs(String s) {
        if (s == null) return 0;
        s = s.trim();
        if (s.length() == 0) return 0;
        int i = s.indexOf(':');
        try {
            if (i > 0) {
                int m = Integer.parseInt(s.substring(0, i).trim());
                String sec = s.substring(i + 1).replaceAll("[^0-9].*$", "").trim();
                return (m * 60 + Integer.parseInt(sec)) * 1000;
            }
            return Integer.parseInt(s);
        } catch (Throwable t) {
            return 0;
        }
    }

    private static JSONObject pickCandidate(String body, int ms) {
        if (body == null) return null;
        try {
            JSONArray a = new JSONObject(body).optJSONArray("candidates");
            if (a == null || a.length() == 0) return null;
            JSONObject best = null;
            int bestDiff = Integer.MAX_VALUE;
            for (int i = 0; i < a.length(); i++) {
                JSONObject c = a.optJSONObject(i);
                if (c == null) continue;
                int d = c.optInt("duration", 0);
                int diff = (ms > 0 && d > 0) ? Math.abs(d - ms) : 0;
                if (best == null || diff < bestDiff) {
                    best = c;
                    bestDiff = diff;
                }
            }
            return best;
        } catch (Throwable t) {
            return null;
        }
    }

    private static String decodeLrc(String body) {
        if (body == null) return "";
        try {
            String b64 = new JSONObject(body).optString("content", "");
            if (b64.length() == 0) return "";
            byte[] raw = android.util.Base64.decode(b64, android.util.Base64.DEFAULT);
            return new String(raw, "UTF-8").trim();
        } catch (Throwable t) {
            return "";
        }
    }

    private static String jsonLrc(String body) {
        if (body == null) return "";
        try {
            JSONObject l = new JSONObject(body).optJSONObject("lrc");
            if (l == null) return "";
            String s = l.optString("lyric", "");
            return s == null ? "" : s.trim();
        } catch (Throwable t) {
            return "";
        }
    }

    private static String kugouPic(String body) {
        if (body == null) return "";
        try {
            String tpl = new JSONObject(body).optString("album_img", "");
            if (tpl.length() == 0) return "";
            return tpl.replace("{size}", "400");
        } catch (Throwable t) {
            return "";
        }
    }

    private static String neteasePic(String body) {
        if (body == null) return "";
        try {
            JSONArray a = new JSONObject(body).optJSONArray("songs");
            if (a == null || a.length() == 0) return "";
            JSONObject s = a.optJSONObject(0);
            if (s == null) return "";
            JSONObject al = s.optJSONObject("album");
            if (al == null) return "";
            return al.optString("picUrl", "");
        } catch (Throwable t) {
            return "";
        }
    }

    // ================= 回写 =================

    private void reply(int id, Object data) {
        try {
            JSONObject o = new JSONObject();
            o.put("id", id);
            o.put("data", data == null ? new JSONObject() : data);
            post(o);
        } catch (Exception e) {
            replyError(id, "回写失败");
        }
    }

    private void replyError(int id, String msg) {
        try {
            JSONObject o = new JSONObject();
            o.put("id", id);
            o.put("error", msg == null ? "unknown" : msg);
            post(o);
        } catch (Exception e) {
            // ignore
        }
    }

    private void post(final JSONObject o) {
        final String js = "window.__bridgeReply(" + o.toString() + ");";
        ui.post(new Runnable() {
            @Override
            public void run() {
                try {
                    if (web != null) web.evaluateJavascript(js, null);
                } catch (Throwable t) {
                    // ignore
                }
            }
        });
    }

    // ================= 工具 =================

    private static String md5(String s) {
        try {
            MessageDigest md = MessageDigest.getInstance("MD5");
            byte[] d = md.digest(s.getBytes("UTF-8"));
            StringBuilder sb = new StringBuilder();
            for (byte b : d) sb.append(String.format("%02x", b & 0xff));
            return sb.toString();
        } catch (Exception e) {
            return "";
        }
    }

    private static String enc(String s) {
        try {
            return URLEncoder.encode(s == null ? "" : s, "UTF-8").replace("+", "%20");
        } catch (Exception e) {
            return "";
        }
    }

    private static String https(String u) {
        if (u != null && u.startsWith("http://")) return "https://" + u.substring(7);
        return u;
    }

    private static String cleanText(String s) {
        if (s == null) return "";
        return s.replace("\\u0026", "&").replace("&nbsp;", " ").replace("\\/", "/").trim();
    }

    private static String stripBrackets(String s) {
        String r = s == null ? "" : s;
        String[][] pairs = {{"(", ")"}, {"（", "）"}, {"[", "]"}, {"【", "】"}};
        for (String[] p : pairs) {
            int guard = 0;
            while (guard++ < 8) {
                int a = r.indexOf(p[0]);
                if (a < 0) break;
                int b = r.indexOf(p[1], a);
                if (b < 0) {
                    r = r.substring(0, a);
                    break;
                }
                r = r.substring(0, a) + r.substring(b + p[1].length());
            }
        }
        return r.trim();
    }

    private static String durText(int sec) {
        if (sec <= 0) return "--:--";
        return String.format("%d:%02d", sec / 60, sec % 60);
    }

    private static String cnName(String src) {
        if ("kuwo".equals(src)) return "酷我";
        if ("netease".equals(src)) return "网易云";
        if ("migu".equals(src)) return "咪咕";
        if ("qq".equals(src)) return "QQ";
        return "酷狗";
    }

    private JSONObject chip(String id, String name) throws Exception {
        JSONObject o = new JSONObject();
        o.put("id", id);
        o.put("name", name);
        return o;
    }

    private JSONObject song(int idx, String title, String artist, String dur,
                            String hash, String album, String srcId, String source) throws Exception {
        JSONObject s = new JSONObject();
        s.put("index", idx);
        s.put("title", title == null ? "" : title);
        s.put("artist", artist == null ? "" : artist);
        s.put("duration", dur == null ? "--:--" : dur);
        s.put("hash", hash == null ? "" : hash);
        s.put("albumId", album == null ? "" : album);
        s.put("srcId", srcId == null ? "" : srcId);
        s.put("source", source == null ? "kugou" : source);
        return s;
    }

    private JSONObject payload(JSONArray songs, int total, boolean hasMore, int page, String kw) throws Exception {
        JSONObject p = new JSONObject();
        p.put("songs", songs);
        p.put("total", total);
        p.put("hasMore", hasMore);
        p.put("page", page);
        if (kw != null) p.put("keyword", kw);
        return p;
    }

    // ================= 网络 =================

    private String httpGet(String url, Map<String, String> headers, int timeoutMs) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setConnectTimeout(timeoutMs);
            c.setReadTimeout(timeoutMs);
            c.setInstanceFollowRedirects(true);
            c.setRequestProperty("User-Agent", UA);
            c.setRequestProperty("Accept", "*/*");
            if (headers != null) {
                for (Map.Entry<String, String> e : headers.entrySet()) {
                    c.setRequestProperty(e.getKey(), e.getValue());
                }
            }
            int code = c.getResponseCode();
            if (code >= 400) return null;
            InputStream in = c.getInputStream();
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
            in.close();
            String body = new String(bo.toByteArray(), "UTF-8");
            return body.length() == 0 ? null : body;
        } catch (Throwable t) {
            return null;
        } finally {
            if (c != null) {
                try { c.disconnect(); } catch (Throwable ignored) { }
            }
        }
    }

    private String httpGetAny(List<String> urls, Map<String, String> headers) {
        for (String u : urls) {
            String r = httpGet(u, headers, 15000);
            if (r != null) return r;
        }
        return null;
    }

    // 用 Range 取 1KB 判断是否真音频（顺带拿到 302 之后的 CDN 直链）
    private String probeAudio(String url, Map<String, String> headers) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setConnectTimeout(12000);
            c.setReadTimeout(12000);
            c.setInstanceFollowRedirects(true);
            c.setRequestProperty("User-Agent", UA);
            c.setRequestProperty("Range", "bytes=0-1023");
            if (headers != null) {
                for (Map.Entry<String, String> e : headers.entrySet()) {
                    c.setRequestProperty(e.getKey(), e.getValue());
                }
            }
            int code = c.getResponseCode();
            if (code >= 400) return null;
            String ct = c.getContentType();
            String finalUrl = c.getURL().toString();
            if (ct == null) return null;
            String low = ct.toLowerCase();
            if (low.contains("audio") || low.contains("mpeg") || low.contains("octet")) {
                return finalUrl.length() > 0 ? finalUrl : null;
            }
            return null;
        } catch (Throwable t) {
            return null;
        } finally {
            if (c != null) {
                try { c.disconnect(); } catch (Throwable ignored) { }
            }
        }
    }

    // ================= 榜单 =================

    private void chart(int id, String cid, int page) {
        if (page < 1) page = 1;
        String path;
        if ("douyin".equals(cid)) {
            path = "/api/v3/special/song?specialid=8540649&page=" + page + "&pagesize=30&version=9108";
        } else if ("huayu".equals(cid)) {
            path = "/api/v3/special/song?specialid=1534571&page=" + page + "&pagesize=30&version=9108";
        } else if ("dj".equals(cid)) {
            path = "/api/v3/rank/song?rankid=24971&page=" + page + "&pagesize=30&version=9108";
        } else {
            path = "/api/v3/rank/song?rankid=8888&page=" + page + "&pagesize=30&version=9108";
        }
        List<String> urls = new ArrayList<String>();
        for (String b : KS_BASES) urls.add(b + path);

        String body = httpGetAny(urls, null);
        if (body == null) {
            replyError(id, "榜单请求失败(网络)");
            return;
        }
        try {
            JSONObject root = new JSONObject(body);
            JSONObject d = root.optJSONObject("data");
            if (d == null) {
                replyError(id, "榜单数据异常");
                return;
            }
            JSONArray info = d.optJSONArray("info");
            if (info == null) info = new JSONArray();
            int total = d.optInt("total", 0);
            int base = (page - 1) * 30;
            JSONArray songs = new JSONArray();
            int idx = 0;
            for (int i = 0; i < info.length(); i++) {
                JSONObject it = info.optJSONObject(i);
                if (it == null) continue;
                String filename = it.optString("filename", "");
                String title = filename;
                String artist = "";
                int cut = filename.indexOf(" - ");
                if (cut >= 0) {
                    artist = filename.substring(0, cut);
                    title = filename.substring(cut + 3);
                }
                if (title.length() == 0) title = it.optString("songname", "");
                if (artist.length() == 0) artist = it.optString("singername", "");
                int dur = it.optInt("duration", 0);
                if (dur <= 0 && it.has("timelength")) dur = it.optInt("timelength", 0) / 1000;
                String h = it.optString("hash", "");
                String album = it.optString("album_id", "");
                songs.put(song(base + idx + 1, title, artist, durText(dur), h, album, h, "kugou"));
                idx++;
            }
            int loaded = base + songs.length();
            boolean hasMore = total > 0 ? loaded < total : songs.length() >= 30;
            reply(id, payload(songs, total > 0 ? total : loaded, hasMore, page, null));
        } catch (Exception e) {
            replyError(id, "榜单解析失败");
        }
    }

    // ================= 搜索分发 =================

    private void search(int id, String source, String kw, int page) {
        if ("kuwo".equals(source)) {
            searchKuwo(id, kw, page);
        } else if ("netease".equals(source)) {
            searchNetease(id, kw, page);
        } else if ("migu".equals(source)) {
            searchMigu(id, kw, page);
        } else if ("qq".equals(source)) {
            searchQQ(id, kw, page);
        } else {
            searchKugou(id, kw, page);
        }
    }

    private void searchKugou(int id, String kw, int page) {
        String k = kw == null ? "" : kw.trim();
        if (k.length() == 0) {
            replyError(id, "请输入歌名或歌手");
            return;
        }
        if (page < 1) page = 1;
        String path = "/api/v3/search/song?keyword=" + enc(k) + "&page=" + page + "&pagesize=30&format=json&showtype=1";
        List<String> urls = new ArrayList<String>();
        for (String b : KS_BASES) urls.add(b + path);

        String body = httpGetAny(urls, null);
        if (body == null) {
            replyError(id, "搜索失败(网络)");
            return;
        }
        try {
            JSONObject root = new JSONObject(body);
            JSONObject d = root.optJSONObject("data");
            if (d == null) {
                replyError(id, "搜索数据异常");
                return;
            }
            JSONArray info = d.optJSONArray("info");
            if (info == null) info = new JSONArray();
            int total = d.optInt("total", 0);
            int base = (page - 1) * 30;
            JSONArray songs = new JSONArray();
            int idx = 0;
            for (int i = 0; i < info.length(); i++) {
                JSONObject it = info.optJSONObject(i);
                if (it == null) continue;
                String filename = it.optString("filename", "");
                String title = filename;
                String artist = "";
                int cut = filename.indexOf(" - ");
                if (cut >= 0) {
                    artist = filename.substring(0, cut);
                    title = filename.substring(cut + 3);
                }
                if (title.length() == 0) title = it.optString("songname", "");
                if (artist.length() == 0) artist = it.optString("singername", "");
                int dur = it.optInt("duration", 0);
                if (dur <= 0 && it.has("timelength")) dur = it.optInt("timelength", 0) / 1000;
                String h = it.optString("hash", "");
                if (h.length() == 0) continue;
                songs.put(song(base + idx + 1, title, artist, durText(dur), h,
                        it.optString("album_id", ""), h, "kugou"));
                idx++;
            }
            int loaded = base + songs.length();
            boolean hasMore = total > 0 ? loaded < total : songs.length() >= 30;
            reply(id, payload(songs, total > 0 ? total : loaded, hasMore, page, k));
        } catch (Exception e) {
            replyError(id, "搜索解析失败");
        }
    }

    private void searchKuwo(int id, String kw, int page) {
        String k = kw == null ? "" : kw.trim();
        if (k.length() == 0) {
            replyError(id, "请输入歌名或歌手");
            return;
        }
        if (page < 1) page = 1;
        String u = "http://search.kuwo.cn/r.s?all=" + enc(k) + "&ft=music&itemset=web_2013&client=kt&pn="
                + (page - 1) + "&rn=30&rformat=json&encoding=utf8";
        Map<String, String> hd = new HashMap<String, String>();
        hd.put("Referer", "http://www.kuwo.cn/");

        String body = httpGet(u, hd, 15000);
        if (body == null) {
            replyError(id, "酷我搜索失败(网络)");
            return;
        }
        try {
            JSONObject root = new JSONObject(body.replace('\'', '"'));
            JSONArray list = root.optJSONArray("abslist");
            if (list == null) list = new JSONArray();
            int total = root.optInt("TOTAL", 0);
            int base = (page - 1) * 30;
            JSONArray songs = new JSONArray();
            int idx = 0;
            for (int i = 0; i < list.length(); i++) {
                JSONObject it = list.optJSONObject(i);
                if (it == null) continue;
                String name = cleanText(it.optString("SONGNAME", ""));
                String artist = cleanText(it.optString("ARTIST", ""));
                String rid = it.optString("MUSICRID", "");
                if (name.length() == 0 || rid.length() == 0) continue;
                int dur = it.optInt("DURATION", 0);
                songs.put(song(base + idx + 1, name, artist, durText(dur), "", "", rid, "kuwo"));
                idx++;
            }
            int loaded = base + songs.length();
            boolean hasMore = total > 0 ? loaded < total : list.length() >= 30;
            reply(id, payload(songs, total > 0 ? total : loaded, hasMore, page, k));
        } catch (Exception e) {
            replyError(id, "酷我返回格式异常");
        }
    }

    private void searchNetease(int id, String kw, int page) {
        String k = kw == null ? "" : kw.trim();
        if (k.length() == 0) {
            replyError(id, "请输入歌名或歌手");
            return;
        }
        if (page < 1) page = 1;
        String u = "https://music.163.com/api/search/get/web?s=" + enc(k) + "&type=1&limit=30&offset=" + ((page - 1) * 30);
        Map<String, String> hd = new HashMap<String, String>();
        hd.put("Referer", "https://music.163.com/");
        hd.put("Cookie", "appver=2.0.2");

        String body = httpGet(u, hd, 15000);
        if (body == null) {
            replyError(id, "网易云搜索失败(网络)");
            return;
        }
        try {
            JSONObject root = new JSONObject(body);
            JSONObject res = root.optJSONObject("result");
            if (res == null) {
                replyError(id, "网易云返回格式异常");
                return;
            }
            JSONArray list = res.optJSONArray("songs");
            if (list == null) list = new JSONArray();
            int total = res.optInt("songCount", 0);
            int base = (page - 1) * 30;
            JSONArray songs = new JSONArray();
            int idx = 0;
            for (int i = 0; i < list.length(); i++) {
                JSONObject it = list.optJSONObject(i);
                if (it == null) continue;
                String name = it.optString("name", "");
                if (name.length() == 0) continue;
                StringBuilder sb = new StringBuilder();
                JSONArray artists = it.optJSONArray("artists");
                if (artists != null) {
                    for (int j = 0; j < artists.length(); j++) {
                        JSONObject a = artists.optJSONObject(j);
                        if (a == null) continue;
                        String an = a.optString("name", "");
                        if (an.length() > 0) {
                            if (sb.length() > 0) sb.append("/");
                            sb.append(an);
                        }
                    }
                }
                String sid = it.optString("id", "");
                if (sid.length() == 0) continue;
                int dur = it.optInt("duration", 0) / 1000;
                songs.put(song(base + idx + 1, name, sb.toString(), durText(dur), "", "", sid, "netease"));
                idx++;
            }
            int loaded = base + songs.length();
            boolean hasMore = total > 0 ? loaded < total : list.length() >= 30;
            reply(id, payload(songs, total > 0 ? total : loaded, hasMore, page, k));
        } catch (Exception e) {
            replyError(id, "网易云解析失败");
        }
    }

    private void searchMigu(int id, String kw, int page) {
        String k = kw == null ? "" : kw.trim();
        if (k.length() == 0) {
            replyError(id, "请输入歌名或歌手");
            return;
        }
        if (page < 1) page = 1;
        String u = "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/search_all.do?text=" + enc(k)
                + "&pageNo=" + page + "&pageSize=30&isCopyright=1&sort=1&searchSwitch=%7B%22song%22%3A1%7D";
        Map<String, String> hd = new HashMap<String, String>();
        hd.put("channel", "014000D");
        hd.put("Referer", "https://music.migu.cn/");

        String body = httpGet(u, hd, 15000);
        if (body == null) {
            replyError(id, "咪咕搜索失败(网络)");
            return;
        }
        try {
            JSONObject root = new JSONObject(body);
            JSONObject sr = root.optJSONObject("songResultData");
            if (sr == null) {
                replyError(id, "咪咕返回格式异常");
                return;
            }
            JSONArray list = sr.optJSONArray("result");
            if (list == null) list = new JSONArray();
            int total = sr.optInt("totalCount", 0);
            int base = (page - 1) * 30;
            JSONArray songs = new JSONArray();
            int idx = 0;
            for (int i = 0; i < list.length(); i++) {
                JSONObject it = list.optJSONObject(i);
                if (it == null) continue;
                String name = it.optString("name", "");
                if (name.length() == 0) continue;
                StringBuilder sb = new StringBuilder();
                JSONArray singers = it.optJSONArray("singerList");
                if (singers != null) {
                    for (int j = 0; j < singers.length(); j++) {
                        JSONObject a = singers.optJSONObject(j);
                        if (a == null) continue;
                        String an = a.optString("name", "");
                        if (an.length() > 0) {
                            if (sb.length() > 0) sb.append("/");
                            sb.append(an);
                        }
                    }
                }
                String cid = it.optString("contentId", "");
                String crid = it.optString("copyrightId", "");
                String ident = cid.length() > 0 ? cid : crid;
                if (ident.length() == 0) continue;
                songs.put(song(base + idx + 1, name, sb.toString(), "--:--", "", "", ident, "migu"));
                idx++;
            }
            int loaded = base + songs.length();
            boolean hasMore = total > 0 ? loaded < total : list.length() >= 30;
            reply(id, payload(songs, total > 0 ? total : loaded, hasMore, page, k));
        } catch (Exception e) {
            replyError(id, "咪咕解析失败");
        }
    }

    private void searchQQ(int id, String kw, int page) {
        String k = kw == null ? "" : kw.trim();
        if (k.length() == 0) {
            replyError(id, "请输入歌名或歌手");
            return;
        }
        String u = "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?key=" + enc(k)
                + "&format=json&g_tk=5381&loginUin=0&hostUin=0&inCharset=utf8&outCharset=utf-8"
                + "&notice=0&platform=yqq&needNewCode=0";
        Map<String, String> hd = new HashMap<String, String>();
        hd.put("Referer", "https://y.qq.com/");

        String body = httpGet(u, hd, 15000);
        if (body == null) {
            replyError(id, "QQ音乐搜索失败(网络)");
            return;
        }
        try {
            JSONObject root = new JSONObject(body);
            JSONObject data = root.optJSONObject("data");
            JSONObject sg = data == null ? null : data.optJSONObject("song");
            JSONArray list = sg == null ? null : sg.optJSONArray("itemlist");
            if (list == null) list = new JSONArray();
            JSONArray songs = new JSONArray();
            int idx = 0;
            for (int i = 0; i < list.length(); i++) {
                JSONObject it = list.optJSONObject(i);
                if (it == null) continue;
                String name = it.optString("name", "");
                String mid = it.optString("mid", "");
                if (name.length() == 0 || mid.length() == 0) continue;
                songs.put(song(idx + 1, name, it.optString("singer", ""), "--:--", "", "", mid, "qq"));
                idx++;
            }
            reply(id, payload(songs, songs.length(), false, 1, k));
        } catch (Exception e) {
            replyError(id, "QQ音乐解析失败");
        }
    }

    // ================= 解析播放地址 =================

    private void resolve(int id, JSONObject o) {
        String source = o.optString("source", "kugou");
        if (source.length() == 0) source = "kugou";
        String srcId = o.optString("srcId", "");
        if (srcId.length() == 0) srcId = o.optString("hash", "");
        String title = o.optString("title", "");
        String artist = o.optString("artist", "");

        List<String[]> plan = new ArrayList<String[]>();
        boolean directable = "kugou".equals(source) || "kuwo".equals(source) || "netease".equals(source);
        if (directable && srcId.length() > 0) {
            plan.add(new String[]{source, srcId, "1"});
        }
        String[] order = {"kugou", "kuwo", "netease"};
        for (String s : order) {
            boolean dup = false;
            for (String[] p : plan) {
                if (p[0].equals(s) && "1".equals(p[2])) dup = true;
            }
            if (!dup) plan.add(new String[]{s, "", "0"});
        }

        for (String[] step : plan) {
            String src = step[0];
            String ident = step[1];
            if (!"1".equals(step[2])) {
                ident = searchFirstId(src, title, artist);
            }
            if (ident == null || ident.length() == 0) continue;
            String url = playBy(src, ident);
            if (url != null && url.length() > 0) {
                JSONObject p = new JSONObject();
                try {
                    p.put("playUrl", https(url));
                    p.put("source", cnName(src));
                } catch (Exception e) {
                    // ignore
                }
                reply(id, p);
                return;
            }
        }
        replyError(id, "各家都没找到可播版本");
    }

    private String playBy(String src, String ident) {
        if (ident == null || ident.length() == 0) return null;
        if ("kugou".equals(src)) return kugouUrl(ident);
        if ("kuwo".equals(src)) return kuwoUrl(ident);
        if ("netease".equals(src)) return neteaseUrl(ident);
        return null;
    }

    private String kugouUrl(String hash) {
        String key = md5(hash + "kgcloudv2");
        String path = "/i/v2/?key=" + key + "&hash=" + hash + "&br=hq&appid=1005&pid=2&cmd=25&behavior=play";
        String body = httpGetAny(Arrays.asList("https://trackercdn.kugou.com" + path,
                "http://trackercdn.kugou.com" + path), null);
        if (body == null) return null;
        try {
            JSONObject o = new JSONObject(body);
            JSONArray arr = o.optJSONArray("url");
            if (arr != null && arr.length() > 0) {
                String s = arr.optString(0, "");
                if (s.length() > 0) return s;
            }
            String one = o.optString("url", "");
            return one.length() > 0 ? one : null;
        } catch (Exception e) {
            return null;
        }
    }

    private String kuwoUrl(String rid) {
        String u = "http://antiserver.kuwo.cn/anti.s?type=convert_url&format=mp3&response=url&rid=" + enc(rid);
        Map<String, String> hd = new HashMap<String, String>();
        hd.put("Referer", "http://www.kuwo.cn/");
        String body = httpGet(u, hd, 15000);
        if (body == null) return null;
        String t = body.trim();
        String low = t.toLowerCase();
        if (t.length() > 10 && low.startsWith("http") && (low.contains(".mp3") || low.contains(".m4a"))) {
            return t;
        }
        return null;
    }

    private String neteaseUrl(String sid) {
        String u = "https://music.163.com/song/media/outer/url?id=" + sid + ".mp3";
        Map<String, String> hd = new HashMap<String, String>();
        hd.put("Referer", "https://music.163.com/");
        return probeAudio(u, hd);
    }

    private String searchFirstId(String src, String title, String artist) {
        String base = stripBrackets(title);
        if (base.length() == 0) base = title == null ? "" : title;
        String kw = (base + " " + stripBrackets(artist)).trim();
        if (kw.length() == 0) return null;
        String e = enc(kw);

        if ("kugou".equals(src)) {
            String path = "/api/v3/search/song?keyword=" + e + "&page=1&pagesize=5&format=json&showtype=1";
            List<String> urls = new ArrayList<String>();
            for (String b : KS_BASES) urls.add(b + path);
            String body = httpGetAny(urls, null);
            if (body == null) return null;
            try {
                JSONObject root = new JSONObject(body);
                JSONObject d = root.optJSONObject("data");
                JSONArray info = d == null ? null : d.optJSONArray("info");
                if (info == null || info.length() == 0) return null;
                JSONObject first = info.optJSONObject(0);
                return first == null ? null : first.optString("hash", "");
            } catch (Exception ex) {
                return null;
            }
        }

        if ("kuwo".equals(src)) {
            String u = "http://search.kuwo.cn/r.s?all=" + e
                    + "&ft=music&itemset=web_2013&client=kt&pn=0&rn=5&rformat=json&encoding=utf8";
            Map<String, String> hd = new HashMap<String, String>();
            hd.put("Referer", "http://www.kuwo.cn/");
            String body = httpGet(u, hd, 15000);
            if (body == null) return null;
            try {
                JSONObject root = new JSONObject(body.replace('\'', '"'));
                JSONArray list = root.optJSONArray("abslist");
                if (list == null || list.length() == 0) return null;
                JSONObject first = list.optJSONObject(0);
                return first == null ? null : first.optString("MUSICRID", "");
            } catch (Exception ex) {
                return null;
            }
        }

        String u = "https://music.163.com/api/search/get/web?s=" + e + "&type=1&limit=5&offset=0";
        Map<String, String> hd = new HashMap<String, String>();
        hd.put("Referer", "https://music.163.com/");
        hd.put("Cookie", "appver=2.0.2");
        String body = httpGet(u, hd, 15000);
        if (body == null) return null;
        try {
            JSONObject root = new JSONObject(body);
            JSONObject res = root.optJSONObject("result");
            JSONArray list = res == null ? null : res.optJSONArray("songs");
            if (list == null || list.length() == 0) return null;
            JSONObject first = list.optJSONObject(0);
            return first == null ? null : first.optString("id", "");
        } catch (Exception ex) {
            return null;
        }
    }

    // ================= 原生 UI =================

    private void pickSource(final int id, final String cur) {
        ui.post(new Runnable() {
            @Override
            public void run() {
                try {
                    final String[] ids = {"kugou", "kuwo", "netease", "migu", "qq"};
                    final String[] names = {"酷狗音乐", "酷我音乐", "网易云音乐", "咪咕音乐", "QQ音乐"};
                    String[] shown = new String[names.length];
                    for (int i = 0; i < names.length; i++) {
                        shown[i] = ids[i].equals(cur) ? ("✓ " + names[i]) : names[i];
                    }
                    new AlertDialog.Builder(act)
                            .setTitle("选择音源")
                            .setItems(shown, new DialogInterface.OnClickListener() {
                                @Override
                                public void onClick(DialogInterface d, int which) {
                                    try {
                                        JSONObject p = new JSONObject();
                                        p.put("source", ids[which]);
                                        reply(id, p);
                                    } catch (Exception e) {
                                        replyError(id, "选择失败");
                                    }
                                }
                            })
                            .setNegativeButton("取消", new DialogInterface.OnClickListener() {
                                @Override
                                public void onClick(DialogInterface d, int which) {
                                    try {
                                        JSONObject p = new JSONObject();
                                        p.put("source", cur.length() > 0 ? cur : "kugou");
                                        p.put("cancel", true);
                                        reply(id, p);
                                    } catch (Exception e) {
                                        replyError(id, "取消失败");
                                    }
                                }
                            })
                            .show();
                } catch (Throwable t) {
                    replyError(id, "无法打开选择框");
                }
            }
        });
    }

    private void setWake(boolean on) {
        try {
            if (on) {
                if (wake == null) {
                    PowerManager pm = (PowerManager) act.getSystemService(Context.POWER_SERVICE);
                    wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "soundtrack:play");
                    wake.setReferenceCounted(false);
                }
                if (!wake.isHeld()) wake.acquire(6L * 60L * 60L * 1000L);
            } else {
                if (wake != null && wake.isHeld()) wake.release();
            }
        } catch (Throwable t) {
            // ignore
        }
    }
}
