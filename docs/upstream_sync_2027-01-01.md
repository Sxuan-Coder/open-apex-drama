本次合并冲突和已发现的编译错误已修复，Windows 正式模式构建通过，本地界面改动与上游功能同时保留。

- 全量测试 1,524 项通过、1 项跳过、0 项失败；最终静态检查没有发现问题。
- Windows 后台启动与正常关闭连续 3 次通过；便携包已生成，必需运行文件齐全。
- 仍有两项原有问题需要后续处理：背景柔光透明度与设计描述不一致，README 和设计说明仍包含旧界面描述；这些不阻止构建。

**本次核对的范围**

工作分支：`feat/ui-redesign-ink`。合并前本地提交为 `a027065766fa5688a7e1feab44ee9a49916dcc3d`，主仓固定到 `07c504e8dba88aadda6f865a56f1fca3b886b990`。

共同起点为 `69674dc3b9bad6328675b84f6099ca23a684fdad`。本次同步这之后的 66 次主仓提交，同时保留本地 3 次提交的历史，不使用整文件覆盖来处理冲突。

本说明及末尾清单对应本次本地合并结果，不代表此提交之后主仓新增的内容。原先的本地审核报告与界面原型保留原样，没有一并提交。

**冲突处理与主动修复**

1. `lib/app.dart`：同时保留折叠屏方向策略与本地全应用缩放。导航、页面和弹层共用一套缩放，方向策略和缩放层各只有一份。
2. `lib/screens/app_shell.dart`：接入主仓扣除侧栏后的实际内容宽度、折叠屏重排和页面状态保留；本地侧栏仍为不透明背景并立即切换宽度。
3. `lib/widgets/app_side_nav.dart`：保留本地分组导航、蓝色样式、196/74 宽度和可滚动条目，接入主仓左安全区计算与统一宽度查询。
4. `lib/screens/rank_screen.dart`：保留本地大标题和实时热度副标题，接入主仓自适应页面与折叠屏背景。
5. `lib/screens/settings_screen.dart`：保留本地双栏设置、窄屏外观选择和缩放选项，同时接入主仓内容重排与折痕两侧布局。
6. `lib/screens/home_screen.dart`：修复自动合并后仍引用已删除的 `_wideLayout` 的错误；欢迎横幅改按桌面平台和实际内容宽度至少 720 判断。主仓首页入口导航规则保留。
7. `lib/widgets/ui_scale_scope.dart`：安全边距、键盘遮挡和系统手势边距同步除以缩放倍数，避免放大后重复避让。
8. `windows/runner/CMakeLists.txt`：应用 C++ 源码明确按 UTF-8 编译，修复中文 Windows 下 C4819 被当作错误导致构建失败的问题。保留严格警告检查。
9. `test/duo_shell_test.dart`：主仓原测试要求侧栏宽度有动画，与本地立即切换行为相冲突；改为检查收起、展开均立即到目标宽度，并继续检查内容宽度与后续帧不重复重建。
10. `test/ui_scale_test.dart`：增加非零键盘遮挡和安全边距验证，以及根应用连续切换缩放后页面、计数、弹层和导航实例仍保留的验证。

**保留功能与避免重复的核对**

本地主题、首页横幅、频道样式、榜单样式、设置中心、海报卡片、焦点描边、桌面缩放、窗口位置恢复和 Windows 构建任务均继续存在。

本地 21 个未与主仓重叠的文件中，18 个逐文件与合并前完全一致。另 3 个仅主动修复缩放边距、补充缩放测试和指定源码编码。

主仓新增的评论、播放器布局与音量、全屏时钟、折叠屏适配、Windows 偏好文件原子写入与备份恢复、隐私说明及构建流程均已合入。对应全量测试已执行。

检查过设置入口、应用包装层、页面内容宽度和窗口消息处理的接合位置，未发现本次合并重复加入同一项功能。没有额外引入第二套播放器、设置存储或缩放实现。

