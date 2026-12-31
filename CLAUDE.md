# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 项目概览

ApexDrama 是一个 Flutter 第三方短剧客户端，支持 Android / iOS / Windows / macOS。
iOS 已由维护者在 Mac 上的模拟器验证播放与基本使用正常；发版保留自签安装说明，不再固定标注未测试。
数据来自非官方 SDK `openhongguo`（git 依赖指向自维护 fork，`ref` 锁 commit），匿名设备、免登录。
仓库的协作与发版硬约定在 `AGENTS.md`，发版前必读；本文件只补充开发期需要的命令与架构。

## 常用命令

```bash
flutter pub get                                   # 依赖（含 git 依赖的 SDK 与预编译原生库）
flutter run                                       # 调试运行（默认设备）
flutter run -d windows                            # 桌面调试
flutter run --dart-define=USE_MOCK=true           # 用 Mock 数据启动（桌面开发常用）
flutter analyze                                   # 静态检查，必须零 issue
flutter test                                      # 全部单元 / widget 测试
flutter test test/watch_store_test.dart           # 单个测试文件
flutter test test/watch_store_test.dart --plain-name "子串"   # 单个用例
flutter build apk --release --split-per-abi       # Android 分包
flutter build windows --release                   # Windows 产物
./tool/build_macos_sdk.sh                         # macOS：Go SDK → universal 静态库
./tool/package_macos.sh                           # macOS 打包（产物在 dist/）
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1   # zip + Inno Setup 安装器（dist/）
powershell -ExecutionPolicy Bypass -File tool\bump_version.ps1      # 版本自增，勿手改 pubspec
```

CI（`.github/workflows/ci.yml`）用 Flutter 3.47.9 跑 `flutter analyze` + `flutter test`；PR 必须全绿。
`analysis_options.yaml` 只分析 `lib/` 与 `test/`（平台目录被排除），规则为 `flutter_lints` 默认集。

## 分支与 PR 门禁

- 单次改动（`git diff --stat` 的新增 + 删除行数合计）**超过 400 行必须提 PR**，禁止直接推 `master`；
  CI 全绿后合并。
- **合并方式用 merge commit，不用 squash**（初期保留分支历史），即 `gh pr merge <n> --merge --delete-branch`。
- **大功能必须新开单一分支**（`feat/` / `fix/` / `refactor/` 前缀）完成，再合并回来；合并后先把本地
  `master` 对齐 `origin/master`，再开下一个分支。

## 架构

### 启动与两套状态体系

`lib/main.dart` 在 `runApp` 前完成全部同步初始化：`loadAppearance/loadProfile/loadPlaybackPrefs/loadDanmakuPrefs`，
随后用 `ProviderScope` 包裹 `ApexApp`。平台差异必须在 `runApp` 之前 gate：
`windowManager.ensureInitialized()` 只在 Windows 调用（Android 上调用其 channel 会
`MissingPluginException`，导致启动黑屏，这是 v1.1.0 线上事故的根因）；`MediaKit.ensureInitialized()`
用 try/catch 降级（Windows 壳缺 libmpv-2.dll 时仍要能起 UI）。

项目刻意并存两套状态：

- `lib/app_state/`：全局 `ValueNotifier` 单例 + SharedPreferences，保存用户偏好（主题、播放偏好、
  弹幕偏好、同步设置）。这些在 `runApp` 前加载，UI 用 `ValueListenableBuilder` 直接监听。
- Riverpod：数据请求、观看记录、WebDAV 同步等异步状态，集中在 `lib/providers/`。

新增用户偏好默认沿用 `app_state` 的「文件内 load/save + 顶层 notifier」模式；新增业务数据用 Riverpod。

### 数据层：接口 → SDK / Mock 双实现

```
screens/widgets  ──依赖──▶  models/（App 域模型）
      │
      ▼
providers/data_providers.dart ──watch(dataModeProvider)──▶  data/repository/
                                                             ├─ sdk_repositories.dart
                                                             └─ mock_repositories.dart
```

