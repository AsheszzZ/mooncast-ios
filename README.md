# 月映 · MoonCast iOS 客户端（第三方开源）

> 非官方、第三方编写的 iOS 客户端。界面复用 [月映 · MoonCast](https://github.com/xiaohui1/mooncast) 自带的响应式网页端（登录、发现、搜片、片库、追更、一起看控制台等功能与网页端 100% 同步），通过与官方 Android 客户端相同的 `window.MoonCastNative` 桥接契约，把播放、选集、进度上报交给 iOS 原生播放器（AVPlayer）。

- 协议：AGPL-3.0（与上游月映保持一致）
- 平台：iPhone，iOS 16.0+（网页壳竖屏，原生播放器支持横屏全屏）
- 当前版本：v1.1.1（对齐上游 v1.7.1 的移动端播放器交互）
- 构建产物：未签名 IPA（用 Sideloadly / LiveContainer / AltStore 安装）

---

## 1. 它是怎么工作的

```
┌──────────────────────── 月映 iOS 客户端 ─────────────────────────┐
│  SwiftUI 引导页/设置页      WKWebView（加载你的月映服务器网页端）   │
│        │                        │  window.MoonCastNative 桥        │
│        │                  ┌─────┴───────────────┐                │
│        │                  │ openPlayer(payload) │ ...            │
│        ▼                  ▼                     ▼                │
│  原生 API 客户端 ◄── 原生播放器 NativePlayerViewController        │
│  /api/v1/play /preview /history /rooms ...  →  AVPlayer(HLS 优先) │
└──────────────────────────────────────────────────────────────────┘
```

- **界面外壳**：`WKWebView` 加载 `http(s)://你的月映地址/`，在 `documentStart` 注入 [BridgeScript.swift](MoonCast/Web/BridgeScript.swift)，暴露 `getCapabilities / openPlayer / openServerSettings / checkUpdate / copyDiagnosticLogs / syncAuthToken / setStatusBarDarkIcons`。网页端检测到 `MoonCastNative.openPlayer` 后会自动切换为「原生壳」模式（与官方 Android 端完全同一套逻辑，已在 1.6.0 与 1.7.0 前端代码中核对过字段）。
- **原生播放器**：解码取流与官方 Android 播放器保持同一套接口调用顺序：
  - 影库/房间：`GET /api/v1/play/{fid}?client=apk` 或 `GET /api/v1/rooms/{roomId}/play?client=apk&episode_id=...`
  - 分享预览：`POST /api/v1/preview/prepare` → `POST /api/v1/preview/{id}/switch-share-file`（会话失效时自动重建）+ 60s 心跳 + 退出时 `DELETE /api/v1/preview/{id}`
  - 观看历史：每 10s 与退出时 `PUT /api/v1/history`（`media_key / title / quark_fid / episode_name / position_sec / duration_sec / poster_path / share_url / share_pwd / share_fid`）
- **播放格式策略**：Android 端有 libmpv 兜底，iOS 的 AVPlayer 不能解 MKV / 原盘 REMUX，因此 iOS 端**优先播放服务端签发的 HLS 转码流**（`transcodes[].m3u8_url`，即 `/api/v1/stream/m3u8/{fid}?res=...&token=...`），按「设置 → 默认起播画质」或服务端 `recommended_resolution` 选择最接近的档位；只有当原片是 MP4/MOV 且没有转码流时才回退到原画直链。
- **画质切换（v1.1.0）**：照搬官方 Android 端 `showQualityPicker()` 的逻辑，把 `/api/v1/play` 返回的 `original`（仅 MP4/MOV 可播时列出）与 `transcodes` 逐档枚举成画质列表，点右上角画质胶囊即可切换；切换时保留当前播放进度与倍速，切集自动沿用手动选择的画质。
- **为什么没移植 macOS 播放器**：上游桌面端是 Rust/Tauri 壳 + 内置 mpv 0.42（IPC + ASS 自绘 OSC + 本地多线程 Range 代理 + 鼠标/快捷键/窗口拖拽），属于桌面形态；iOS 禁止执行外部二进制，mpv 无法直接套用，交互模型也不同。因此移动端形态对齐官方 Android（Media3 ↔ AVPlayer），只借鉴桌面端的「默认起播画质」和画质胶囊设计。
- **退出播放**：先落盘历史 → 销毁预览会话（非影库的临时预览）→ 回调 `window.__mooncastNativeCallback('onPlayerClosed', {...})`，网页端随即刷新「继续观看」。

## 2. 功能清单

已实现：

- 首次启动：服务器地址填写、规范化（自动补 `http://`、去掉路径/Hash/多余斜杠）、`/api/v1/health` 连通性检测、最近使用记录、忽略检测仍然进入
- 网页端全部功能（登录/注册/验证码、发现、搜片、片库、追更、一起看房间控制台、设置、密码修改等均为网页端原生能力）
- 原生播放器：HLS 转码优先、**画质切换（原画 MP4 / 4K / 1080P / 720P …，切集沿用，保留进度）**、**横屏全屏按钮 + 双击画面切换横竖屏**、自动续播（`resumeSec`）、选集面板、自动连播下一集、上一集/下一集、拖动进度、0.5x–2.0x 倍速、缓冲/加载/错误状态、后台音频
- 原生桥：`openServerSettings` → 原生「客户端设置」面板（修改服务器、重新加载、清除登录状态、默认清晰度、复制诊断日志、关于）
- 登录令牌与 WKWebView Cookie 双向同步，原生请求同时携带 `Authorization: Bearer` 与 `Cookie`
- 浅色/深色主题跟随网页端，状态栏图标自动反色

暂未实现（v1）：

- 外挂字幕 / 在线字幕 / PGS 图形字幕、弹幕（原生播放器不渲染这些，转码 HLS 内嵌字幕以服务端为准）
- 「一起看」在原生播放器内的进度同步（房间模式目前按普通点播播放，不参与 WebSocket 同步；可在网页端使用房间播放）
- 原盘 MKV / REMUX / 杜比视界直通（依赖服务器 HLS 转码；服务器未返回转码流时会给出明确错误提示）
- 应用内更新（`checkUpdate` 仅提示）
- iPad 原生适配（目标设备为 iPhone，iPad 以兼容模式运行）
- App Store 上架（私有云影院类应用不适合公开审核，仅面向自用侧载）

## 3. 目录结构

```
mooncast-ios/
├── project.yml                      # XcodeGen 工程描述（生成 MoonCast.xcodeproj）
├── .github/workflows/build-unsigned-ipa.yml  # GitHub Actions：macOS 云端构建未签名 IPA
├── LICENSE                          # AGPL-3.0
└── MoonCast/
    ├── Info.plist                   # ATS 允许 HTTP、后台音频、本地网络权限说明等
    ├── Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
    ├── App/
    │   ├── AppDelegate.swift        # @main，创建窗口
    │   ├── RootViewController.swift # 引导页 / 主壳切换
    │   ├── AppSettings.swift        # 服务器地址、令牌、清晰度偏好
    │   ├── DiagnosticLog.swift      # 内存环形日志（供「复制诊断日志」）
    │   └── Theme.swift              # 颜色体系
    ├── Networking/
    │   ├── Models.swift             # PlayInfo / 预览会话 / MoonCastNative 播放载荷解析
    │   └── MoonCastAPI.swift        # /api/v1 客户端
    ├── Web/
    │   ├── BridgeScript.swift       # 注入 JS：window.MoonCastNative
    │   └── WebShellViewController.swift # WKWebView 容器 + 桥消息 + JS 弹窗 + 错误页
    ├── UI/
    │   ├── ServerSetupView.swift    # 首次启动引导页
    │   └── SettingsView.swift       # 客户端设置面板
    └── Player/
        ├── StreamResolver.swift     # 选流：枚举全部可播画质（HLS 优先、MP4/MOV 兜底）
        ├── PlayerViewModel.swift    # 播放器 UI 状态
        ├── PlayerOverlayView.swift  # 自定义播放控件（SwiftUI）
        └── NativePlayerViewController.swift # AVPlayer 播放/取流/历史/预览会话
```

## 4. 构建：GitHub Actions 云构建未签名 IPA（Windows 可用，无需 Mac）

前提：有一个 GitHub 账号（免费账号即可）。

1. 在 GitHub 新建一个空仓库（私有/公开均可，例如 `mooncast-ios`），不要在网页端初始化 README。
2. 在本目录初始化并推送：
   ```bash
   cd mooncast-ios
   git init
   git add .
   git commit -m "feat: MoonCast iOS client v1.0.0"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/mooncast-ios.git
   git push -u origin main
   ```
3. 打开仓库的 **Actions** → 选择 **Build unsigned iOS IPA** → **Run workflow**（或打一个 `v1.0.0` 标签推送自动触发）。
4. 等待约 3–5 分钟，进入该次运行页面，在 **Artifacts** 下载 `MoonCast-unsigned-ipa`（zip）。
5. 解压得到 **`MoonCast-unsigned.ipa`**。

> 工作流做的事：`xcodegen generate` → `xcodebuild -sdk iphoneos CODE_SIGNING_ALLOWED=NO build` → 打包 `Payload/MoonCast.app` 为 IPA → 上传产物。
> 如果你有 Mac + Xcode：`brew install xcodegen && xcodegen generate && open MoonCast.xcodeproj`，选择自己的 Team 真机运行即可（自带免费签名 7 天有效）。

> **诚实说明**：本工程是在 Windows 上编写的（本机没有 Xcode / macOS，无法本地编译联调），Swift 代码只做了语法解析与接口字段逐项对照（上游 v1.6.0 与 v1.7.0 源码、线上实际服务）。首次推送后 GitHub Actions 的第一次运行就是第一次真正编译，若日志里有少量编译报错，属于正常情况，把 `xcodebuild` 报错段贴出来修一两轮即可。API 字段（`/play`、`/preview/*`、`/history`、`/rooms/{id}/play`、`/health`）与前端桥接契约已逐条对照过上游源码。

## 5. 安装到 iPhone：Sideloadly / AltStore（Windows）

未签名 IPA 必须用你自己的 Apple ID 重签后安装。以 **Sideloadly** 为例：

1. Windows 安装 [Sideloadly](https://sideloadly.io/) 以及 **iTunes 和 iCloud**（必须是 Apple 官网下载的桌面版，不能是 Microsoft Store 版，否则 Sideloadly 识别不到设备）。
2. 数据线连接 iPhone，解锁并点「信任此电脑」。
3. 打开 Sideloadly，把 `MoonCast-unsigned.ipa` 拖进去，Apple ID 填你的 Apple ID（免费账号即可），点 Start 并输入密码/双重验证码。
4. 安装完成后首次打开若提示「未受信任的开发者」，到 iPhone **设置 → 通用 → VPN与设备管理** 信任你的 Apple ID 证书。
5. iOS 16 及以上首次安装后可能要在 **设置 → 隐私与安全性 → 开发者模式** 打开开发者模式并重启（首次尝试打开 App 时系统也会提示）。
6. 免费 Apple ID 签名 **7 天后过期**，到期重新用 Sideloadly 安装一次即可（同一 Apple ID 最多同时保留 3 个自签 App）；有付费开发者账号则有效期更长。

AltStore 也可以：Windows 上装 AltServer（同样需要 iTunes/iCloud 桌面版），把 IPA 发给 AltStore 安装，同一 Wi‑Fi 下可自动续签。

> 已用 **LiveContainer** 的话：不需要再走 Sideloadly，直接把 `dist/MoonCast-unsigned.ipa`（或 Actions 产物里的 `MoonCast-unsigned.ipa`）导入 LiveContainer 安装即可（LiveContainer 会用它自身的证书重签）。

> 安装时如果 Sideloadly 报 bundle id 冲突或需要改包名，把 `project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER` 改成你自己的（例如 `com.yourname.mooncast.ios`）再重新构建。

## 6. 首次使用

1. 打开 App，填写你的月映服务地址，例如 `http://192.168.1.10:5220` 或 `https://moon.example.com`（自动补全 `http://`、自动去掉 `/#/` 等后缀）。
2. 点「测试并进入」→ 通过 `/api/v1/health` 检测后进入主界面；登录、搜片、收藏、追更都在页面里完成（与网页端一致）。
3. 在任意详情页点击播放：若检测到原生壳，会自动弹出原生播放器；右上角可点画质胶囊切分辨率 / 选集，底部可拖动进度、切倍速、点右下角「全屏 / 竖屏」按钮（或双击画面）切换横屏全屏。

> v1.1.1 修复：方向委派改为由 `AppDelegate.application(_:supportedInterfaceOrientationsFor:)` 和 `RootViewController.childForSupportedInterfaceOrientations` 转发给当前全屏呈现的原生播放器，解决在 LiveContainer 下点击全屏按钮无反应的问题；旋转请求带一次重试与状态校正。
4. 网页端「我的 → 客户端设置」→ 打开原生设置面板，可改服务器、清登录、选默认起播画质、复制诊断日志。

## 7. 已知限制与排错

| 现象 | 说明 / 处理 |
| --- | --- |
| 播放报「该片源为 MKV/REMUX 格式，且服务器没有返回可用的 HLS 转码流」 | 你的服务器当前没有给出转码流（TV 取链/夸克授权失效，或游客画质被裁剪）。换网页端/安卓端确认同一片源是否可播，或更新服务端到最新版；MP4 原片不受影响。 |
| 播放卡顿、缓冲慢 | 默认经 NAS 代理 HLS 分片，速度取决于 NAS 上行；与服务器同局域网时仍受 NAS 中转带宽限制，后续可加 `direct_ts=1` 直连开关。 |
| 一起看不同步 | 原生播放器 v1 未接房间 WebSocket；请在网页端进入房间使用房间自带播放器。 |
| 网页里显示「安卓客户端」卡片标题 | 网页端把非桌面平台文案写死为「安卓客户端」，与本客户端无关（`getCapabilities` 已返回 `platform: ios`）。 |
| 打不开/白屏 | 在错误页点「切换服务器」，或在网页设置里「重新加载页面」；仍不行则复制诊断日志排查。 |
| HTTP 地址无法访问 | 客户端已开启 ATS 任意加载（支持局域网 http），首次访问局域网会弹「本地网络」权限，请允许。 |

### 服务端兼容性

- 对照检查的接口版本：上游 GitHub v1.7.1 / v1.7.0 / v1.6.0 源码，`/api/v1/play/{fid}?client=apk`、`/preview/prepare`、`/preview/{id}/switch-share-file`、`/preview/{id}/heartbeat`、`DELETE /preview/{id}`、`/history`、`/rooms/{id}/play`、`/auth/me`、`/health` 的路径、请求体与响应字段完全一致；画质选项与切换逻辑对照 v1.7.1 的 `MoonCastPlayerActivity.kt` 与 `internal/quark/play302.go`。
- 前端桥接契约（`MoonCastNative`、`openPlayer` 载荷字段、`onPlayerClosed` / `onPreviewDestroyed` 回调）按 v1.6.0 / v1.7.0 的 `web/src/utils/nativeBridge.ts` 与 `App.tsx` 实现。

## 8. 开发说明

- 没有第三方依赖（无 CocoaPods / SPM 包），仅系统框架 `AVFoundation`、`Combine`、`SwiftUI`、`WebKit`、`os`。
- 工程由 `project.yml` 描述，`.xcodeproj` 不入库（避免 pbxproj 冲突）。
- 重新生成：`xcodegen generate`；CI 里已串联。
- 修改网页端桥接常量时，同步检查 `BridgeScript.swift` 与 `MoonCast/Networking/Models.swift`（载荷解析）以及 `WebShellViewController.handlePlayerFinished`（回调）。

## 9. 许可与声明

- 本项目采用 **GNU AGPL-3.0**（见 [LICENSE](LICENSE)），与上游月映一致；修改后对外分发/提供网络服务须同样开源。
- 「月映 · MoonCast」名称与上游前端资源版权归原作者所有；本项目为第三方客户端，仅做界面外壳与播放适配，**未内置任何影片资源、破解或绕过授权逻辑**，播放权限完全由你自建的月映服务器与夸克账号决定。
- 请遵守所在地法律法规，仅用于个人合法拥有的内容与自建服务。