`pubspec.yaml` 与锁定文件保持主仓内容一致，版本 `1.13.0+230` 和 SDK 引用来自上游。没有为解决构建问题额外升级依赖，也没有改标签或发布版本。

**实际验证结果**

- 使用官方 Flutter 3.47.9、Dart 3.13.7，与自动构建配置一致；下载包已核对官方 SHA-256。
- `flutter pub get --enforce-lockfile` 通过，锁定依赖可完整解析。
- `flutter analyze --no-pub` 最终通过，结果为 `No issues found`。
- `flutter test --no-pub --concurrency 4 --machine` 通过：143 个测试文件，1,524 项通过，1 项跳过，0 项失败，约 94.7 秒。
- 跳过项为 `shader_precompile_test.dart` 的 Windows 后台 ArtCNN 集成测试，缺少它要求的本地媒体与着色器测试资料；没有把失败测试改成跳过。
- `flutter build windows --release --no-pub` 通过；没有使用 `USE_MOCK=true`。
- 复用 `tool/package_windows.ps1` 再次构建与打包通过，包含 VC++ 运行库 14.44.35211.0。
- 后台启动后等待 8 秒，再向本次程序的主窗口发送正常关闭请求，连续 3 次均以 0 退出。后台窗口不会被原检查脚本识别，已在临时检查脚本中按进程编号查找窗口。
- 便携包检查包含应用、Flutter、SDK、视频组件、VC++ 运行库和数据文件等 11 项必需内容，全部存在且非空，压缩包共 55 项。
- Windows 窗口位置模块已有的 13 项独立编译检查通过；显示器和设置存储采用可控替代，不能当作多显示器实机验收。
- Git 冲突文件列表为空，补丁空白检查通过；构建生成的纯换行变化已还原。

**交付文件**

便携包：`dist/ApexDrama-1.13.0-windows-x64.zip`，约 43.5 MiB。解压后运行其中的 `apexduanju.exe`，不要只复制这一个文件。

SHA-256：`B728B7A77CEBFE09EBBDC9F368690EE5CCF4B5AD660414B925C37E39F308FAFC`。

本机没有 Inno Setup，未生成安装器。没有上传 Release、推送远程分支或改主仓 master。

**尚未验证与原有潜在问题**

- Android、iOS、macOS、Linux 未在本机实际构建；Windows 的构建结果不能替代这些平台的自动检查。
- 没有进行真实网络播放、播放中全屏退出、小窗切换、跨显示器拖动和不同系统缩放的人工验收；后台启动关闭只验证该启动退出流程。
- 背景柔光仍保留本地原写法：`withValues(alpha: ...)` 会覆盖主题色自身的低透明度，实际显示可能比“淡柔光”的描述更浓。本次没有调整视觉强度。
- `README.md` 与 `docs/design.md` 仍含旧玻璃侧栏、暖色主题和旧尺寸说明。主仓发版约定已同步，但界面说明需要单独更新。
- 依赖解析提示有较新版本可用，这是版本提示，当前锁定版本已通过测试与 Windows 构建；本次不作顺带升级。

**最终变更文件清单**

以下按共同起点到合并结果统计全部代码、配置和既有说明的变更，不包含本说明、历史审核报告、原型、SDK 缓存或构建产物。每项的数量为新增 / 删除行数。

共 139 个文件，新增 26557 行，删除 3170 行。

**配置与项目说明（11 个文件）**