- 契约在 `lib/data/repository/repositories.dart`（`CatalogRepository` / `RankRepository` /
  `PlaybackRepository`）。业务模型（`models/drama.dart`、`playback.dart`、`series_detail.dart` 等）
  与 SDK 类型解耦，转换集中在 `lib/data/mappers.dart`。
- **UI 不直接 import `package:openhongguo`**。SDK 只出现在 `data/remote/openhongguo_service.dart`
  与 `sdk_repositories.dart`。`OpenhongguoService` 是单例，首次访问注册匿名设备并复用。
- `dataModeProvider` 在运行时切换 SDK / Mock（SDK 调试页可手动切，`USE_MOCK` 只改初始值）。
- 错误统一翻译成 `ApiException`（带 `code` / `retryable` / `userMessage`），仓库层的 `_guard`
  负责包装。
- `homeFeedProvider` 有降级策略：SDK 频道失败或未接入时回退 Mock 数据并标记 `isFallback`。
- `SdkPlaybackRepository.resolve()` **按 episodeId 缓存解析结果**——匿名设备解析额度有限，
  绝不重复解析；服务端抖动有 1s/3s/6s 退避重试。改动播放链路时不要绕过该缓存。
- 多页接口（分集、弹幕、搜索）都按 cursor 翻页并有页数上限，别假设一次返回全量。

### 观看数据与 WebDAV 同步

- `data/local/watch_store.dart`：历史 / 收藏共用的一份 SharedPreferences JSON。`WatchSnapshot`
  **刻意不持久化完整 `Drama`**：真实封面 URL 带签名会过期，只存 `coverColorsSeed`，展示时用
  `mappers.paletteFor` 重建三色渐变；rating / viewers 等易变字段不存。SharedPreferences 不可用时
  自动降级为内存实现（测试环境），此时 `watch_providers.dart` 会播种 demo 数据。
- Windows 偏好在 `main.dart` 最前面把 `SharedPreferencesStorePlatform` 替换为
  `data/local/atomic_preferences_store.dart` 的 `AtomicPreferencesStore`：`.tmp` + rename 原子写、
  `.bak` 快照与损坏自愈，防官方插件原地截断在磁盘满时把 JSON 变 0 字节清空。新增偏好仍照常走
  `SharedPreferences.getInstance()`，不要绕过这层直接写文件。
- `providers/watch_providers.dart`：`historyProvider` / `favoritesProvider` /
  `continueWatchingProvider`，三者由同一 store 派生，收藏态天然联动。
- `services/watch_sync_service.dart` + `providers/sync_providers.dart`：WebDAV 同步。
  `WebDavSyncController` 由 `AppShell` 常驻 `watch`（启动即挂监听与每日检查），
  自动同步有 15s debounce、最小间隔、失败 15 分钟冷却——播放中每 5 秒写进度，
  去掉这些限流会打满 WebDAV 请求额度。

### macOS 的平台差异

SDK fork 的 Flutter 包没有 macos 平台，所以 **macOS 不走插件**：
`macos/Runner/OpenhongguoPlugin.swift` 在 Runner 里实现同名 MethodChannel
`dev.openhongguo/flutter`，转调 Go c-archive 静态库的 C ABI。细节与分发方式
（ad-hoc 签名、清隔离标记）见 `docs/build.md` 的「macOS 分发」一节。

- `windowManager.ensureInitialized()` 对 macOS 同样要调（播放页窗口全屏、置顶用）；
  小窗通道 `apexduanju/mini_player` 两端都有原生实现：Windows 的
  `MiniPlayerWindow`（windows/runner/flutter_window.cpp）与 macOS 的
  `macos/Runner/MiniPlayerWindow.swift`，同一架构——把唯一的 Flutter 视图
  搬进独立悬浮窗，引擎与播放状态天然共享。macOS 差异：原生全屏是独立
  Space，进小窗时原生先退全屏再搬视图，退小窗后 Dart 按 `_miniWasFullscreen`
  经 window_manager 补回全屏（`_isFullscreen` 全程不变）；
  `_isWindowFullscreenPlatform` 是「窗口全屏」的判据。
