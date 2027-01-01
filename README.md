<div align="center">
  <img src="assets/images/logo-transparent.svg" alt="ApexDrama Logo" width="160">
  <h1>ApexDrama</h1>

  第三方短剧客户端，非官方、免登录、免费使用。

  简体中文 | [English](README_EN.md)

  [![Release](https://img.shields.io/github/v/release/Sxuan-Coder/open-apex-drama?style=flat&color=3DDC84&logo=github&logoColor=white&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC)](https://github.com/Sxuan-Coder/open-apex-drama/releases/latest) [![Platforms](https://img.shields.io/badge/Platforms-Android%20%C2%B7%20iOS%20%C2%B7%20Windows%20%C2%B7%20macOS%20%C2%B7%20Linux-3DDC84?style=flat)](https://github.com/Sxuan-Coder/open-apex-drama/releases/latest)

  <a href="https://trendshift.io/repositories/367301?utm_source=trendshift-badge&utm_medium=badge&utm_campaign=badge-trendshift-367301" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/367301/daily?language=Dart" alt="Sxuan-Coder%2Fopen-apex-drama | Trendshift" width="250" height="55"></a>

  [![Downloads](https://img.shields.io/github/downloads/Sxuan-Coder/open-apex-drama/total?style=flat&color=FFD559)](https://github.com/Sxuan-Coder/open-apex-drama/releases/latest)
  [![License](https://img.shields.io/badge/License-AGPL_v3-blue?style=flat)](https://www.gnu.org/licenses/agpl-3.0)
  [![官网](https://img.shields.io/badge/官网-apexdrama.sxapex.com-FF6B9D?style=flat&logo=googlechrome&logoColor=white)](https://apexdrama.sxapex.com)
  [![Telegram](https://img.shields.io/badge/Telegram-ApexDrama-26A5E4?style=flat&logo=telegram&logoColor=white)](https://t.me/ApexDrama)
</div>

## 截图

### 移动端

<table>
  <tr><th>首页</th><th>看剧</th><th>详情</th><th>播放页</th><th>榜单</th></tr>
  <tr>
    <td><img src="docs/screenshots/mobile-home.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-watch.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-detail.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-player.jpg" width="140"></td>
    <td><img src="docs/screenshots/mobile-rank.jpg" width="140"></td>
  </tr>
</table>

### 桌面端

<table>
  <tr><th>首页</th><th>播放页</th><th>榜单</th><th>详情</th></tr>
  <tr>
    <td><img src="docs/screenshots/macos-home.jpg" width="300"></td>
    <td><img src="docs/screenshots/macos-player.jpg" width="300"></td>
    <td><img src="docs/screenshots/macos-rank.jpg" width="300"></td>
    <td><img src="docs/screenshots/windows-detail.jpg" width="300"></td>
  </tr>
</table>

## 功能

免登录、匿名设备直连，无需账号即可看全站。支持 Android、iOS、Windows、macOS 与 Linux，
五个平台共用一套 Flutter 代码，提供内容浏览、播放、投屏、下载与观看数据同步。
其中 Linux 为实验性支持：可看真实数据，支持应用内自动更新与投屏（实验性）；
暂不支持 WebDAV 同步。

### 内容浏览

- **首页推荐**：多频道内容流与「换一换」，最近更新一屏直达
- **搜索**：按剧名搜索，结果即搜即看；保留本地搜索历史，多季剧结果标注「第N季」角标，
  电影 / 漫剧按类型标注，不再全标短剧
- **分类与榜单**：按题材筛选并记住上次选择的场景，桌面端筛选栏紧凑下拉一屏放下；
  全站播放热度榜单每日更新
- **详情页**：剧情简介、多季切换、选集网格（点集号直接进播放器），一键收藏与系统分享

### 播放器（核心）

- **加密流解密播放**：内置解密与播放协议，自动处理签名与过期
- **多档清晰度**：播放中即时切换，无需退出重进
- **倍速与长按加速**：0.5 倍到 6 倍多档常驻可选；移动端长按画面临时加速、松手即回原速；桌面端长按 → 键临时加速（点按 → 快进 5 秒），鼠标交互不变
- **选集与自动连播**：选集面板随手可开，播完自动进入下一集；手机上会提前准备好
  下一集，连播切换更快
- **进度续播**：每 5 秒保存进度，再次进入自动跳到上次位置
- **定时关闭**：15 / 30 / 60 / 90 分钟，或「播完本集」自动停止并退出
- **手势操作**：单击播放/暂停，横屏双击切换，左右滑动快进快退
- **控制层锁定**：横屏全屏可锁定，防误触；点锁角标解锁
- **弹幕**：独立播放层，开关、字号、速度、出现位置（滚动 / 顶部 / 底部）可调，
  点选立即生效

### 投屏到电视

- **一键投屏**：播放页顶栏入口，可投到家里的智能电视 / 电视盒子；投屏中能拖进度、
  切上下集、暂停继续、换设备，播完自动连播，进度照常记入观看历史
- **加密剧也能投**：加密的剧同样能直接投，电视上正常播放
- **接回本地**：结束投屏时，电视停在哪一集、播到哪，手机 / 电脑自动接着往下看
- **平台**：Android / Windows / macOS 默认开放；iOS 为实验性，需在设置开启后
  手动输入电视 IP 添加设备；Linux 投屏入口开放（实验性，未做充分实机验收）

### 剧集下载与离线播放

- **单集与批量下载**：详情页长按单集下载，或进批量模式一次勾选多集；播放页也能下载
  （手机在「播放设置」弹层里，电脑在顶栏按钮）
- **离线播放**：下载完断网也能看，路上、地铁里照常追剧
- **下载管理**：下载页按剧分组、显示实时进度，随时离线播放或删除
- **存储位置**：手机存在应用专属目录（不需要存储权限），Windows 在「视频\ApexDrama\downloads」，
  macOS 在「影片/ApexDrama/downloads」；电脑可在存储设置里换成自己的目录
- **覆盖范围**：大多数剧集支持下载；少数特殊格式暂不支持，到时会明确提示

### 电视与遥控器（Android TV）

- **选中项看得清**：遥控器移到哪一项，屏幕上就高亮哪一项，不会按了却不知道选中的是哪
- **返回键好用了**：按返回键一步步退——先退出内容、再回首页，最后才退出应用
- **方向键就能用**：首页和看剧页都能用方向键翻页，选集列表也能上下左右挑选
- **电视上搜索**：遥控模式下调起系统输入法，全拼键盘左右布局（左边打字、右边出结果），
  按搜索键先聚焦第一条候选词，确认后才真正搜索
- **电视上的老毛病修好了**：修掉了两路声音同时响、同一集开头播两遍、快速换剧
  残留声音等问题

### 桌面增强（Windows / macOS / Linux）

- **键盘快捷键**：空格播放/暂停，←/→ 快退快进 10 秒，↑/↓ 或 PageUp/PageDown 切集，
  F 全屏，M 静音，Esc 退出全屏或小窗
- **小窗模式（Windows / macOS）**：悬浮小窗继续播放，边看边做别的
- **旋转画面（Windows / macOS）**：播放页可旋转画面方向，配合显示器竖放看竖屏
- **Windows 播放更省电**：D3D11 硬件渲染，硬解不可用时自动回落软解
- **液态玻璃侧边栏与自适应布局**：宽窗口左侧毛玻璃导航，「榜单」与「最近更新」已提升为
  一级入口；窄窗口底部导航
- **宽屏双栏布局**：宽窗口下详情页左边看剧信息、右边选集，设置中心也分左右两栏，
  搜索与分类页同样适配宽屏

### 观看数据与多设备同步

- **追剧 / 收藏 / 历史**：本地保存，启动即恢复，无需登录
- **WebDAV 同步**：填入自己的 WebDAV 地址即可在多台设备间同步观看记录；
  支持自动同步（带防抖与冷却限流）与每日自动检查（暂不支持 Linux）
- **封面取色**：本地只存取色种子，过期后仍能还原封面渐变，不依赖图片链接

### 应用内更新

- **自动检查更新**：启动后后台检查，GitHub 接口失败时回退国内镜像清单
- **多镜像并发下载**：三个国内镜像 + 官方直链同时下载，谁快用谁
- **下载前测速**：启动后后台实测各镜像首字节延迟，结果缓存 6 小时
- **下载先校验再安装**：安装包落盘前先校验完整性，不合格的包不会被安装
- **一键安装**：Android 下载完成直接调起安装，Windows 提供安装器与 zip；iOS 检测到
  SideStore / AltStore 已安装时可直接递交 IPA 安装，未装则走网页下载；
  macOS 只给网页下载，需自行解压替换；Linux 下载后自动替换安装目录并重启应用

### 设置与隐私

- **隐私控制**：可在设置中关闭匿名使用统计
- **意见反馈**：「我的」页直达反馈入口，问题反馈更方便
- **存储与缓存**：一键清理封面缓存，不影响观看记录与收藏

### 外观

- **深浅双主题**：支持跟随系统，全程语义化配色，不写死颜色；详情页跟随全局明暗，
  浅色模式下不再整页深色
- **沉浸式封面**：详情页封面取色渐变与氛围光，移动端竖屏沉浸式体验

## 系统要求

- Android 7.0+
- Windows 10 / 11（x64）
- iOS 15.0+
- macOS 13.0+（Universal 通用包，原生支持 Intel x86_64 与 Apple Silicon arm64）
- Linux x64（实验性，需要 GTK 3 与 libmpv.so.2；官方包构建于 Ubuntu 24.04，要求 glibc ≥ 2.38）

## 下载与安装

前往 [Releases](https://github.com/Sxuan-Coder/open-apex-drama/releases/latest) 选择对应平台的安装包。

- **Android**：下载 APK，按系统提示允许安装。
- **Windows**：下载 setup.exe 安装器，或解压便携版 zip 后运行。
- **iOS**：下载未签名 IPA，使用 AltStore、SideStore 或 Sideloadly 自签安装。
  已在 Mac 上的 iOS 模拟器验证播放与基本使用正常。
- **macOS**：下载 macos-universal.zip 解压，将 ApexDrama.app 拖入「应用程序」。
  包采用 ad-hoc 签名、未做 Apple 公证；解压后把 ApexDrama.app 与包内的「首次打开.command」
  放在同一目录，双击该文件即可自动清除隔离标记并打开应用。若双击 `.command` 被系统拦下，
  右键点它 →「打开」→ 再点「打开」；仍打不开时在终端执行：

  ```bash
  xattr -dr com.apple.quarantine /Applications/ApexDrama.app
  ```
- **Linux**：下载 linux-x64.tar.gz，解压得到 `bundle/`，在终端运行 `bundle/apexduanju`。
  运行需 GTK 3 与 libmpv.so.2（Ubuntu 24.04 / Debian 13 执行 `sudo apt install libmpv2`）。
  官方包构建于 Ubuntu 24.04，依赖 glibc ≥ 2.38，适用于 Ubuntu 24.04 / Debian 13 及更新系统；
  Ubuntu 20.04 / 22.04 无法运行官方包，需按下方命令从源码自行构建。
  已装好的 Linux 版支持应用内自动更新；也可用 `tool/install.sh` 一键安装/升级到
  `~/.local/opt/apexduanju`（含菜单项与命令软链，见 [docs/build.md](docs/build.md)）。

## 从源码构建

```bash
flutter pub get
flutter run                            # 调试运行
flutter build apk --release --split-per-abi   # Android 安装包
flutter build windows                  # Windows 产物
powershell -ExecutionPolicy Bypass -File tool\package_windows.ps1  # Windows 打包（zip + 安装器）
flutter build ios --release --no-codesign    # iOS 未签名应用（需在 Mac 上构建）
./tool/package_macos.sh                     # macOS 通用包（需在 Mac 上构建）
flutter build linux --release               # Linux 桌面包（需 GTK 3 / libmpv / Go）
```

环境要求与签名配置见 [docs/build.md](docs/build.md)。

### SDK 说明

SDK 为水果平台短剧的非官方第三方库（Apache-2.0），通过 git 依赖引用自维护 fork
（含预编译原生库与最新播放协议修复），支持 Android / iOS / Windows / Linux；
macOS 通过 Runner 内的 Swift 通道、Linux 通过构建期 Go 生成的原生桥，接入同一 SDK 的
Go 核心（见 [docs/build.md](docs/build.md) 的 Linux 桌面开发一节）。

## 交流

欢迎加入 Telegram 交流群反馈问题、提出功能建议或聊聊使用体验：

[![Telegram](https://img.shields.io/badge/Telegram-ApexDrama交流群-26A5E4?style=flat&logo=telegram&logoColor=white)](https://t.me/ApexDrama)

## 参与贡献

欢迎任何形式的贡献：修 Bug、加功能、改进文档、补充测试。动手前请先开一个 Issue
说明你想做什么，避免和别人重复劳动。

开发环境、本地运行、分支与提交规范、PR 格式与合并门禁等详细约定，统一见
[贡献指南](CONTRIBUTING.md)；完整的构建、签名、打包与版本号规则见
[docs/build.md](docs/build.md)。本节不再重复维护细则，避免两处文档互相漂移。

最简入门：

```bash
git clone https://github.com/Sxuan-Coder/open-apex-drama.git
cd open-apex-drama
flutter pub get
flutter run                              # 调试运行，有多个设备时会让你选
flutter run --dart-define=USE_MOCK=true  # 用内置假数据启动，不连真实接口
```

提 PR 前必须通过 `flutter analyze`（零 issue）与 `flutter test`（全部通过）；
更细的验证要求与 PR 描述模板见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 开源协议

本项目以 [GNU AGPL-3.0](LICENSE) 协议开源：可自由使用、修改、再分发；
闭源套壳或基于本项目的网络服务同样须开源修改后的源码。
第三方依赖中 `openhongguo` 为 Apache-2.0，其授权声明独立生效。

## 免责声明

本项目仅供学习研究，禁止商业用途与大规模采集。接口与内容版权归原平台所有，
使用风险自负，如触及版权方利益请联系删除。

**详细说明：**

1. **非官方项目**：本项目是第三方客户端，与「水果」平台及其关联公司没有任何关联，
   未获得其授权、认可或赞助；项目中出现的平台名称仅用于说明数据来源。
2. **仅供学习研究**：本项目仅用于技术学习与交流，禁止用于商业用途，禁止利用本项目
   进行大规模采集、爬取或任何对平台造成负担的行为。
3. **内容版权**：通过本项目播放的短剧、封面、弹幕等内容，其版权归原平台及相应权利人
   所有。本项目不存储、缓存或二次分发任何短剧内容，仅在用户设备上调用平台接口播放。
4. **不保证可用性**：平台接口可能随时变更、限流或封禁，本项目不对功能的持续可用性
   作出任何承诺，也不对由此导致的无法播放、数据错误等情况承担责任。
5. **风险自担**：用户应自行评估并承担使用本项目产生的一切风险与后果。因使用本项目
   而违反平台用户协议或所在地区法律法规的，由用户自行承担全部责任，与本项目及
   其开发者无关。
6. **侵权处理**：若本项目触及任何权利方的合法权益，请通过 GitHub Issue 联系，
   我们将在核实后及时处理（删除相关内容或停止维护）。

## 致谢

- [openhongguo](https://github.com/beilunyang/openhongguo) — 水果平台短剧非官方 SDK（Apache-2.0）；
  通过 git 依赖引用自维护 fork [Sxuan-Coder/openhongguo](https://github.com/Sxuan-Coder/openhongguo)
  （含预编译原生库与 Windows 桥接）
- [media_kit](https://github.com/media-kit/media-kit) — mpv 内核播放器
- [libheif](https://github.com/strukturag/libheif) / [libde265](https://github.com/strukturag/libde265)
  — HEIC 封面解码（LGPL-3.0；Windows 随包分发纯解码构建，见 `tool/build_heic_dlls.md`）
- [Flutter](https://flutter.dev) / [Riverpod](https://riverpod.dev)
- [linux.do](https://linux.do/) — 开发者交流社区

### 代码贡献

<!-- contributors:start -->
<a href="https://github.com/Sxuan-Coder"><img src="https://github.com/Sxuan-Coder.png?size=64" width="48" height="48" alt="Sxuan-Coder" title="Sxuan-Coder"></a>
<a href="https://github.com/jsjllymxbl"><img src="https://github.com/jsjllymxbl.png?size=64" width="48" height="48" alt="jsjllymxbl" title="jsjllymxbl"></a>
<a href="https://github.com/ELDment"><img src="https://github.com/ELDment.png?size=64" width="48" height="48" alt="ELDment" title="ELDment"></a>
<a href="https://github.com/BestMaxNA"><img src="https://github.com/BestMaxNA.png?size=64" width="48" height="48" alt="BestMaxNA" title="BestMaxNA"></a>
<a href="https://github.com/Baiqibushitouxiang"><img src="https://github.com/Baiqibushitouxiang.png?size=64" width="48" height="48" alt="Baiqibushitouxiang" title="Baiqibushitouxiang"></a>
<a href="https://github.com/Fs2qFtoS"><img src="https://github.com/Fs2qFtoS.png?size=64" width="48" height="48" alt="Fs2qFtoS" title="Fs2qFtoS"></a>
<a href="https://github.com/tinkerbellqwq"><img src="https://github.com/tinkerbellqwq.png?size=64" width="48" height="48" alt="tinkerbellqwq" title="tinkerbellqwq"></a>
<a href="https://github.com/shenshuoyaoyouguang"><img src="https://github.com/shenshuoyaoyouguang.png?size=64" width="48" height="48" alt="shenshuoyaoyouguang" title="shenshuoyaoyouguang"></a>
<a href="https://github.com/Saki201"><img src="https://github.com/Saki201.png?size=64" width="48" height="48" alt="Saki201" title="Saki201"></a>
<a href="https://github.com/cqc0101"><img src="https://github.com/cqc0101.png?size=64" width="48" height="48" alt="cqc0101" title="cqc0101"></a>
<!-- contributors:end -->

---

如果这个项目对你有帮助，欢迎点个 Star ⭐

## Star 历史

[![Star History Chart](https://api.star-history.com/svg?repos=Sxuan-Coder/open-apex-drama&type=Date)](https://star-history.com/#Sxuan-Coder/open-apex-drama&Date)