- [`.github/workflows/ci.yml`](../.github/workflows/ci.yml)（+28 / -2）：保留本地 Windows 构建与便携包检查，配合已有静态检查和 Linux 构建。
- [`.github/workflows/ios.yml`](../.github/workflows/ios.yml)（+17 / -0）：同步移动平台构建与视频插件检查。
- [`.github/workflows/release.yml`](../.github/workflows/release.yml)（+19 / -1）：同步多平台构建、SDK 检查和发布流程。
- [`AGENTS.md`](../AGENTS.md)（+77 / -37）：同步仓库协作、版本、产物和正式版与预发布约定。
- [`CLAUDE.md`](../CLAUDE.md)（+18 / -4）：同步项目协作和构建说明。
- [`README.md`](../README.md)（+15 / -10）：同步主仓功能与下载说明；旧界面文案仍需更新。
- [`docs/build.md`](../docs/build.md)（+239 / -68）：同步各平台构建要求和排错说明。
- [`docs/privacy.md`](../docs/privacy.md)（+72 / -0）：补充隐私与数据处理说明。
- [`pubspec.lock`](../pubspec.lock)（+3 / -3）：与主仓依赖声明一致锁定，未额外升级。
- [`pubspec.yaml`](../pubspec.yaml)（+3 / -2）：同步主仓版本与 SDK 引用，显式声明偏好存储接口。
- [`updates.json`](../updates.json)（+8 / -6）：同步主仓版本更新说明与预发布条目。

**各平台原生代码（10 个文件）**

- [`android/app/src/main/kotlin/com/apex/apexduanju/MainActivity.kt`](../android/app/src/main/kotlin/com/apex/apexduanju/MainActivity.kt)（+11 / -2）：同步移动端系统音量等原生接口。
- [`ios/Runner/AppDelegate.swift`](../ios/Runner/AppDelegate.swift)（+118 / -18）：同步折叠设备、方向和原生音量桥接。
- [`windows/runner/CMakeLists.txt`](../windows/runner/CMakeLists.txt)（+5 / -1）：保留窗口位置模块与链接库，并为应用 C++ 源码指定 UTF-8。
- [`windows/runner/flutter_window.cpp`](../windows/runner/flutter_window.cpp)（+239 / -44）：合并主仓窗口及小窗处理与本地普通窗口位置保存。
- [`windows/runner/flutter_window.h`](../windows/runner/flutter_window.h)（+10 / -2）：同时保留主仓窗口成员和本地位置恢复成员。
- [`windows/runner/main.cpp`](../windows/runner/main.cpp)（+9 / -5）：保留本地启动窗口位置、大小与最大化状态恢复。
- [`windows/runner/win32_window.cpp`](../windows/runner/win32_window.cpp)（+6 / -1）：保留本地首次显示时恢复最大化的行为。
- [`windows/runner/win32_window.h`](../windows/runner/win32_window.h)（+10 / -0）：同时保留主仓窗口接口和本地启动状态接口。
- [`windows/runner/window_placement.cpp`](../windows/runner/window_placement.cpp)（+240 / -0）：保留本地显示器范围校正、窗口位置持久化和首次自适应尺寸。
- [`windows/runner/window_placement.h`](../windows/runner/window_placement.h)（+35 / -0）：保留本地窗口位置模块接口。

**启动、设置存储、数据与播放服务（19 个文件）**