- macOS 置顶是原生标题栏图钉（`macos/Runner/MainFlutterWindow.swift` 的
  `WindowPinManager`，与 Windows 的 `caption_pin.cpp` 同构，Dart 不掌握其状态）：
  窗口被遮挡时 AppKit 会节流渲染导致画面定格、声音停，置顶即可持续播放。
  原生端自己监听 `didExitFullScreenNotification` 补回 floating level（原生全屏
  是独立 Space 会丢它）；退出播放页时 Dart 经 `apexduanju/window_pin` 通道发
  `unpin` 复位，避免窗口永久悬浮。不做持久化，与 Windows 一致。
- 更新链路的平台分支统一走 `UpdateTarget`（android / windows / macos / linux / ios），
  资产名 `ApexDrama-<版本>-macos-universal.zip`。macOS 只给网页下载，
  `UpdatePrompt` 隐藏「直连下载」按钮；iOS 也不给应用内直连（未签名 IPA 装不上），
  但探测到 SideStore / AltStore 时多「用 SideStore 安装」按钮递直装链接。
  Android 按设备 ABI 选包（32 位设备只给 armeabi 包）。
- `MACOSX_DEPLOYMENT_TARGET = 13.0` 由 Go 1.27 的运行时最低版本决定，不要调低。

### 播放器

`lib/screens/player_screen.dart`（约 2.7k 行）承载 UI；平台相关的渲染决断集中在
`lib/player/video_output.dart`，改动前务必读该文件的注释：

- Android 用 `vo=mediacodec_embed` + `hwdec=mediacodec`（模拟器上 gpu 无法创建 GL 上下文会全黑）；
- 桌面必须用 `texture`（media_kit 默认 `vo=libmpv` 纹理管线）——桌面上显式 `vo=gpu` 会弹出
  mpv 独立原生窗口，视频不进 Flutter widget；
- 拉流必须带 `kCdnUserAgent`（官方客户端 UA），否则 CDN 会拒绝 / 掐断。

### 投屏（DLNA）

Android / Windows / macOS 默认展示入口（`player_screen` 顶栏 cast 按钮）；iOS 由设置页
「投屏到电视（实验性）」开关控制（`app_state/cast_prefs.dart`）。协议为 DLNA AVTransport，
纯 Dart 实现、未引入第三方依赖，代码在 `lib/services/dlna/`：

- 发现 `dlna_discovery.dart`（SSDP M-SEARCH，逐网卡发包、四种搜索目标）；描述解析
  `dlna_description.dart`；SOAP 控制 `dlna_control.dart`（抽象成 `CastTransport`，便于用假对象测试）；
  会话 `cast_controller.dart`（轮询、自动连播、起播后等 `PLAYING` 再 Seek）；播放页接入在
  `screens/player_cast_part.dart`（`player_screen.dart` 的 part）。
- **电视不能直连播放地址**：CDN 只认官方 UA，且剧集是 `cenc-aes-ctr` 加密的 MP4。投屏时本机起
  `CastProxyServer`（`cast_proxy.dart` + `cast_proxy_cenc.dart`），电视从
  `http://<局域网IP>:<端口>/cast/<token>.mp4` 拉流，本机按 Range 回源、边解密边转发。
- **解密不依赖 FFmpeg，也不改 Go SDK**：`cenc/` 目录自己解析 `moov`（`cenc_layout.dart`），
  把 `encv`/`enca` 换回原始编码标签、`sinf`/`senc`/`saiz`/`saio` 就地改成等长的 `free`，
  再对每个样本做 AES-128-CTR（`aes_ctr.dart`，纯 Dart）。文件长度与偏移不变，电视按普通 MP4 读。
  改播放链路时不要绕过 `SdkPlaybackRepository` 的解析缓存——投屏换集同样走
  `resolveForPlayback`，当前集直接复用 `_bundle`。
- 只支持单文件 MP4：`bytevc2`、分段 DASH（独立音轨）、HLS（明文与加密）都会被
  `pickCastStream` 排除——本机代理只转发一路字节流，不改写播放列表也不代理分片。
  明文优先于加密、同档位 H.264 优先于其他编码（老电视常只硬解 H.264）。
