# 声轨音乐 · iPhone 版（iOS 15.4.1 / iPhone 12 Pro）

一个极简 WKWebView 壳，打开电脑上跑的 MusicDL 网页播放器。
界面、榜单、播放全部还是电脑那套，手机只是"远程窗口"。

> 说明：IPA 必须由 Xcode 的 iOS 工具链编译产出，Windows 上无法生成可运行的 IPA。
> 本目录给的是**完整可编译工程**，你用下面任一方式各跑一次，就能拿到 IPA。

---

## 方式一：GitHub Actions 云端编译（不用 Mac，推荐）

免费，公开仓库不消耗额度，全程约 3~5 分钟。

1. 在 GitHub 新建一个仓库（public 或 private 都行）。
2. 把本目录**里面的所有文件**（含 `.github` 隐藏目录）上传到仓库根目录。
   网页上传注意：拖拽 `.github` 文件夹进去，或用 GitHub Desktop。
3. 进入仓库 → **Actions** 标签 → 左侧选 `Build unsigned IPA` → 右侧 **Run workflow**。
4. 跑完点进这次运行，页面最下方 **Artifacts** 里下载 `SoundTrack-unsigned-ipa`，解压得到
   `SoundTrack-unsigned.ipa`。

> 推送到 `main`/`master` 分支也会自动触发编译。

## 方式二：手上有 Mac

```bash
bash build-mac.sh
```

产物：`SoundTrack-unsigned.ipa`（同一目录）。

若想在 Mac 上直接带证书装到手机，改用：
```bash
xcodegen generate && open SoundTrack.xcodeproj
```
在 Xcode 里选你的 Team，插上手机 Run 即可（免费 Apple ID 签名 7 天有效）。

---

## 装到 iPhone（iOS 15.4.1）

拿到的是**未签名 IPA**，按你手头的条件选一种：

| 条件 | 做法 |
|---|---|
| 已装 **TrollStore**（iOS 15.4.1 支持） | 把 IPA 传到手机（AirDrop / 文件 App / 微信文件传输助手），用 TrollStore 打开 → Install，永久可用 |
| **AltStore / Sideloadly** | 电脑端用这些工具 + 你的 Apple ID 重签安装；免费账号 7 天需重签 |
| 有自己的**开发者证书** | 用 iOS App Signer / Sideloadly 重签后再装 |

重签时 Bundle ID 可随意改（默认 `local.soundtrack.player`）。

---

## 用之前，电脑这边要做两件事

1. **让服务监听局域网**（默认已经是 `0.0.0.0`）：
   启动后控制台会打印 `Phone : http://192.168.0.110:5000`。
   想改回只允许本机：设环境变量 `HOST=127.0.0.1` 再启动。
2. **放行 5000 端口**（已加过防火墙规则 `MusicDL Web 5000`）。
   如果换网络环境后连不上，管理员 CMD 执行：
   ```
   netsh advfirewall firewall add rule name="MusicDL Web 5000" dir=in action=allow protocol=TCP localport=5000
   ```

手机端第一次打开会弹**"允许访问本地网络"**，必须点允许，否则一直转圈连不上。

## 电脑 IP 变了怎么办

路由器 DHCP 可能换地址，两种处理：

- 路由器里把电脑 MAC 绑定固定 IP（一劳永逸）；
- 或改 `Sources/PlayerViewController.swift` 第 8 行的 `serverURLString`，重新编译一次。

## 已经为你处理好的 iOS 细节

- `NSAllowsArbitraryLoads` + `NSAllowsLocalNetworking`：允许 http 访问局域网（否则 iOS 直接拦截）
- `NSLocalNetworkUsageDescription`：本地网络权限弹窗的中文说明
- `mediaTypesRequiringUserActionForPlayback = []`：不拦自动播放（榜单点击后异步解析再播放，iOS 默认会拒绝）
- `UIBackgroundModes = audio` + `AVAudioSession(.playback)`：锁屏、切后台继续放歌
- 横屏 + 竖屏都支持；连不上时显示中文提示和"点此重试"，不是白屏

## 目录结构

```
project.yml                      XcodeGen 工程描述（改 Bundle ID / 版本在这里）
Sources/AppDelegate.swift        启动、后台音频
Sources/PlayerViewController.swift  WKWebView 壳（第 8 行是服务器地址）
Support/Info.plist               权限与 ATS 配置
Assets.xcassets/AppIcon.appiconset  图标（已按你的播放器图标生成全尺寸）
.github/workflows/build-ipa.yml  云端编译流水线
build-mac.sh                     Mac 一键编译脚本
```

## 已知限制

- 必须和电脑在同一个 Wi-Fi；电脑关机/播放器没启动就用不了（壳会显示重试提示）。
- 走的是局域网 http，不加密，同一网络内别人也能访问这个播放器（无密码）。
- App Store 上不了架（不是给上架用的），仅个人设备侧载。