- [`lib/app.dart`](../lib/app.dart)（+35 / -5）：方向策略与本地缩放共存，覆盖导航和弹层。
- [`lib/app_state/playback_prefs.dart`](../lib/app_state/playback_prefs.dart)（+307 / -1）：同步播放器新选项和持久化规则。
- [`lib/app_state/ui_scale.dart`](../lib/app_state/ui_scale.dart)（+79 / -0）：保留桌面缩放档位、加载保存与实时切换。
- [`lib/data/local/atomic_preferences_store.dart`](../lib/data/local/atomic_preferences_store.dart)（+242 / -0）：同步 Windows 设置文件原子替换、备份和损坏恢复。
- [`lib/data/mappers.dart`](../lib/data/mappers.dart)（+1 / -0）：同步 SDK 数据映射字段。
- [`lib/data/repository/mock_repositories.dart`](../lib/data/repository/mock_repositories.dart)（+139 / -0）：同步评论等演示数据接口，正常构建不强制启用。
- [`lib/data/repository/repositories.dart`](../lib/data/repository/repositories.dart)（+27 / -0）：同步仓储公共接口。
- [`lib/data/repository/sdk_repositories.dart`](../lib/data/repository/sdk_repositories.dart)（+118 / -0）：同步 SDK 评论等数据请求。
- [`lib/main.dart`](../lib/main.dart)（+9 / -0）：Windows 先安装偏好保护存储，再加载本地缩放等设置。
- [`lib/models/comment.dart`](../lib/models/comment.dart)（+143 / -0）：新增评论数据模型。
- [`lib/models/playback.dart`](../lib/models/playback.dart)（+5 / -0）：同步播放信息字段。
- [`lib/player/feed_stage_layout.dart`](../lib/player/feed_stage_layout.dart)（+96 / -0）：统一信息流视频画面和折叠屏区域计算。
- [`lib/player/orientation_policy.dart`](../lib/player/orientation_policy.dart)（+137 / -0）：统一方向请求，展开内屏时释放不适用的方向锁。
- [`lib/player/player_environment.dart`](../lib/player/player_environment.dart)（+39 / -0）：同步播放器平台与窗口状态判断。
- [`lib/player/player_stage_layout.dart`](../lib/player/player_stage_layout.dart)（+175 / -0）：统一播放器画面与控件区域计算。
- [`lib/providers/data_providers.dart`](../lib/providers/data_providers.dart)（+10 / -0）：接入新数据接口与共享状态。
- [`lib/services/net_diagnostics.dart`](../lib/services/net_diagnostics.dart)（+6 / -0）：补充网络诊断信息处理。
- [`lib/services/screen_brightness_service.dart`](../lib/services/screen_brightness_service.dart)（+1 / -1）：同步亮度服务兼容处理。
- [`lib/services/system_volume_service.dart`](../lib/services/system_volume_service.dart)（+42 / -0）：新增系统音量服务接口。

**应用页面（23 个文件）**