- `CastController.stop()` 一进来就作废在途的起播与轮询，并且只要给设备下发过地址就发 Stop
  （包括还在连接的那几秒）；重试必须 `fresh: true` 重新取址。改这几处前先看
  `cast_controller.dart` 里 `stop` / `playEpisode` 的注释。
- 轮询与起播的每个 `await` 之后都要校验「会话还是我的」（`_current` / `_stale`）：取消计时器
  拦不住已经在等设备回话的那一轮。`CastProxyServer.start` 的资源先放局部变量、每步校验
  `_session`，旧会话只能关自己开的东西。
- 投屏期间本地播放器只是被暂停：`_togglePlay` / `_playNext` / `_playPrevious` / `_seekBy` /
  `_seekToFraction` 都要把投屏会话放在第一位（否则本地与电视同时出声，或下一集的预加载
  快路径绕过停投屏）。新增本地播放入口时照此处理。
- Windows 首次投屏会弹系统防火墙授权框（本机要监听局域网端口），用户点「取消」的表现是
  电视一直加载。Android 只需要 `INTERNET` 权限：SSDP 回包是单播，不用组播锁。
- 本机出口地址用「往电视方向发 UDP 包」问路由表（`resolveLanHost`），不要按网卡名猜：
  多网卡（VPN / VMware / 有线 + 无线）时会选错网段。
- 局域网 HTTP（描述文档、SOAP）必须走 `lan_http.dart` 的直连客户端（`findProxy` 固定
  `DIRECT`）：机器开着代理软件时默认客户端会把请求交给代理，得到 502 / 超时，看起来像
  「电视连不上」。回源 CDN 的客户端不受此限。
- iOS 14+ 发 SSDP 组播需要 Apple 审批的组播授权，自签包带不了：iOS 不自动搜索，只能
  「手动添加电视」（`dlna_manual.dart` 逐个试各品牌公开的描述文档路径），手动添加的设备
  存 SharedPreferences。投屏期间 App 就是解密代理，切后台 / 锁屏会断流。
- 退出播放页、本地切集 / 切档都会先停投屏；结束投屏会把电视停住的集号与进度接回本地播放。
- `player.open()` 不等流加载完，紧接着的 `seek` 会被丢掉：需要「开流后跳到某处」时先等
  `_durationWhenLoaded`（切清晰度、软解重建、投屏接回都走这里），不要直接 `open` 完就 `seek`。
- 电脑联调（无电视）：`dart run tool/dlna_receiver.dart` 会以 MediaRenderer 身份应答
  SSDP 与 SOAP，并在 Play 时拉取视频头 256KB 检查「已无加密标记」；本机多网卡时它逐网卡
  joinMulticast，否则收不到手机发出的 M-SEARCH。

### UI 与主题

- 颜色一律走 `lib/theme/app_colors.dart` 的语义令牌（`ThemeExtension`），用
  `context.colors` / `context.isDark` 取值，**不要写死颜色**。
- `screens/app_shell.dart` 是壳，三种导航形态：宽 ≥ 720 用左侧导航栏，否则底部导航；iPhone Duo 的
  竖栏姿态（外屏、内屏横向）不看宽度，标签栏竖排进状态栏那一侧（`widgets/duo_tab_bar.dart`）。
  `IndexedStack` 保活各主 Tab，三种形态互相切换不丢状态。
- iPhone Duo 适配的公共层在 `widgets/duo_layout.dart`（姿态判定、竖栏让位、内容区扣安全区）与
  `widgets/duo_fold.dart`（半折时双栏对齐折痕），依据 Apple HIG「Designing for iPhone Duo」。新页面
  按内容区宽度排版、用 `AdaptivePage` 包页面主体，**不要按机型或方向分支，也不要写死屏幕尺寸**；
  同一功能在外屏、内屏、半折各姿态下都要能用。iOS 包必须用 iOS 27.1+ SDK 构建，CI 会校验。
- 文案中文，标识符英文；平台在文字与注释中统称「水果」，不直接点名。
- 下载（`services/download/`、`providers/download_providers.dart`）已接入真实能力，会员页仍是 UI 壳 /
  Mock 展示。成品落在 `<root>/ApexDrama/downloads/<seriesId>/<episodeId>.mp4`，两个 ID 都来自
  远端接口，落盘前必须过 `DownloadIds.isSafeId`（只认字母数字与 `_` `-`），改写盘路径不要绕过。

## 更新与发版（摘要，详见 AGENTS.md）

- 应用内更新先读 `api.github.com/repos/Sxuan-Coder/open-apex-drama/releases/latest`；失败
  （403/网络）时读 `updates.json` 的国内镜像（xget → jsDelivr → raw），再按发布命名
  拼资产地址（`services/update_manifest.dart`）。启动后后台测速三个下载镜像
  （512KB 探针，结果缓存 6 小时），下载按实测顺序从快到慢尝试；默认 gh-proxy →
  xget → ghfast.top → 官方直链。仓库标识同时硬编码在
  `app_state/project_info.dart`，改仓库需两处同步。
- `update_service` 按文件名筛选 Release 资产：Android `ApexDrama-v<ver>-arm64-v8a.apk` /
  `-armeabi-v7a.apk`、Windows `ApexDrama-<ver>-windows-x64-setup.exe` / `-windows-x64.zip`、
  macOS `-macos-universal.zip`、Linux `-linux-x64.tar.gz`。命名不符会回退到 Release 页面。
- 中转镜像只负责传字节，不被信任（`services/update_integrity.dart`）：`downloadUrl` 只认
  `https://github.com/<本仓库>/releases/…` 下该版本的路径，清单里的 `downloads` 覆盖值同样要过
  白名单；候选下完先算 SHA-256，有 GitHub API 资产的 `digest` 就按它验，没有就要求两家独立
  运营的来源字节一致，通过才改名落盘（`update_download_race.dart`）；交给系统打开前文件名还
  必须是本平台的约定命名。改更新链路时不要绕过 `IntegrityGate`，`launchUrl` 只收 http/https。
- 版本号只认 tag：`buildNumber = major*100 + minor*10 + patch`，patch 为单数字；
  发版用 `tool/bump_version.ps1`，不要手改。
- 正式版发版前在 `updates.json` **顶层**补该版本条目（`notes` 是 Markdown）：有顶层条目才判
  `stable`；缺条目不会失败，会静默发成**预发布**（`prerelease.<ver>.notes` 手写摘要或自动 notes），
  转正用 `tool/promote_release.ps1`。iOS 发版构建在 `xcode-27` runner 上跑（SDK 须 ≥ 27.1），
  若排队约 15 分钟被取消按 `AGENTS.md` 用 `databaseId` 重跑该 job，不要删 Release 或重推 tag。
- `notes` 里每个功能块要把贡献者 @ 在该功能标题行末尾，如 `**封面加载更快了** @xxx`，
  只 @ 本版对该功能有代码合入的外部贡献者（GitHub 用户名），维护者自己不计入。
  README 的「代码贡献」头像块由 `.github/workflows/contributors.yml` 随发版自动刷新，
  不要手改；发版说明里的 @ 是手写项，两者互不替代。
- `--split-per-abi` 会让 versionCode 加 ABI 偏移（arm64 → +2000），属正常现象，不要为对齐码值改发通用包。
- 正式包必须用固定 release keystore（`android/key.properties`，仓库外保存）；绝不能用 debug 签名发版。
  升级失败先查签名一致性，再看 versionCode。
- 不要把 `USE_MOCK=true` 的包给用户验收。

## 测试

测试全在 `test/`，无 mock 框架，靠自建 stub / 内存实现：

- Widget 测试用 `ProviderScope(overrides: [...])` 注入 Mock 仓库（`mock_repositories.dart`），
  并 `SharedPreferences.setMockInitialValues({})`。
- `test/ui_layout_check_test.dart` 是大范围布局回归测试，会逐个 pump 所有主界面；
  改共享 widget 或主题后应跑它。
- 涉及播放 / 平台的测试需要注意 `defaultTargetPlatform` 在 widget 测试中默认是 Android。