- [`lib/screens/about_screen.dart`](../lib/screens/about_screen.dart)（+82 / -77）：同步关于页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/app_shell.dart`](../lib/screens/app_shell.dart)（+148 / -39）：按新侧栏宽度排版，保留主仓折叠屏和导航切换规则。
- [`lib/screens/category_screen.dart`](../lib/screens/category_screen.dart)（+17 / -8）：同步分类页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/downloads_screen.dart`](../lib/screens/downloads_screen.dart)（+69 / -33）：同步下载页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/drama_detail_screen.dart`](../lib/screens/drama_detail_screen.dart)（+122 / -65）：同步详情与评论入口、折叠屏适配。
- [`lib/screens/feedback_screen.dart`](../lib/screens/feedback_screen.dart)（+63 / -56）：同步反馈页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/following_screen.dart`](../lib/screens/following_screen.dart)（+62 / -19）：同步追剧页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/home_screen.dart`](../lib/screens/home_screen.dart)（+503 / -158）：保留本地横幅和频道新样式，修复失效变量并接合主仓首页布局。
- [`lib/screens/membership_screen.dart`](../lib/screens/membership_screen.dart)（+126 / -112）：同步会员页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/placeholder_screen.dart`](../lib/screens/placeholder_screen.dart)（+47 / -44）：同步占位页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/playback_settings_screen.dart`](../lib/screens/playback_settings_screen.dart)（+433 / -289）：同步播放选项与不同窗口下的设置布局。
- [`lib/screens/player_screen.dart`](../lib/screens/player_screen.dart)（+1856 / -528）：同步播放器评论、音量、时钟、控件与折叠屏行为。
- [`lib/screens/privacy_policy_screen.dart`](../lib/screens/privacy_policy_screen.dart)（+174 / -0）：新增应用内隐私政策页面。
- [`lib/screens/privacy_settings_screen.dart`](../lib/screens/privacy_settings_screen.dart)（+56 / -36）：同步隐私设置页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/profile_screen.dart`](../lib/screens/profile_screen.dart)（+110 / -64）：保留本地头像色系，接合主仓个人页布局。
- [`lib/screens/rank_screen.dart`](../lib/screens/rank_screen.dart)（+109 / -60）：本地标题样式与主仓榜单自适应布局共存。
- [`lib/screens/recent_updates_screen.dart`](../lib/screens/recent_updates_screen.dart)（+72 / -44）：同步最近更新页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/sdk_debug_screen.dart`](../lib/screens/sdk_debug_screen.dart)（+205 / -185）：同步SDK 调试页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/search_screen.dart`](../lib/screens/search_screen.dart)（+144 / -89）：同步搜索页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/settings_screen.dart`](../lib/screens/settings_screen.dart)（+428 / -202）：本地设置中心、缩放和外观入口与主仓折痕重排共存。
- [`lib/screens/storage_settings_screen.dart`](../lib/screens/storage_settings_screen.dart)（+127 / -123）：同步存储设置页面的自适应布局、安全区和折叠屏重排。
- [`lib/screens/watch_feed_screen.dart`](../lib/screens/watch_feed_screen.dart)（+102 / -17）：同步信息流与折叠屏状态处理。
- [`lib/screens/webdav_sync_screen.dart`](../lib/screens/webdav_sync_screen.dart)（+152 / -140）：同步WebDAV 同步页面的自适应布局、安全区和折叠屏重排。

**主题与共享界面组件（38 个文件）**

- [`lib/theme/app_colors.dart`](../lib/theme/app_colors.dart)（+58 / -56）：保留本地浅色钴蓝、深色墨蓝和公共颜色。
- [`lib/theme/app_theme.dart`](../lib/theme/app_theme.dart)（+11 / -0）：保留本地悬停、选择和分隔线主题。
- [`lib/theme/detail_palette.dart`](../lib/theme/detail_palette.dart)（+1 / -1）：保留本地详情页颜色适配。
- [`lib/widgets/ambient_glow.dart`](../lib/widgets/ambient_glow.dart)（+13 / -16）：保留本地背景柔光；透明度与设计描述差异见问题说明。
- [`lib/widgets/app_bottom_nav.dart`](../lib/widgets/app_bottom_nav.dart)（+11 / -6）：保留本地底部导航选中态和图文样式。
- [`lib/widgets/app_pill_button.dart`](../lib/widgets/app_pill_button.dart)（+4 / -4）：保留本地主按钮阴影与文字颜色。
- [`lib/widgets/app_side_nav.dart`](../lib/widgets/app_side_nav.dart)（+221 / -170）：保留分组与立即切宽，接入主仓安全区和统一宽度入口。
- [`lib/widgets/cast_control_sheet.dart`](../lib/widgets/cast_control_sheet.dart)（+2 / -0）：同步投屏控制弹层的布局和避让。
- [`lib/widgets/cast_device_sheet.dart`](../lib/widgets/cast_device_sheet.dart)（+4 / -0）：同步投屏设备弹层的布局和避让。
- [`lib/widgets/comment_section.dart`](../lib/widgets/comment_section.dart)（+1173 / -0）：新增评论列表、展示与交互组件。
- [`lib/widgets/danmaku_settings.dart`](../lib/widgets/danmaku_settings.dart)（+8 / -3）：同步弹幕设置弹层适配。
- [`lib/widgets/drama_card.dart`](../lib/widgets/drama_card.dart)（+20 / -13）：保留本地海报卡片圆角、边框、阴影和角标。
- [`lib/widgets/drama_compact_tile.dart`](../lib/widgets/drama_compact_tile.dart)（+96 / -0）：新增适合紧凑区域的剧集条目。
- [`lib/widgets/drama_detail_desktop_body.dart`](../lib/widgets/drama_detail_desktop_body.dart)（+115 / -58）：保留本地封面和选集样式，接合主仓详情重排。
- [`lib/widgets/duo_fold.dart`](../lib/widgets/duo_fold.dart)（+119 / -0）：新增折痕两侧的布局分区。
- [`lib/widgets/duo_layout.dart`](../lib/widgets/duo_layout.dart)（+339 / -0）：统一折叠设备姿态和安全区布局。
- [`lib/widgets/duo_reflow.dart`](../lib/widgets/duo_reflow.dart)（+295 / -0）：新增尺寸或姿态变化后的内容重排。
- [`lib/widgets/duo_tab_bar.dart`](../lib/widgets/duo_tab_bar.dart)（+188 / -0）：新增折叠设备竖排导航。
- [`lib/widgets/episode_comments_sheet.dart`](../lib/widgets/episode_comments_sheet.dart)（+178 / -0）：新增单集评论弹层。
- [`lib/widgets/focus_ring_overlay.dart`](../lib/widgets/focus_ring_overlay.dart)（+19 / -2）：保留本地缩放后焦点框位置换算。
- [`lib/widgets/fullscreen_clock.dart`](../lib/widgets/fullscreen_clock.dart)（+115 / -0）：新增全屏时钟显示。
- [`lib/widgets/page_backdrop.dart`](../lib/widgets/page_backdrop.dart)（+36 / -0）：新增自适应页面背景。
- [`lib/widgets/page_header.dart`](../lib/widgets/page_header.dart)（+18 / -11）：保留本地页头样式并接合主仓返回入口调整。
- [`lib/widgets/page_layout.dart`](../lib/widgets/page_layout.dart)（+6 / -1）：同步按实际可用内容宽度计算边距。
- [`lib/widgets/player_action_rail.dart`](../lib/widgets/player_action_rail.dart)（+264 / -0）：新增播放器侧边操作区。
- [`lib/widgets/player_actions_sheet.dart`](../lib/widgets/player_actions_sheet.dart)（+163 / -83）：同步播放器操作弹层与设置入口。
- [`lib/widgets/player_info_panel.dart`](../lib/widgets/player_info_panel.dart)（+424 / -0）：新增播放器剧集信息区。
- [`lib/widgets/player_rail_band.dart`](../lib/widgets/player_rail_band.dart)（+209 / -0）：统一播放器侧栏区域与宽度。
- [`lib/widgets/player_sheet_anchor.dart`](../lib/widgets/player_sheet_anchor.dart)（+28 / -0）：统一播放器弹层锚点。
- [`lib/widgets/player_stage.dart`](../lib/widgets/player_stage.dart)（+128 / -0）：新增播放器画面与控件组合层。
- [`lib/widgets/rank_entries_sliver.dart`](../lib/widgets/rank_entries_sliver.dart)（+12 / -10）：同步榜单列表自适应排版。
- [`lib/widgets/rank_entry_tile.dart`](../lib/widgets/rank_entry_tile.dart)（+40 / -13）：保留本地榜单条目样式。
- [`lib/widgets/rank_skeletons.dart`](../lib/widgets/rank_skeletons.dart)（+12 / -10）：同步榜单加载占位排版。
- [`lib/widgets/rank_tile_parts.dart`](../lib/widgets/rank_tile_parts.dart)（+30 / -13）：保留本地榜单名次、背景与信息样式。
- [`lib/widgets/section_header.dart`](../lib/widgets/section_header.dart)（+24 / -10）：保留本地区块标题样式。
- [`lib/widgets/soft_chip.dart`](../lib/widgets/soft_chip.dart)（+7 / -5）：保留本地选中标签颜色与字号。
- [`lib/widgets/ui_scale_scope.dart`](../lib/widgets/ui_scale_scope.dart)（+64 / -0）：保留整应用缩放，并修复边距重复放大。
- [`lib/widgets/watch_feed_page.dart`](../lib/widgets/watch_feed_page.dart)（+205 / -71）：同步信息流播放控件、评论与折叠屏适配。

**自动测试（38 个文件）**

- [`test/atomic_preferences_store_test.dart`](../test/atomic_preferences_store_test.dart)（+187 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/comment_alignment_test.dart`](../test/comment_alignment_test.dart)（+113 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/comment_feature_test.dart`](../test/comment_feature_test.dart)（+266 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/desktop_global_volume_test.dart`](../test/desktop_global_volume_test.dart)（+538 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/desktop_side_nav_test.dart`](../test/desktop_side_nav_test.dart)（+2 / -1）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_feed_test.dart`](../test/duo_feed_test.dart)（+898 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_fold_lists_test.dart`](../test/duo_fold_lists_test.dart)（+433 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_landscape_layout_test.dart`](../test/duo_landscape_layout_test.dart)（+430 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_layout_test.dart`](../test/duo_layout_test.dart)（+179 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_pages_test.dart`](../test/duo_pages_test.dart)（+552 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_player_info_panel_test.dart`](../test/duo_player_info_panel_test.dart)（+1798 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_player_layout_test.dart`](../test/duo_player_layout_test.dart)（+868 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_player_parity_test.dart`](../test/duo_player_parity_test.dart)（+721 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_player_sheets_test.dart`](../test/duo_player_sheets_test.dart)（+447 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_player_test.dart`](../test/duo_player_test.dart)（+786 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_reflow_test.dart`](../test/duo_reflow_test.dart)（+1225 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/duo_shell_test.dart`](../test/duo_shell_test.dart)（+716 / -0）：验证折叠屏外壳与本地立即收起展开行为共存。
- [`test/duo_strip_squeeze_test.dart`](../test/duo_strip_squeeze_test.dart)（+305 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/fullscreen_clock_test.dart`](../test/fullscreen_clock_test.dart)（+157 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/home_non_duo_entry_test.dart`](../test/home_non_duo_entry_test.dart)（+134 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/home_shuffle_test.dart`](../test/home_shuffle_test.dart)（+10 / -3）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/iphone_duo_layout_test.dart`](../test/iphone_duo_layout_test.dart)（+16 / -4）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/mappers_test.dart`](../test/mappers_test.dart)（+46 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/orientation_policy_test.dart`](../test/orientation_policy_test.dart)（+261 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/playback_settings_screen_test.dart`](../test/playback_settings_screen_test.dart)（+99 / -2）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_external_audio_test.dart`](../test/player_external_audio_test.dart)（+769 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_fullscreen_clock_test.dart`](../test/player_fullscreen_clock_test.dart)（+196 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_landscape_adjust_test.dart`](../test/player_landscape_adjust_test.dart)（+40 / -1）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_mini_controls_hide_test.dart`](../test/player_mini_controls_hide_test.dart)（+284 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_mini_skip_episode_test.dart`](../test/player_mini_skip_episode_test.dart)（+217 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_rail_band_test.dart`](../test/player_rail_band_test.dart)（+255 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_rail_comments_test.dart`](../test/player_rail_comments_test.dart)（+129 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/player_system_volume_test.dart`](../test/player_system_volume_test.dart)（+326 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/privacy_policy_screen_test.dart`](../test/privacy_policy_screen_test.dart)（+97 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/reflow_list_test.dart`](../test/reflow_list_test.dart)（+108 / -0）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/support/fake_platform_player.dart`](../test/support/fake_platform_player.dart)（+33 / -0）：同步测试播放器替代实现，供播放行为测试使用。
- [`test/ui_layout_check_test.dart`](../test/ui_layout_check_test.dart)（+4 / -2）：同步并执行对应模块的自动检查，验证布局、交互或数据行为。
- [`test/ui_scale_test.dart`](../test/ui_scale_test.dart)（+252 / -0）：验证本地缩放设置、命中、边距和切换后的页面弹层保留。
