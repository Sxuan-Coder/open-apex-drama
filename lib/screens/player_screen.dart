import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../app_state/cast_prefs.dart';
import '../app_state/danmaku_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../app_state/sync_settings.dart';
import '../data/local/watch_store.dart';
import '../data/remote/openhongguo_service.dart';
import '../data/repository/repositories.dart';
import '../models/danmaku_cue.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import '../player/episode_head_cache.dart';
import '../player/playback_health.dart';
import '../player/playback_recovery.dart';
import '../player/player_environment.dart';
import '../player/screen_rotation.dart';
import '../player/sleep_timer.dart';
import '../player/video_output.dart';
import '../download/download_paths.dart';

import '../providers/download_providers.dart';
import '../services/download/download_store.dart';
import '../services/dlna/cast_controller.dart';
import '../services/dlna/cast_queue.dart';
import '../services/dlna/cast_media.dart';
import '../services/dlna/dlna_device.dart';
import '../services/drama_share.dart';
import '../providers/data_providers.dart';
import '../providers/watch_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/cast_control_sheet.dart';
import '../widgets/cast_device_sheet.dart';
import '../widgets/danmaku_layer.dart';
import '../widgets/danmaku_settings.dart';
import '../widgets/player_actions_sheet.dart';
import '../widgets/player_sheet_header.dart';
import '../widgets/player_sleep_timer.dart';
import '../widgets/poster_artwork.dart';

part 'player_cast_part.dart';

/// 打开播放页。
///
/// 返回 true 表示播放页是被「定时关闭」退出的：调用方不应接着恢复自己的播放
///（例如「看剧」信息流内嵌的播放器）。用户手动返回、或该剧未开播而没打开时
/// 返回 false。
Future<bool> openPlayer(
  BuildContext context,
  Drama drama, {
  int episodeNumber = 1,
  bool assumePlayable = false,
  PlayerEnvironment environment = PlayerEnvironment.live,
  String? localEpisodeId,
}) async {
  // 预约中 / 未开播的剧集没有分集，分集接口会返回空结果，SDK 会把它当成
  // 「匿名设备受限」报错（实测多季剧的新一季显示"全0集"）。在这里直接拦住。
  // 看剧流已经实际播放过第一集，可使用 assumePlayable 跳过该兜底。
  // 带 localEpisodeId 的离线播放不查分集接口，跳过该兜底。
  if (!assumePlayable &&
      localEpisodeId == null &&
      drama.episodes <= 0) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('该剧暂未开播，敬请期待')));
    return false;
  }
  final bool? closedBySleepTimer = await Navigator.of(context).push<bool>(
    PageRouteBuilder<bool>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder:
          (
            BuildContext context,
            Animation<double> animation,
            Animation<double> secondaryAnimation,
          ) {
            return PlayerScreen(
              drama: drama,
              episodeNumber: episodeNumber,
              environment: environment,
              localEpisodeId: localEpisodeId,
            );
          },
      transitionsBuilder:
          (
            BuildContext context,
            Animation<double> animation,
            Animation<double> secondaryAnimation,
            Widget child,
          ) {
            return FadeTransition(opacity: animation, child: child);
          },
    ),
  );
  return closedBySleepTimer ?? false;
}

/// 沉浸式播放页：解析真实播放地址（含加密密钥）后用 media_kit 播放。
///
/// 渲染输出模式按平台选择（[defaultVideoOutputMode]）：Android 用
/// [VideoOutputMode.embed]（MediaCodec 直出 Surface，mpv 的 vo=gpu 在
/// Android 模拟器上无法创建 GL 上下文）；Windows 等桌面平台用
/// [VideoOutputMode.texture]（render API 纹理渲染，vo=gpu 会弹独立
/// 原生窗口）。
///
/// 桌面键盘快捷键（CallbackShortcuts 挂在本页范围，随路由销毁失效）：
/// ↑/PgUp 上一集、↓/PgDn 下一集、空格 播放/暂停、← 快退、
/// → 点按快进 / 长按临时倍速（松手恢复，见 [_handleArrowRight]）、
/// M 静音切换、F 全屏切换（Windows 为窗口全屏）、Esc 全屏中退出全屏。
///
/// 支持多档清晰度切换（dispose 重建整条链路，避免 Surface 复用黑屏）
/// 与倍速调节（切集 / 切清晰度后保持）。
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    required this.drama,
    this.episodeNumber = 1,
    this.environment = PlayerEnvironment.live,
    this.localEpisodeId,
  });

  final Drama drama;
  final int episodeNumber;

  /// 下载页冷启动离线播放用的入口：指定这一集的 episodeId，分集列表拉不到
  /// 时按它找本地文件直接播（下一集等在线功能仍不可用，属预期降级）。
  final String? localEpisodeId;

  /// 播放器依赖：时钟与播放器工厂。widget 测试没有 media_kit 的原生库，
  /// 用它注入假播放器和假时钟。
  final PlayerEnvironment environment;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

/// 一个「可见状态 + 空闲超时自动隐藏」槽位。
///
/// 控制层与解锁角标共用同一套计时启停、条件校验和显隐入口，避免维护两份
/// 几乎相同的计时器逻辑；具体状态读写与可隐藏条件由调用方注入。
class _AutoHideSlot {
  _AutoHideSlot({
    required this.readVisible,
    required this.writeVisible,
    required this.canHide,
    required this.delay,
  });

  final bool Function() readVisible;
  final void Function(bool visible) writeVisible;
  final bool Function() canHide;
  final Duration Function() delay;
  Timer? _timer;

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void schedule() {
    cancel();
    if (!canHide()) return;
    _timer = Timer(delay(), () {
      _timer = null;
      if (canHide()) {
        writeVisible(false);
      }
    });
  }

  void show({bool autoHide = true}) {
    if (!readVisible()) {
      writeVisible(true);
    }
    if (autoHide) {
      schedule();
    } else {
      cancel();
    }
  }

  void hideNow() {
    cancel();
    if (readVisible()) {
      writeVisible(false);
    }
  }
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with SingleTickerProviderStateMixin {
  // media_kit 依赖原生库；纯 Dart 环境（如 widget 测试）初始化会抛错，
  // 因此构建失败时降级为「仅 UI」而不是崩溃。
  Player? _player;
  VideoController? _controller;

  /// 当前主播放器的诊断探针（未启用诊断时为 null）。
  PlayerProbe? _probe;

  /// 桌面端下一集预加载播放器的诊断探针，随预加载播放器一起释放。
  PlayerProbe? _preloadProbe;

  StreamSubscription<bool>? _completedSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _playingSub;

  /// 复用预取地址开流时的一次性错误监听：地址过期时丢弃缓存重试一次。
  StreamSubscription<String>? _cachedOpenErrorSub;

  // 当前分集解析结果（含全部清晰度档位）与正在播放的流。
  PlaybackBundle? _bundle;
  StreamInfo? _currentStream;

  /// 停滞检测与恢复决策：纯 Dart 对象，每次换集/换档重置。
  final PlaybackHealth _health = PlaybackHealth();
  final PlaybackRecovery _recovery = PlaybackRecovery();

  /// 停滞定时器；恢复链自身也会开流，执行期间跳过检测避免误判。
  Timer? _stallTimer;
  bool _recoveryBusy = false;

  /// 当前启动所解析的分集 id（App 侧请求用的 id；bundle 里的 episodeId
  /// 由服务端回填，可能为空）。作废解析缓存时用它。
  String _resolvedEpisodeId = '';

  /// 相邻集预解析缓存：只缓存解析结果，不建第二个 Player。
  ///
  /// Android 的 `vo=mediacodec_embed` 在真机上无法稳定共存两路视频输出，
  /// 双播放器会抢走主画面，表现为「有声音、没画面」（v1.5.0 线上问题）。
  /// 解析额度才是真正贵的一步，缓存 bundle 已足够让切集免二次解析。
  PlaybackBundle? _prefetchedBundle;
  int? _prefetchedEpisode;
  bool _prefetching = false;
  bool _prefetchQueued = false;
  EpisodeHeadCache? _nextHead;
  EpisodeHeadCache? _activeHead;
  bool _headPrefetchAttempted = false;

  /// 桌面端无缝连播：下一集预加载播放器（静音、暂停在首帧）。
  ///
  /// 只在这台机器是桌面、且没有注入假播放器（测试 / 嵌入）时启用：
  /// Android 的 `mediacodec_embed` 不能共存两路 Surface，桌面 texture
  /// 管线则可以，切集时直接换纹理，不用重新 open 当前播放器。
  Player? _preloadPlayer;
  VideoController? _preloadController;
  int? _preloadEpisode;
  PlaybackBundle? _preloadBundle;
  StreamInfo? _preloadStream;
  bool _preloading = false;
  int _preloadGeneration = 0;

  /// 预加载失败过的集号：失败后在当前集内不再反复重试。
  int? _preloadFailedEpisode;

  /// Windows 和 Android 共用片尾窗口，其余桌面平台保留 8 秒窗口。
  Duration get _preloadLead =>
      _isWindowsPlatform || defaultTargetPlatform == TargetPlatform.android
          ? _nextEpisodeLead
          : const Duration(seconds: 8);
  static const Duration _preloadMinRemaining = Duration(seconds: 1);

  /// 连播过渡兜底：解析挂住 / bytevc2 重试时不能一直“冻结帧 + 无控件”。
  static const Duration _autoAdvanceTimeoutLimit = Duration(seconds: 10);
  Timer? _autoAdvanceTimeout;

  /// 播放进度落盘节流间隔（毫秒）：播放中每 5 秒最多写一次。
  static const int _progressWriteIntervalMs = 5000;
  int _lastProgressWriteAt = 0;
  late final HistoryNotifier _history;
  late final AppLifecycleListener _lifecycle;
  bool _lookingForNextSeason = false;

  /// 用户最近一次选择的清晰度；切集后尽量保持同一档位。
  /// 初始值取自设置页的「默认清晰度」，为空表示自动（按最高可用档选）。
  String _preferredDefinition = preferredDefinitionNotifier.value;

  /// 用户倍速：全局值（上次选的），切集 / 切清晰度后保持，不回落 1.0。
  double _rate = playbackRateNotifier.value;

  /// 清晰度切换进行中（防重入）。
  bool _switchingQuality = false;

  /// 当前渲染输出模式。Android 默认 mediacodec_embed；解码器起不来时
  /// 退回 texture（软解码 + 纹理渲染），见 [_rebuildWithSoftwareDecode]。
  VideoOutputMode _outputMode = defaultVideoOutputMode();

  /// DLNA 投屏会话；null 表示未投屏。
  CastController? _cast;
  bool _castLocalWasPlaying = false;

  void _rebuildForCast() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 解码兜底进行中（防重入：兜底只对本页做一次）。
  bool _decodeFallbackInFlight = false;

  late int _episode;
  int _episodeCount = 0;
  List<EpisodeInfo> _episodes = const <EpisodeInfo>[];

  /// 选集面板的开合互斥：从点击到面板关闭全程持有，期间的重复点击直接丢弃。
  ///
  /// 打开面板要先取季列表（从首页直接进播放页时详情还没缓存，要等一次请求），
  /// 这段异步窗口里页面没有任何反馈，用户会连点；没有这把锁，每次点击都会在
  /// 请求返回后各开一层弹窗，最后叠成一摞。
  bool _episodesSheetOpen = false;

  /// 当前播放的那一季对应的剧；切季时整体替换（进度/收藏都按 seriesId 记账）。
  late Drama _activeDrama = widget.drama;

  /// 当前季的 seriesId：拉分集、解析播放都用它，而不是固定的 widget.drama.id。
  late String _seriesId = widget.drama.id;

  /// 自动连播：与设置页共用同一份全局偏好，任一处改动都落盘并同步。
  bool _autoPlay = autoPlayNotifier.value;

  /// 切换自动连播：本页状态 + 全局偏好一起改，设置页与下次启动都跟着变。
  void _setAutoPlay(bool value) {
    setState(() => _autoPlay = value);
    if (!value) _cancelNextHead();
    unawaited(saveAutoPlay(value));
  }

  /// 自然播完自动切集中的防重入（动画期间 completed 可能再次触发）。
  bool _autoAdvancing = false;

  /// 连播过渡：本集播完到下一集真正起播之间为 true。
  ///
  /// 片尾 mpv 会先发 playing(false)，旧逻辑把它当成用户暂停而强制唤出
  /// 控制层，于是每次自动连播交界都会弹出标题栏与进度条。过渡期用它压住
  /// 这次误判，并让加载圈与暂停浮标一起让位；下一集起播时结束。
  bool _autoAdvanceTransition = false;

  /// 片尾最后一帧：桌面端自动连播时先盖在画面上，遮住 mpv 重新 open
  /// 导致的瞬间黑屏；截图失败就退回原来的黑帧表现，不影响播放。
  ui.Image? _lastFrame;
  ui.Image? _freezeFrame;
  bool _capturingFrame = false;
  bool _loading = true;
  bool _controlsVisible = true;

  /// 控制栏里的「播放/暂停」按钮。
  ///
  /// 遥控器场景下控制栏一出现就把焦点放在它上面：一来有可见的焦点描边，
  /// 二来方向键能在控制栏内部走位、OK 直接点按，不用再靠"猜"当前在哪。
  final FocusNode _playButtonFocus =
      FocusNode(debugLabel: 'player.playPause');
  bool _muted = false;
  bool _isFullscreen = false;
  static const MethodChannel _miniPlayerChannel =
      MethodChannel('apexduanju/mini_player');
  bool _miniPlayer = false;
  double? _miniSeekPreview;
  bool _windowBusy = false;

  /// 全屏中进的小窗（仅 macOS 有此路径）：macOS 的原生全屏是独立 Space，
  /// 主窗口带全屏没法直接搬视图，原生 enter 里会先退全屏再搬。Dart 的
  /// [_isFullscreen] 全程不变（对齐 Windows「主窗口全程保持全屏」的表现），
  /// 退小窗后按这个标记经 window_manager 补回全屏。
  bool _miniWasFullscreen = false;

  /// macOS 窗口置顶：原生标题栏图钉（见 macos/Runner/MainFlutterWindow.swift
  /// 的 WindowPinManager），状态归原生所有，与 Windows 的 caption 图钉一致。
  /// 窗口被遮挡时 AppKit 会节流渲染导致画面定格、声音停，置顶即持续播放。
  static const MethodChannel _windowPinChannel =
      MethodChannel('apexduanju/window_pin');
  double _volume = 1.0;
  Offset? _pointerStart;
  String? _error;

  /// 已成功 open 的剧集（seriesId / 集号），用于区分「当前集自行恢复播放」
  /// 与「切集失败后旧集仍在后台播放」。
  String? _openedSeriesId;
  int? _openedEpisode;

  /// 进入错误态时的播放位置；仅当前集继续播放且进度推进时自动清除 [_error]。
  Duration? _errorPosition;

  /// 当前集的弹幕与开关。弹幕是锦上添花：拉取失败就当没有，不影响播放。
  List<DanmakuCue> _danmakuCues = const <DanmakuCue>[];
  String _danmakuEpisodeId = '';
  bool _danmakuOn = danmakuEnabledNotifier.value;

  /// 弹幕层用的播放位置（随 position 流更新，层内部再做补间）。
  final ValueNotifier<Duration> _danmakuClock =
      ValueNotifier<Duration>(Duration.zero);

  /// 弹幕层用的播放状态：暂停时弹幕停住，避免脱离进度条继续滚动。
  final ValueNotifier<bool> _danmakuPlaying = ValueNotifier<bool>(false);

  /// 当前视频显示尺寸：把弹幕限制在画面内，竖屏手机不落到黑边/状态栏。
  int _videoWidth = 0;
  int _videoHeight = 0;
  StreamSubscription<VideoParams>? _videoParamsSub;

  /// 启动序号：每次 [_boot] 自增，异步返回后比对。重试连点 / 切集途中
  /// 会同时存在多次启动，只有最后一次的结果允许改写界面状态，否则先失败的
  /// 旧启动会把已经开播的画面覆盖成错误态（表现为有声音、没画面、还挂着报错）。
  int _bootToken = 0;

  /// 长按画面（移动端）/ 长按 → 键（桌面）：临时切到 [_activeHoldRate]
  /// 倍速，松手恢复用户原倍速。桌面点按 → 照旧快进 5 秒。
  /// 快进/快退由左右滑动与键盘 ←/→ 承担，长按不再做 10 秒步进。
  bool _holdSpeedActive = false;
  static const double _holdRate = 2.0;
  static const double _holdRateHigh = 3.0;

  /// 长按倍速必须比用户当前倍速快，否则用户在 2.5x/3x 下长按反而会变慢。
  /// 3x 以上在共用档位表里取下一档；到顶档（6x）保持原速——但仍占用
  /// 「长按」语义，桌面松手不能补一次点按快进。
  double get _activeHoldRate {
    if (_rate < _holdRate) {
      return _holdRate;
    }
    if (_rate < _holdRateHigh) {
      return _holdRateHigh;
    }
    for (final double rate in kPlaybackRateOptions) {
      if (rate > _rate) {
        return rate;
      }
    }
    return _rate;
  }

  /// 桌面 ←/→ 单次快进/快退的步长。
  static const Duration _keyboardSeekStep = Duration(seconds: 5);

  /// 桌面长按 → 键：按住超过该时长进入临时倍速；松手时不足该时长
  /// 视为「点按」，照旧快进 5 秒（[_keyboardSeekStep]）。
  static const Duration _keyboardHoldThreshold = Duration(milliseconds: 450);

  /// 长按 → 键的判定计时器。← 键与移动端行为不变。
  Timer? _arrowRightHoldTimer;

  /// 桌面 → 键按下/松开的统一判定：点按 = 快进，长按 = 临时倍速。
  /// 只在这里处理 →，CallbackShortcuts 不再挂 →（见 [_shortcutBindings]），
  /// 否则按住期间的自动重复会把快进打成一串。
  bool _handleArrowRight(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return false;
    }
    // 弹层（选集/清晰度/倍速）是独立路由，打开时 → 不归本页管，
    // 与 CallbackShortcuts 的暂停语义保持一致。
    final ModalRoute<Object?>? route = _route;
    if (route == null || !route.isCurrent) {
      // 长按途中被弹层打断：计时取消、倍速复位，KeyUp 也别再补快进。
      _arrowRightHoldTimer?.cancel();
      _arrowRightHoldTimer = null;
      if (_holdSpeedActive) {
        _stopHoldSpeed();
      }
      return false;
    }
    if (event is KeyRepeatEvent) {
      return true; // 长按的系统自动重复，忽略。
    }
    if (event is KeyDownEvent) {
      if (_arrowRightHoldTimer != null) {
        return true; // 已有一轮未结算的按下，忽略。
      }
      _arrowRightHoldTimer = Timer(_keyboardHoldThreshold, () {
        _arrowRightHoldTimer = null;
        _startHoldSpeed();
      });
      return true;
    }
    if (event is KeyUpEvent) {
      _arrowRightHoldTimer?.cancel();
      _arrowRightHoldTimer = null;
      if (_holdSpeedActive) {
        _stopHoldSpeed();
      } else {
        // 按住时长未过阈值：点按语义，快进一步。
        _seekBy(_keyboardSeekStep);
      }
      return true;
    }
    return false;
  }

  /// 左右滑调进度：拖动中持续更新目标位置（整屏宽 = 整集时长），
  /// 松手提交 seek。
  bool _scrubbing = false;
  Duration _scrubTarget = Duration.zero;

  /// 上下滑切集：跟手位移与动画控制器。
  /// [_swipeDirection] 1 = 下一集（从底部进入），-1 = 上一集（从顶部进入）。
  double _swipeDy = 0;
  int _swipeDirection = 0;
  int _swipeToken = 0;
  late final AnimationController _swipeController;
  Animation<double>? _swipeAnimation;

  /// 空格播放/暂停的硬件级兜底：控件点击后焦点会落到按钮上，
  /// CallbackShortcuts 随之失效（空格变成「按下聚焦的按钮」）；
  /// HardwareKeyboard 处理器优先于焦点链，保证任意焦点下空格
  /// 都切播放。仅在播放页路由处于栈顶时接管。
  ModalRoute<Object?>? _route;
  bool _handleKeyEvent(KeyEvent event) {
    // 桌面：→ 键由长按判定独占处理（点按快进 / 长按临时倍速）。
    // 用真正的桌面判定：电视也是 Android，屏幕宽时 _isMobilePlatform 为
    // false，若按「非移动端」当桌面，电视遥控器的 → 会被这里抢去快进。
    if (_isDesktopPlatform && _handleArrowRight(event)) {
      return true;
    }
    // 其余按键只响应按下；KeyUp 不处理——否则按下切一次、松开又切一次，
    // 表现为「短暂切状态然后切回来」。
    if (event is! KeyDownEvent) {
      return false;
    }
    final bool isSpace = event.logicalKey == LogicalKeyboardKey.space;
    final bool isConfirm =
        event.logicalKey == LogicalKeyboardKey.select ||
        event.logicalKey == LogicalKeyboardKey.enter;
    if (!isSpace && !isConfirm) {
      return false;
    }
    final ModalRoute<Object?>? route = _route;
    if (route == null || !route.isCurrent) {
      return false;
    }
    // 控制栏可见时「确定」交给焦点上的控件（默认落在播放/暂停按钮上），
    // 这里不抢，否则又会和按钮的点击各切一次状态。
    //
    // 空格例外：它是键盘快捷键，必须始终由这里消费。手机 compact 布局
    // 底部没有播放/暂停按钮，交给焦点链就再也回不来——暂停后控制层重显，
    // 焦点无处可落，第二次按空格毫无反应（外接键盘上表现为按一下就播不了）。
    //
    // 但焦点确实停在播放/暂停按钮上时，空格必须**放行**给按钮：HardwareKeyboard
    // 的处理器与焦点链的 ActivateIntent 会各切一次（桌面实测两个都触发），
    // 表现为「按空格播一下就停、再按又播一下就停」。按钮在点按时会拿到焦点，
    // 所以这条路径很常见。
    if (isSpace && _playButtonFocus.hasFocus) {
      return false;
    }
    if (!isSpace && _controlsVisible && !_controlsLocked) {
      return false;
    }
    // 必须在这里消费掉（返回 true）：HardwareKeyboard 的处理器跑在焦点链之前，
    // 返回 true 后焦点上的按钮就收不到这次「确定」。之前同时在
    // CallbackShortcuts 里绑了一份，等于一次按键切两次播放状态——于是
    // 看起来就是「按 OK 暂停了，再按回不来」。
    _togglePlay();
    return true;
  }

  /// 鼠标滚轮切集：累计滚动量过阈值触发，带冷却防一格滚多切。
  double _wheelAccum = 0;
  DateTime _lastWheelAt = DateTime.fromMillisecondsSinceEpoch(0);
  void _handleWheelSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || (_isWindowsPlatform && _controlsLocked)) {
      return;
    }
    final DateTime now = DateTime.now();
    _wheelAccum += event.scrollDelta.dy;
    if (_wheelAccum.abs() < 90 ||
        now.difference(_lastWheelAt) < const Duration(milliseconds: 350)) {
      return;
    }
    final int direction = _wheelAccum > 0 ? 1 : -1;
    _wheelAccum = 0;
    _lastWheelAt = now;
    if (direction > 0) {
      _playNext();
    } else {
      _playPrevious();
    }
  }

  /// 控制层自动隐藏延时：桌面 3 秒；移动端 2 秒。
  static const Duration _controlsAutoHideDelay = Duration(seconds: 3);
  static const Duration _mobileControlsAutoHideDelay = Duration(seconds: 2);

  /// 解锁角标自动隐藏延时：桌面端与移动端统一 5 秒。
  static const Duration _unlockAutoHideDelay = Duration(seconds: 5);

  /// 当前按下的指针：按住按钮、拖动滑块期间不自动隐藏控制层/解锁角标。
  final Set<int> _activePointers = <int>{};

  Duration get _controlsAutoHideDuration => _isMobilePlatform
      ? _mobileControlsAutoHideDelay
      : _controlsAutoHideDelay;

  late final _AutoHideSlot _controlsHide = _AutoHideSlot(
    readVisible: () => _controlsVisible,
    writeVisible: _setControlsVisible,
    canHide: () => _canAutoHideControls,
    delay: () => _controlsAutoHideDuration,
  );

  void _setControlsVisible(bool visible) {
    if (!mounted || _controlsVisible == visible) {
      return;
    }
    setState(() => _controlsVisible = visible);
  }

  /// 当前是否满足控制层自动隐藏前提。
  ///
  /// 只判断状态，不关心计时器是否已经启动。
  bool get _canAutoHideControls =>
      _controlsVisible &&
      _playing &&
      !_scrubbing &&
      _miniSeekPreview == null &&
      _activePointers.isEmpty &&
      _playerRouteCurrent &&
      !_controlsLocked;

  void _cancelControlsHide() => _controlsHide.cancel();

  /// 安排控制层自动隐藏。
  ///
  /// 移动端与桌面统一：播放中 2 秒（桌面 3 秒）后隐藏；
  /// 暂停、按住/拖动、弹层打开等状态不隐藏，见 [_canAutoHideControls]。
  void _scheduleControlsHide() => _controlsHide.schedule();

  void _showControls({bool autoHide = true}) =>
      _controlsHide.show(autoHide: autoHide);

  void _hideControlsNow() => _controlsHide.hideNow();

  /// 片尾暂停的「补弹」计时：media_kit 播完先发 playing(false)，此刻还不能
  /// 确定是播完还是用户暂停。先压 350ms，completed 一到就取消；真不是播完
  /// （例如拖到片尾后手动暂停）再把控制层放出来。
  Timer? _pendingControlsReveal;
  bool _playing = false;

  /// 手动切集（上滑 / 下一集按钮 / 选集面板 / 滚轮 / 快捷键）期间是否保持
  /// 控制层收起。
  ///
  /// 切集时播放器会先发一次 playing(false)，按用户暂停处理会把控制层弹出来。
  /// 切集前控制层本来收起（见 [_playNext]），这一路暂停就不该唤出它；
  /// 切集前可见（用户正在操作）则照常显示。只在开流期间（[_loading]）
  /// 生效：启动失败或起播后都回到「暂停常显」。
  bool _switchKeepsControlsHidden = false;

  bool get _pauseByEpisodeSwitch =>
      _switchKeepsControlsHidden && _loading;

  /// 控制层锁定（防误触）：锁定后所有画面手势与控制层全部禁用，
  /// Windows 窗口和移动端横屏提供入口。
  bool _controlsLocked = false;
  bool _unlockVisible = false;
  bool _playerRouteCurrent = true;

  late final _AutoHideSlot _unlockHide = _AutoHideSlot(
    readVisible: () => _unlockVisible,
    writeVisible: _setUnlockVisible,
    canHide: () => _canAutoHideUnlockBadge,
    delay: () => _unlockAutoHideDelay,
  );

  void _setUnlockVisible(bool visible) {
    if (!mounted || _unlockVisible == visible) {
      return;
    }
    setState(() => _unlockVisible = visible);
  }

  bool get _desktopFullscreen =>
      _isWindowFullscreenPlatform && _isFullscreen && !_miniPlayer;

  /// 当前是否满足解锁角标自动隐藏前提。
  ///
  /// 与控件控制层同一套“活动 + 超时”模型：锁定态下任意用户活动显示并
  /// 重置计时；播放中才按 [_unlockAutoHideDelay] 超时隐藏，暂停时与控制栏
  /// 一样常显；指针静止在角标上不冻结计时，弹层打开/指针按住期间不隐藏。
  bool get _canAutoHideUnlockBadge =>
      _controlsLocked &&
      _unlockVisible &&
      _playing &&
      _activePointers.isEmpty &&
      _playerRouteCurrent;

  void _cancelUnlockHide() => _unlockHide.cancel();
  void _scheduleUnlockHide() => _unlockHide.schedule();

  /// 用户活动时显示/保持解锁角标并重置隐藏计时。
  void _showUnlockBadge({bool autoHide = true}) {
    if (!_controlsLocked) return;
    _unlockHide.show(autoHide: autoHide);
  }

  void _hideUnlockBadgeNow() => _unlockHide.hideNow();

  /// 定时关闭：倒计时到点或本集播完时停止播放并退出，见 [_closeForSleepTimer]。
  late final SleepTimer _sleepTimer = SleepTimer(
    now: widget.environment.now,
    onElapsed: _closeForSleepTimer,
  );

  /// 定时关闭的退页只执行一次（completed 流事件与到点回调可能先后到达）。
  bool _sleepTimerClosing = false;

  /// 当前是否宽幅布局（全屏请求或窗口本身宽于高）。
  /// 不用 MediaQuery.orientationOf：折叠屏内屏可能不遵守声明方向而缩放应用，
  /// 方向与窗口形状对不上时应以形状为准（Apple 的 Duo 适配要求）。
  bool get _isWideLayout {
    final Size size = MediaQuery.sizeOf(context);
    return _isFullscreen || size.width > size.height;
  }

  /// 全屏按钮图标/文案所依据的全屏态。
  ///
  /// 不能直接用 [_isWideLayout]：Windows 窗口本身就是横的宽窗，它恒为 true，
  /// 于是进/退全屏图标永远不变（桌面用户实际遇到的问题）。Windows 全屏是
  /// 窗口级全屏，只认 [_isFullscreen]；其它平台的全屏靠强制横屏实现，
  /// 物理旋转后同样是全屏态，沿用 [_isWideLayout]。
  bool get _fullscreenIndicator =>
      _isWindowFullscreenPlatform ? _isFullscreen : _isWideLayout;

  /// 是否走移动端竖屏播放布局。
  ///
  /// 用 [defaultTargetPlatform] 而不是 [Platform.isWindows]：运行时桌面仍然
  /// 走原布局，widget 测试则能直接覆盖移动分支。macOS/Linux 桌面不在
  /// 发版范围，按桌面处理。
  /// 平板（shortestSide ≥ 600）不按手机处理：与 Windows 端一致走桌面
  /// 布局——底部完整控制行、下一集面板，不做胶囊右栏与上下滑手势。
  bool get _isMobilePlatform =>
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) &&
      MediaQuery.sizeOf(context).shortestSide < 600;

  /// 真正的桌面端。
  ///
  /// 不能用 `!_isMobilePlatform` 当作"桌面"：电视也是 Android，但屏幕最短边
  /// ≥600，会掉进"像桌面"的分支——于是第二路预加载播放器（texture 软解）
  /// 和片尾截图这些桌面专属逻辑全在电视上跑起来。前者直接导致两路播放器
  /// 同时出声、CPU 翻倍；后者在 mediacodec_embed 下必然失败，还会每帧重试。
  bool get _isDesktopPlatform =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// 移动端全屏态按返回需要先恢复竖屏再退出页面。
  ///
  /// 不拦的话系统直接 pop：详情页先被横屏宽布局渲染一帧，随后系统旋转
  /// 动画 + 竖屏全量重排叠在页面转场上，表现就是「返回卡、闪一下平板样式」。
  bool get _backNeedsPortraitExit =>
      _isMobilePlatform && !_isWindowFullscreenPlatform && !_miniPlayer && _isFullscreen;

  /// 返回前把方向与系统栏恢复成竖屏态，并等系统真正转回竖屏。
  ///
  /// 轮询窗口形状（最多 1.2 秒）：不看系统报告的方向，折叠屏内屏
  /// 方向与形状不一致时也不会傻等满 1.2 秒。转回竖形后再留两帧让
  /// 详情页先完成竖屏布局，pop 时它就是以竖屏姿态接住转场，不再有横屏帧。
  Future<void> _restorePortraitBeforePop() async {
    if (_isFullscreen) {
      _isFullscreen = false;
      if (mounted) {
        setState(() {});
      }
    }
    SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    final Stopwatch elapsed = Stopwatch()..start();
    while (elapsed.elapsed < const Duration(milliseconds: 1200)) {
      if (!mounted) {
        return;
      }
      final Size windowSize = MediaQuery.sizeOf(context);
      if (windowSize.height >= windowSize.width) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }

  /// 是否启用第二路预加载实现无缝连播。
  ///
  /// 仅桌面且未注入假播放器：widget 测试没有原生解码器，注入的假播放器
  /// 也不该真的多开一路；Android 的 mediacodec_embed 无法共存两路 Surface。
  bool get _seamlessPreloadEnabled =>
      _isDesktopPlatform && widget.environment.platformPlayerFactory == null &&
      _prefetchEnabled;

  bool get _prefetchEnabled =>
      _kEnablePrefetch && (!_isWindowsPlatform || windowsPreloadEnabled);

  void _toggleWindowsPreload() {
    setState(() {
      unawaited(saveWindowsPreload(!windowsPreloadEnabled));
      _disposePreload();
      _clearPrefetch();
      _preloadFailedEpisode = null;
    });
    if (windowsPreloadEnabled && !_loading) {
      unawaited(_prefetchNext());
    }
  }

  /// Windows 窗口和全屏均可锁定控制层。
  bool get _lockAvailable =>
      _isWindowsPlatform || _isMobilePlatform && _isWideLayout;

  void _onMouseHover(PointerEvent event) {
    if (_controlsLocked) {
      _showUnlockBadge();
      return;
    }
    _showControls();
  }

  /// 片尾暂停的补弹：先压一小会儿，等 completed 确认是否进入自动连播。
  ///
  /// 若 350ms 内没有进入连播过渡（用户拖到片尾后暂停），说明这次暂停不会
  /// 切集，控制层需要正常出现，否则用户没有入口继续操作。
  void _scheduleControlsReveal() {
    _pendingControlsReveal?.cancel();
    _pendingControlsReveal = Timer(const Duration(milliseconds: 350), () {
      _pendingControlsReveal = null;
      if (!mounted || _playing || _autoAdvanceTransition) {
        return;
      }
      _showControls(autoHide: false);
    });
  }

  /// 鼠标单击画面：切换播放状态。
  ///
  /// 桌面鼠标维持桌面语义（单击立即切播放/暂停，不做双击延迟）；
  /// 触屏/触控笔点击走 [_handleScreenTapUp] 的来源分流。
  void _onDesktopTap() {
    _togglePlay();
  }

  /// 触摸/触控笔（含倒置触控笔）属于直接输入，不走桌面鼠标语义。
  bool _isDirectPointerKind(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.touch ||
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  /// Windows 触摸会同时合成鼠标事件：记录最近一次直接输入的位置，
  /// 在很短的 [_directInputDedupeWindow] 内同一位置的鼠标点击视为同一批
  /// 合成事件并忽略。窗口不能超过双击判定窗口：Windows 会把鼠标坐标移到
  /// 触摸位置，过宽的时间窗会把随后同位置的真实鼠标点击误吞。一次真实触摸
  /// 只吞掉一次合成鼠标点击。
  static const Duration _directInputDedupeWindow = Duration(milliseconds: 50);
  static const double _directInputDedupeDistance = 24;
  Timer? _directInputDedupeTimer;
  Offset? _lastDirectInputPos;

  void _recordDirectInput(Offset globalPosition) {
    _lastDirectInputPos = globalPosition;
    _directInputDedupeTimer?.cancel();
    _directInputDedupeTimer = Timer(_directInputDedupeWindow, () {
      _directInputDedupeTimer = null;
      _lastDirectInputPos = null;
    });
  }

  bool _isRecentDirectInput(Offset globalPosition) {
    final Offset? pos = _lastDirectInputPos;
    if (pos == null) {
      return false;
    }
    return (globalPosition - pos).distance <= _directInputDedupeDistance;
  }

  void _consumeDirectInputDedupe() {
    _directInputDedupeTimer?.cancel();
    _directInputDedupeTimer = null;
    _lastDirectInputPos = null;
  }

  /// 双击判定窗口。比 Flutter 默认的 300ms 略宽：手速稍慢或设备输入
  /// 有延迟时，300ms 会把一次双击退化成两次单击——横屏表现为控制栏
  /// 「出又收」（看不出切换），竖屏表现为「播了又停」。
  static const Duration _doubleTapWindow = Duration(milliseconds: 320);
  Timer? _pendingTapTimer;
  DateTime? _lastTapAt;
  Offset? _lastTapPos;

  void _cancelPendingTouchTap() {
    _pendingTapTimer?.cancel();
    _pendingTapTimer = null;
    _lastTapAt = null;
    _lastTapPos = null;
  }

  /// 统一的画面点击序列：按 PointerEvent 来源分流。
  ///
  /// - 鼠标：立即切换播放/暂停（桌面语义）；真实鼠标点击会取消尚未落地的
  ///   触摸待定单击，避免触摸单击延迟执行反向覆盖鼠标操作结果；
  /// - 触摸/触控笔：延后 [_doubleTapWindow] 判定单击/双击。桌面触屏、
  ///   Android 平板与移动端横屏复用「单击显隐控制栏、双击切播放」；
  ///   移动端竖屏保留一次点击直接切播放/暂停；
  /// - Windows 触摸合成的鼠标事件按位置与时间窗去重，优先真实触摸；
  /// - 锁定态的点击由 `onTapUp` 直接唤出解锁角标，不进入本方法。
  void _handleScreenTapUp(TapUpDetails details) {
    final DateTime now = DateTime.now();
    final bool directInput = _isDirectPointerKind(details.kind);
    if (!directInput && _isRecentDirectInput(details.globalPosition)) {
      // Windows 触摸合成的鼠标点击：交给真实触摸事件处理，避免同一次
      // 点按被触摸和合成鼠标各触发一次。
      _consumeDirectInputDedupe();
      return;
    }
    if (!directInput) {
      _cancelPendingTouchTap();
      _onDesktopTap();
      return;
    }
    _recordDirectInput(details.globalPosition);
    final bool touchControlsMode = !_isMobilePlatform || _isWideLayout;
    final bool isDouble =
        _pendingTapTimer != null &&
        _lastTapAt != null &&
        now.difference(_lastTapAt!) < _doubleTapWindow &&
        _lastTapPos != null &&
        (details.localPosition - _lastTapPos!).distance < 96;
    _pendingTapTimer?.cancel();
    if (isDouble) {
      _pendingTapTimer = null;
      _lastTapAt = null;
      _lastTapPos = null;
      _onScreenDoubleTap(touchControlsMode: touchControlsMode);
      return;
    }
    _lastTapAt = now;
    _lastTapPos = details.localPosition;
    _pendingTapTimer = Timer(_doubleTapWindow, () {
      _pendingTapTimer = null;
      _lastTapAt = null;
      _lastTapPos = null;
      _onScreenSingleTap(touchControlsMode: touchControlsMode);
    });
  }

  /// 触摸/触控笔单击语义：
  /// - 桌面触屏、Android 平板与移动端横屏（长视频惯例）：只管唤出/收起
  ///   控制栏；暂停态通用常显，不响应收起；
  /// - 移动端竖屏（信息流惯例）：一次点击直接切播放/暂停，
  ///   控制层跟随播放状态显隐，不再「先出栏、第二下才暂停」。
  void _onScreenSingleTap({required bool touchControlsMode}) {
    if (!mounted || _controlsLocked) {
      return;
    }
    if (touchControlsMode) {
      if (!_playing) {
        _showControls(autoHide: false);
        return;
      }
      if (_controlsVisible) {
        _hideControlsNow();
      } else {
        _showControls();
      }
      return;
    }
    _showControls(autoHide: false);
    _togglePlay();
  }

  /// 触摸/触控笔双击语义：桌面触屏与移动端横屏切播放/暂停；移动端
  /// 竖屏双击留给后续「双击收藏」类交互，这里不切状态，避免与单击抵消。
  void _onScreenDoubleTap({required bool touchControlsMode}) {
    if (!mounted || _controlsLocked) {
      return;
    }
    if (touchControlsMode) {
      _togglePlay();
    }
  }

  /// 切换控制层锁定。锁定时立即收起控制层并取消隐藏计时，同时显示解锁
  /// 角标并按“活动 + 5 秒超时”自动隐藏；解锁时收起角标。
  void _toggleLock() {
    final bool locking = !_controlsLocked;
    setState(() {
      _controlsLocked = locking;
    });
    if (locking) {
      _activePointers.clear();
      _hideControlsNow();
      _showUnlockBadge();
    } else {
      _activePointers.clear();
      _hideUnlockBadgeNow();
      // 解锁后重新展示一次控制栏作为操作反馈；播放中按当前平台超时自动隐藏，
      // 暂停时保持常显。
      _showControls();
    }
  }

  /// 本集是否已经播到片尾。
  ///
  /// media_kit 播完时**先**发 playing(false)、**后**发 completed(true)
  ///（见 test/support/fake_platform_player.dart），所以不能只看
  /// [PlayerState.completed]；位置已经贴到片尾同样按播完处理。
  bool get _atEpisodeEnd {
    final Player? player = _player;
    if (player == null) {
      return false;
    }
    if (player.state.completed) {
      return true;
    }
    final Duration total = player.state.duration;
    return total > Duration.zero &&
        player.state.position >= total - const Duration(milliseconds: 700);
  }

  /// 是否还有下一集可连播。
  bool get _hasNextEpisode =>
      _episodeCount == 0 || _episode < _episodeCount;

  /// 片尾是否真的会连播下一集。
  ///
  /// 关闭自动播放、定时选了「播完本集」、已经是最后一集，这三种情况的
  /// 暂停仍应正常唤出控制层（用户需要操作），只有自动连播要压住。
  bool get _autoAdvanceExpected =>
      _autoPlay && !_sleepTimer.stopsAtEpisodeEnd && _hasNextEpisode;

  /// 片尾前抓一帧，供连播过渡遮挡黑帧；截图失败就维持原样。
  void _maybeCaptureLastFrame(Duration position) {
    // 遮罩只在桌面端渲染；Android（含电视）在 mediacodec_embed 下截图必然失败，
    // 之前用 !_isMobilePlatform 判断，电视因屏幕够大被判成桌面，于是片尾每帧
    // 都在尝试截图并失败。
    if (!mounted || !_isDesktopPlatform) {
      return;
    }
    if (_lastFrame != null ||
        _capturingFrame ||
        !_autoAdvanceExpected ||
        _player == null) {
      return;
    }
    final Duration total = _player!.state.duration;
    if (total <= Duration.zero) {
      return;
    }
    // 提前约 1.2 秒截：太晚会截到 mpv 已经清空的帧。
    if (position < total - const Duration(milliseconds: 1200)) {
      return;
    }
    unawaited(_captureLastFrame(_player!));
  }

  Future<void> _captureLastFrame(Player player) async {
    final int episode = _episode;
    _capturingFrame = true;
    try {
      final Uint8List? bytes = await player.screenshot(format: 'image/jpeg');
      if (bytes == null || bytes.isEmpty) {
        return;
      }
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      if (!mounted || player != _player || episode != _episode) {
        frame.image.dispose();
        return;
      }
      _lastFrame?.dispose();
      _lastFrame = frame.image;
    } catch (error) {
      // Android 的 mediacodec_embed 或某些流不支持截图：静默退回黑帧。
      debugPrint('[player] 片尾截图失败: $error');
    } finally {
      _capturingFrame = false;
    }
  }

  /// 新流就绪后让最后一帧多盖 200ms：等纹理真正出第一帧，避免又闪一下黑。
  void _scheduleFreezeFrameRelease() {
    if (_freezeFrame == null) {
      return;
    }
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (!mounted || _freezeFrame == null) {
        return;
      }
      setState(() {
        _freezeFrame?.dispose();
        _freezeFrame = null;
      });
    });
  }

  /// 播放状态流回调：维护 [_playing] 并驱动控制层自动隐藏。
  void _onPlayingChanged(bool playing) {
    final bool wasPlaying = _playing;
    _playing = playing;
    if (playing) {
      _switchKeepsControlsHidden = false;
      _pendingControlsReveal?.cancel();
      _pendingControlsReveal = null;
      // 开流还没结束（_loading）时先留在过渡态：等 [_boot] 真正就绪再收尾，
      // 否则起播瞬间会闪一下加载圈。
      if (!_loading) {
        _autoAdvanceTransition = false;
        _autoAdvanceTimeout?.cancel();
        _autoAdvanceTimeout = null;
      }
      _scheduleControlsHide();
      // 锁定态恢复播放后，解锁角标同步恢复超时隐藏计时。
      _scheduleUnlockHide();
    } else {
      // 暂停时常显，方便操作面板；但片尾自动连播不是用户暂停，控制层
      // 必须保持收起，否则每次切集都会弹出标题栏和进度条。
      _cancelControlsHide();
      // 暂停态解锁角标同样常显，不继续倒计时隐藏。
      _cancelUnlockHide();
      final bool suppress = shouldSuppressPauseControls(
        autoPlay: _autoPlay,
        sleepTimerStopsAtEpisodeEnd: _sleepTimer.stopsAtEpisodeEnd,
        lastEpisode: _episodeCount > 0 && _episode >= _episodeCount,
        episodeEnded: _atEpisodeEnd,
      );
      if (suppress) {
        _scheduleControlsReveal();
      } else if (_pauseByEpisodeSwitch) {
        // 手动切集引起的暂停：保持收起，新集起播后照常计时隐藏。
        _pendingControlsReveal?.cancel();
        _pendingControlsReveal = null;
      } else {
        _pendingControlsReveal?.cancel();
        _pendingControlsReveal = null;
        _showControls(autoHide: false);
      }
    }
    // 播放/暂停切换必须重建：中央暂停浮标的透明度读的是 [_playing]，
    // 上面两个分支都可能不触发 setState——不重建会出现「恢复播放后
    // 图标还挂着，要等控制层自动隐藏那次重建才消失」，暂停时也可能
    // 不出现图标。状态切换频率低（非每帧），重建开销可忽略。
    if (mounted && wasPlaying != playing) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    final current = _route?.isCurrent ?? true;
    if (_playerRouteCurrent != current) {
      _playerRouteCurrent = current;
      if (!current) {
        _activePointers.clear();
        _cancelControlsHide();
        _cancelUnlockHide();
      } else if (_controlsLocked) {
        _showUnlockBadge();
      } else if (_desktopFullscreen) {
        _showControls();
      } else {
        _scheduleControlsHide();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _history = ref.read(historyProvider.notifier);
    _lifecycle = AppLifecycleListener(
      // 息屏 / 最小化：落盘失败只记日志，不能反过来打断应用生命周期回调。
      onHide: () {
        _cancelNextHead();
        _persistProgressSafe();
      },
      // 关窗请求必须等落盘完成，但落盘失败也绝不能取消退出。
      onExitRequested: () async {
        try {
          await _persistProgress(force: true);
        } catch (error) {
          debugPrint('[player] 退出前进度落盘失败: $error');
        }
        return ui.AppExitResponse.exit;
      },
    );
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _swipeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(_onSwipeTick);
    _episode = widget.episodeNumber;
    _episodeCount = _activeDrama.episodes;
    try {
      _buildPlayer();
      _boot();
    } catch (error) {
      _loading = false;
      _error = '播放器初始化失败';
      _errorPosition = _player?.state.position;
    }
  }

  /// 创建 Player / VideoController 并挂好事件监听。
  ///
  /// 首次进入与「切清晰度销毁重建」共用：mediacodec_embed 下在旧
  /// Player 上直接 open 新流，Surface 复用可能导致 MediaCodec 初始化
  /// 失败黑屏，因此切档走 dispose → 重建 → 重新 open 的完整链路。
  void _buildPlayer() {
    // 重建前先把上一路释放掉：之前直接覆盖 _player / _controller / _probe，
    // 旧的 mpv 实例没人回收，切集几轮之后就是明显的卡顿和内存上涨。
    final Player? previous = _player;
    final PlayerProbe? previousProbe = _probe;
    final PlayerBundle bundle = widget.environment.createPlayer(
      videoOutputConfiguration(_outputMode),
      entry: PlayerEntry.playerScreen,
      role: PlayerRole.main,
      outputMode: _outputMode,
    );
    final Player player = bundle.player;
    _player = player;
    _controller = bundle.controller;
    _probe = bundle.probe;
    _openedSeriesId = null;
    _openedEpisode = null;
    _listenCompleted(player);
    _observeProgress(player);
    _listenPlayerLog(player);
    if (previous != null && !identical(previous, player)) {
      unawaited(previous.stop().catchError((Object _) {}).whenComplete(() {
        unawaited(previous.dispose().catchError((Object _) {}));
      }));
      previousProbe?.release();
    }

    // 每秒检查一次「播放中但进度不动」：网络层断流不会抛 error，
    // 只能靠位置停滞发现。恢复链自身也会开流，_recoveryBusy 期间跳过。
    _stallTimer?.cancel();
    _stallTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final Player? player = _player;
      if (player == null ||
          !mounted ||
          _loading ||
          _error != null ||
          _cast != null ||
          _recoveryBusy) {
        return;
      }
      final bool active = (player.state.playing || player.state.buffering) &&
          !player.state.completed;
      if (!_health.stalled(
        position: player.state.position,
        playing: active,
        foreground:
            WidgetsBinding.instance.lifecycleState == ui.AppLifecycleState.resumed,
        now: widget.environment.now(),
      )) {
        return;
      }
      _health.reset();
      final PlaybackBundle? bundle = _bundle;
      final StreamInfo? stream = _currentStream;
      if (bundle == null || stream == null) return;
      _recoveryBusy = true;
      unawaited(
        _runRecovery(
          bundle: bundle,
          stream: stream,
          resumeFrom: player.state.position,
          playWhenReady: true,
        ).whenComplete(() {
          _recoveryBusy = false;
        }),
      );
    });
  }

  /// 音轨/解码诊断：mpv 的报错只在日志里，静默失败时表现为「有画面没声音」。
  void _listenPlayerLog(Player player) {
    player.stream.log.listen((PlayerLog event) {
      if (event.level.contains('error')) {
        debugPrint('[player-audio][${event.level}] ${event.text}');
        _maybeFallbackDecode(event.text);
      }
    });
  }

  /// mediacodec_embed 硬解起不来时退回软解码。
  ///
  /// 现象：模拟器（及缺少 HEVC 硬解的低端真机）上 MediaCodec 初始化失败，
  /// mpv 报 `hevc_mediacodec: MediaCodec 0x0 failed to start`，表现为音频
  /// 与字幕正常、画面全黑。此时换到 texture 模式（media_kit 软渲染管线）
  /// 重新开流即可出画。
  void _maybeFallbackDecode(String text) {
    if (_outputMode != VideoOutputMode.embed) {
      return; // 已经是软解码管线，不再重复兜底
    }
    if (_decodeFallbackInFlight || !mounted) {
      return;
    }
    if (!text.contains('mediacodec') || !text.contains('failed to start')) {
      return;
    }
    _decodeFallbackInFlight = true;
    _probe?.note('player_decode_fallback', <String, Object>{
      'to_mode': VideoOutputMode.texture,
    });
    unawaited(_rebuildWithSoftwareDecode());
  }

  /// 用 texture 模式重建播放器，并接着当前进度重开同一流。
  Future<void> _rebuildWithSoftwareDecode() async {
    final Player? player = _player;
    final StreamInfo? stream = _currentStream;
    if (player == null || stream == null) {
      _decodeFallbackInFlight = false;
      return;
    }
    final Duration resume = player.state.position;
    final bool wasPlaying = player.state.playing;
    debugPrint('[player] mediacodec 启动失败，退回软解码渲染');
    try {
      await _completedSub?.cancel();
      _completedSub = null;
      _releaseProbe();
      try {
        await player.dispose();
      } catch (_) {
        // 旧 Player 销毁失败不阻塞重建。
      }
      _player = null;
      _controller = null;
      _outputMode = VideoOutputMode.texture;
      if (mounted) {
        setState(() {});
      }
      _buildPlayer();
      _decodeFallbackInFlight = false;
      await _boot(
        stream: stream,
        resumeFrom: resume,
        playWhenReady: wasPlaying,
      );
    } catch (_) {
      _decodeFallbackInFlight = false;
      // 旧探针已在重建前释放；若失败发生在 _buildPlayer() 里，新探针还没挂上，
      // 这时直接走诊断服务，否则这次失败在报告里完全消失。
      final PlayerProbe? probe = _probe;
      if (probe != null) {
        probe.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.exception,
        });
      } else {
        widget.environment.diagnosticSink?.record(
          'player_open_failure',
          <String, Object>{'failure': PlayerOpenFailure.exception},
        );
      }
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '播放器初始化失败';
          _errorPosition = _player?.state.position;
        });
      }
    }
  }

  /// 释放主播放器的诊断探针：重建 / 切档 / 退页时调用，先于播放器销毁，
  /// 让日志的时间线停在真实释放点上。
  void _releaseProbe() {
    _probe?.release();
    _probe = null;
  }

  @override
  void dispose() {
    _stallTimer?.cancel();
    // 旋转态兜底复位：正常退页已在 PopScope 里还原，这里兜系统返回 /
    // 其他 pop 路径（dispose 必然晚于页面退场）。
    _resetScreenRotationIfAny();
    // 必须最先释放生命周期监听：后续 _player.dispose() 之后若还有
    // onHide 回调进来，_persistProgress 读到已销毁的 player 会抛。
    _lifecycle.dispose();
    _cancelUnlockHide();
    _pendingTapTimer?.cancel();
    _directInputDedupeTimer?.cancel();
    // macOS 置顶必须在退页时复位，否则退出播放页后窗口永久悬浮。
    _resetWindowPin();
    if (_miniPlayer) {
      unawaited(_miniPlayerChannel.invokeMethod<void>('exit').catchError(
        (Object error) => debugPrint('mini player restore error: $error'),
      ));
    }
    // 全屏态退出时最先恢复窗口/系统形态——必须放在最前且独立保护，
    // 后续进度落盘/播放器销毁若抛错，不能跳过恢复（否则退出播放页后
    // 桌面残留全屏窗口、移动端残留横屏）。
    if (_isFullscreen) {
      _isFullscreen = false;
      if (_isWindowFullscreenPlatform) {
        // 窗口全屏态退出时恢复窗口与标题栏；dispose 不能 await，fire-and-forget。
        unawaited(_restoreWindowsWindow());
      } else {
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[
          DeviceOrientation.portraitUp,
        ]);
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    } else if (_isWindowFullscreenPlatform) {
      // 没进过全屏也兜一次：上一页/异常退出可能留下不可 resize 的状态。
      unawaited(_ensureWindowInteractive());
    }
    // 退出前的最后一次进度落盘（fire-and-forget，不阻塞销毁）。
    _persistProgressSafe();
    // 直接退出页面（没走「结束投屏」）：把投屏侧最后一个已知进度留下，
    // 否则历史停在上一次周期上报的位置。
    final CastController? cast = _cast;
    if (cast != null) {
      _recordCastProgress(CastProgress(
        episode: cast.episode,
        position: cast.position,
        duration: cast.duration,
        completed: false,
      ));
      cast.dispose();
      _cast = null;
    }
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _arrowRightHoldTimer?.cancel();
    _activePointers.clear();
    _cancelControlsHide();
    _pendingControlsReveal?.cancel();
    _autoAdvanceTimeout?.cancel();
    _lastFrame?.dispose();
    _freezeFrame?.dispose();
    _sleepTimer.dispose();
    _swipeController.dispose();
    _clearPrefetch();
    unawaited(_activeHead?.close());
    _disposePreload();
    _completedSub?.cancel();
    _positionSub?.cancel();
    _playingSub?.cancel();
    _cachedOpenErrorSub?.cancel();
    _videoParamsSub?.cancel();
    _danmakuPlaying.dispose();
    _danmakuClock.dispose();
    _cancelFocusRetry();
    _pageFocus.dispose();
    _playButtonFocus.dispose();
    // 探针先于播放器释放：日志的时间线停在真正释放的这一路。
    _probe?.release();
    _probe = null;
    // 先同步发出停止命令（立即静音），再销毁；media_kit 的 dispose 是
    // 异步释放 native 资源，直接 dispose 偶尔会残留音频线程出声。
    try {
      _player?.stop();
    } catch (_) {}
    _player?.dispose();
    super.dispose();
  }

  /// 挂「本集播完」监听；切集 / 提升预加载播放器时复用。
  void _listenCompleted(Player player) {
    _completedSub?.cancel();
    _completedSub = player.stream.completed.listen((bool done) {
      // 开流中 / 切档中不重复响应，避免 completed 连发时连跳两集。
      if (done && mounted && !_loading && !_switchingQuality) {
        _onStreamCompleted();
      }
    });
  }

  /// 监听 position 流做节流写入（每 5 秒一次），并捕获暂停节点。
  ///
  /// 切清晰度销毁重建 Player 时由 [_buildPlayer] 重新挂载，旧订阅先取消。
  void _observeProgress(Player player) {
    _positionSub?.cancel();
    _playingSub?.cancel();
    _danmakuClock.value = player.state.position;
    _positionSub = player.stream.position.listen((Duration position) {
      _danmakuClock.value = position;
      _maybeClearRecoveredError(player, position);
      _persistProgress();
      _maybeCaptureLastFrame(position);
      _maybePreloadNext(position);
      _maybePrefetchAndroidHead(player, position);
    });
    // 弹幕层与播放状态同步：暂停即冻结，恢复后按真实进度继续。
    _danmakuPlaying.value = player.state.playing;
    _playingSub = player.stream.playing.listen((bool playing) {
      _danmakuPlaying.value = playing;
      // 暂停（含播完自动暂停）立即落盘当前进度。
      if (!playing) {
        _persistProgress(force: true);
      }
      _onPlayingChanged(playing);
    });
    // 视频尺寸：弹幕层据此收进画面区域（手机竖屏上下黑边不放弹幕）。
    _videoParamsSub?.cancel();
    _videoSizeFromParams(player.state.videoParams, notify: false);
    _videoParamsSub = player.stream.videoParams.listen(_videoSizeFromParams);
  }

  /// 当前集已在播放且进度向前推进时，说明底层流已从网络抖动中自行恢复，
  /// 清除残留的错误遮罩，并复位停滞检测与恢复配额。
  void _maybeClearRecoveredError(Player player, Duration position) {
    if (_error == null || _loading || !mounted) {
      return;
    }
    if (_openedSeriesId != _seriesId || _openedEpisode != _episode) {
      return;
    }
    if (!player.state.playing || player.state.completed) {
      return;
    }
    if (position <= Duration.zero || position == _errorPosition) {
      return;
    }
    _errorPosition = null;
    _health.reset();
    _recovery.reset();
    setState(() {
      _error = null;
    });
  }

  /// 优先取 display 宽高，再按旋转角度换算为画面实际显示的方向。
  void _videoSizeFromParams(VideoParams params, {bool notify = true}) {
    int width = params.dw ?? 0;
    int height = params.dh ?? 0;
    if (width <= 0 || height <= 0) {
      width = params.w ?? 0;
      height = params.h ?? 0;
    }
    if ((params.rotate ?? 0) % 180 != 0) {
      final int swap = width;
      width = height;
      height = swap;
    }
    // 换流时 media_kit 会先发空尺寸，避免沿用上一集的方向。
    if (!mounted || (width == _videoWidth && height == _videoHeight)) {
      return;
    }
    if (_miniPlayer &&
        width > 0 &&
        height > 0 &&
        (_videoWidth <= 0 ||
            _videoHeight <= 0 ||
            (height > width) != (_videoHeight > _videoWidth))) {
      unawaited(
        _miniPlayerChannel
            .invokeMethod<void>('setOrientation', height > width)
            .catchError((Object error) {
              debugPrint('mini player resize error: $error');
            }),
      );
    }
    if (notify) {
      setState(() {
        _videoWidth = width;
        _videoHeight = height;
      });
    } else {
      _videoWidth = width;
      _videoHeight = height;
    }
  }

  /// 关键节点（息屏 / 退出 / 销毁）的强制落盘：吞掉异常只记日志。
  ///
  /// [_persistProgress] 是 async 的，直接 `try { ... } catch` 捕不到任何
  /// 东西——异常装在返回的 Future 里。这些调用点又都在不能失败的位置
  /// （销毁、生命周期回调、退出请求），所以统一在这里收口。
  void _persistProgressSafe() {
    unawaited(
      _persistProgress(force: true).catchError((Object error) {
        debugPrint('[player] 进度落盘失败: $error');
      }),
    );
  }

  /// 写入观看进度：seriesId / 集号 / 集标题 / 已播秒数 / 总秒数。
  ///
  /// [force] 为 true 时跳过节流（暂停 / 切集 / 切清晰度 / 退出等关键
  /// 节点）；尚未解析出有效时长且未开播时不写，避免覆盖已有进度。
  /// 开流中（[_loading]）与错误页（[_error]）一律不写：此时 position /
  /// duration 都不可信，写了反而会把已有进度冲成 0。
  Future<void> _persistProgress({bool force = false}) async {
    final Player? player = _player;
    if (player == null || _loading || _error != null) {
      return;
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastProgressWriteAt < _progressWriteIntervalMs) {
      return;
    }
    final int positionSeconds = player.state.position.inSeconds;
    final int durationSeconds = player.state.duration.inSeconds;
    if (_cast != null) {
      // 投屏会话存在期间（含已播完 / 出错），进度以电视侧上报为准；
      // 本地播放器停在投屏前那一刻，拿它的位置写历史会把记录冲回去。
      return;
    }
    if (positionSeconds <= 0 && (!force || durationSeconds <= 0)) {
      return;
    }
    _lastProgressWriteAt = positionSeconds > 0 ? now : 0;
    await _history.upsertWatchProgress(
      snapshotFromDrama(
        _activeDrama,
        episodeNumber: _episode,
        episodeTitle: _titleForEpisode(_episode),
        progressSeconds: positionSeconds,
        durationSeconds: durationSeconds,
      ),
    );
  }

  /// 新流的时长：已经有就直接用，否则等播放器报出第一个非零时长。
  /// 拿不到（超时 / 出错）返回零，调用方按「时长未知」处理。
  Future<Duration> _durationWhenLoaded(Player player) async {
    if (player.state.duration > Duration.zero) {
      return player.state.duration;
    }
    try {
      return await player.stream.duration
          .firstWhere((Duration value) => value > Duration.zero)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return Duration.zero;
    }
  }

  /// 拉取分集 → resolve → 设密钥 → open 的完整启动链路。
  ///
  /// [stream] 指定要播放的清晰度档位（切清晰度时传入）；
  /// [resumeFrom] 打开后回跳的进度（切清晰度时保持原位置）；
  /// [playWhenReady] 为 false 时打开后保持暂停；
  /// [isQualitySwitch] 标记本次启动来自切档，失败时走专属兜底。
  Future<void> _boot({
    StreamInfo? stream,
    Duration resumeFrom = Duration.zero,
    bool playWhenReady = true,
    bool isQualitySwitch = false,
    bool androidAutoAdvance = false,
    PlaybackBundle? directRetryBundle,
    String? forcedUrl,
  }) async {
    final Player? player = _player;
    if (player == null) {
      return;
    }
    if (_cast != null) {
      unawaited(_stopCast(resumeLocal: false));
    }
    // 换集 / 换档后，上一集抓的片尾帧与预加载失败标记都不再有效。
    _lastFrame?.dispose();
    _lastFrame = null;
    _preloadFailedEpisode = null;
    final int token = ++_bootToken;
    final EpisodeHeadCache? warmedHead = androidAutoAdvance ? _nextHead : null;
    if (warmedHead != null) _nextHead = null;
    _cancelNextHead();
    _headPrefetchAttempted = false;
    final EpisodeHeadCache? previousHead = _activeHead;
    // 取到本次要播的分集之前为空：这期间若走切档失败兜底，不作废上一集的缓存。
    _resolvedEpisodeId = '';
    _cachedOpenErrorSub?.cancel();
    _cachedOpenErrorSub = null;
    // 本次是否复用了相邻集预解析结果（失败时丢弃缓存重试一次）。
    bool usedCachedBundle = false;
    bool superseded() => !mounted || token != _bootToken;
    setState(() {
      _loading = true;
      _error = null;
      _errorPosition = null;
      _miniSeekPreview = null;
    });
    try {
      final PlaybackRepository repo = ref.read(playbackRepositoryProvider);
      List<EpisodeInfo> episodes;
      if (androidAutoAdvance && _episodeByNumber(_episode)?.playable == true) {
        episodes = _episodes;
      } else {
        try {
          episodes = await repo.episodes(_seriesId);
        } catch (_) {
          // 离线兜底：下载页带着 localEpisodeId 冷启动时，分集列表拉不到，
          // 用占位分集直接走本地文件；确实没有本地文件则按原样报错。
          final PlaybackBundle? local =
              _localBundleIfDownloaded(_seriesId, widget.localEpisodeId ?? '');
          if (widget.localEpisodeId == null || local == null) {
            rethrow;
          }
          episodes = <EpisodeInfo>[
            EpisodeInfo(
              id: widget.localEpisodeId!,
              seriesId: _seriesId,
              number: _episode,
              title: '',
              playable: true,
            ),
          ];
        }
      }
      if (superseded()) {
        return; // 已有更新的启动在跑，旧结果丢弃。
      }
      _episodes = episodes;
      if (episodes.isNotEmpty) {
        _episodeCount = episodes.length;
      }
      EpisodeInfo? episode;
      for (final EpisodeInfo item in episodes) {
        if (item.number == _episode) {
          episode = item;
          break;
        }
      }
      episode ??= episodes.isNotEmpty ? episodes.first : null;
      if (episode == null) {
        throw StateError('没有可用分集');
      }
      _episode = episode.number;
      _resolvedEpisodeId = episode.id;
      // 换集/换档是新的恢复会话：备用地址与重解析各重新获得一次机会。
      _recovery.reset();
      _health.reset();

      // 优先复用相邻集预解析结果：解析额度是限量的，切集不再重复请求。
      PlaybackBundle? cached = directRetryBundle;
      if (cached == null &&
          stream == null &&
          _prefetchedEpisode == episode.number) {
        cached = _prefetchedBundle;
        _clearPrefetch();
      }
      usedCachedBundle = cached != null;
      // 预取到的若是全坏流地址（bytevc2），没被缓存也没必要拿它开流，
      // 交给前台解析去争取恢复机会。
      if (cached != null && !cached.hasPlayableStream) {
        cached = null;
        usedCachedBundle = false;
      }
      // 已下载的集直接放本地文件：不消耗解析额度，断网也能播（连 resolve
      // 都省掉——resolve 本身要联网，离线时会抛）。
      final PlaybackBundle? localBundle =
          _localBundleIfDownloaded(_seriesId, episode.id);
      final PlaybackBundle bundle = localBundle ??
          (cached ?? await repo.resolveForPlayback(episode.id));
      if (superseded()) {
        return; // 页面已退出或已被更新的启动取代：不再 open，避免覆盖现场。
      }
      _bundle = bundle;
      final StreamInfo chosen = _pickStream(bundle, stream);
      final String playUrl = forcedUrl ?? chosen.url;
      final Uri? cachedUri = directRetryBundle == null &&
              warmedHead?.source.toString() == chosen.url
          ? warmedHead?.playableUri
          : null;
      if (chosen.url.isEmpty) {
        throw StateError('没有可用播放地址');
      }
      // issue #8：全部清晰度都是 bytevc2 时 mpv 无法解码（画面黑屏但
      // 弹幕正常）。重解析与换设备的重试已收进仓库的 resolveForPlayback，
      // 这里只负责在仍然失败时给出明确原因，而不是黑屏。
      if (!bundle.streams.first.url.startsWith('file:') &&
          bundle.allUndecodable) {
        if (mounted) {
          _probe?.note('player_open_failure', <String, Object>{
            'failure': PlayerOpenFailure.unsupported,
          });
          setState(() {
            _loading = false;
            _error = '该集视频编码（bytevc2）暂不支持播放，请稍后重试';
            _errorPosition = player.state.position;
            _endAutoAdvanceTransition(revealControls: true);
          });
        }
        return;
      }

      // Surface 就绪后再 open，否则 MediaCodec 会因 surface 为空初始化失败。
      // macOS 窗口在后台/被遮挡时无 VSync 帧回调，endOfFrame 会一直挂起导致
      // 后台切集与加载卡死；macOS 加短超时兜底，其余平台保持原行为。
      if (!androidAutoAdvance ||
          _currentStream == null ||
          _videoWidth <= 0 ||
          _videoHeight <= 0) {
        if (mounted) setState(() {});
        if (defaultTargetPlatform == TargetPlatform.macOS) {
          await WidgetsBinding.instance.endOfFrame.timeout(
            const Duration(milliseconds: 100),
            onTimeout: () {},
          );
        } else {
          await WidgetsBinding.instance.endOfFrame;
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      if (superseded()) {
        return; // 等待期间退出或已被取代：保持销毁状态，不再 open。
      }
      // 本地文件不走 CDN 也没有备用地址，先算出结果供下面的监听判断。
      final bool isLocalFile = bundle.streams.first.url.startsWith('file:');

      // 在线流统一挂开流失败监听：缓存地址用旧头、备用地址、重解析依次尝试。
      // 本地文件没有这些退路，失败直接抛给上层。
      if (!isLocalFile) {
        StreamSubscription<String>? sub;
        sub = player.stream.error.listen((String message) {
          debugPrint('[player] 开流失败: $message');
          unawaited(sub?.cancel());
          if (identical(_cachedOpenErrorSub, sub)) {
            _cachedOpenErrorSub = null;
          }
          if (!mounted || token != _bootToken) return;
          if (cachedUri != null) {
            // 预取头部还没用过，优先重试它（保留原行为）。
            unawaited(
              _boot(
                androidAutoAdvance: true,
                directRetryBundle: bundle,
                resumeFrom: _loading ? Duration.zero : player.state.position,
                playWhenReady: _loading || player.state.playing,
              ),
            );
            return;
          }
          unawaited(
            _runRecovery(
              bundle: bundle,
              stream: chosen,
              resumeFrom: resumeFrom,
              playWhenReady: playWhenReady,
            ),
          );
        });
        _cachedOpenErrorSub = sub;
      }

      // 加密流：内容密钥交给 ffmpeg 解复用层（解密后编码器收到明文）。
      // 每次重建 / 切流后都必须重设，否则黑屏或无声。
      if (bundle.hasKey) {
        await (player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${bundle.contentKeyHex}',
        );
      }
      // 线上流必须带官方 UA（mpv 默认 UA 拉视频 CDN 会被拒，W2 Windows 实测 + POC 结论）。
      if (!isLocalFile) {
        await (player.platform as dynamic).setProperty(
          'user-agent',
          kCdnUserAgent,
        );
      }
      if (superseded()) return;
      await _configureWindowsAudio(player);
      if (superseded()) return;
      // play:false —— 不能让 open 自己起播。
      //
      // open 默认会立刻开始播放：断点续播时先从头响了不到一秒，再 seek 到
      // 上次位置重新开始，听感就是"同一集播了两遍"。改成开流后静音待命，
      // 等续播位置 seek 到位再统一起播。
      try {
        await player.open(
          Media(isLocalFile ? playUrl : cachedUri?.toString() ?? playUrl),
          play: false,
        );
      } catch (_) {
        // 本地文件没有缓存地址可退：开流失败直接交给上层报错。
        if (isLocalFile || cachedUri == null || superseded()) rethrow;
        await _boot(androidAutoAdvance: true, directRetryBundle: bundle);
        return;
      }
      if (superseded()) return;
      _openedSeriesId = _seriesId;
      _openedEpisode = episode.number;
      if (!isLocalFile) {
        _activeHead = cachedUri == null ? null : warmedHead;
        _probe?.note('player_open_path', <String, Object>{
          'episode': episode.number,
          'head_cached': cachedUri != null,
        });
      }

      // 确保声音开启（部分设备/模拟器默认音量或静音状态会继承系统设置）。
      await player.setVolume(_muted ? 0 : _volume * 100);
      // 保持用户设置的倍速（切集 / 切清晰度不回落 1.0）。
      await player.setRate(_rate);
      if (resumeFrom > Duration.zero) {
        // open() 只下达加载命令就返回，此时发的 seek 会被 mpv 丢掉：
        // 等拿到时长（流已加载完）再跳。已知时长且短于原进度则钳到结尾。
        final Duration total = await _durationWhenLoaded(player);
        if (superseded()) {
          return;
        }
        final Duration target = total > Duration.zero && resumeFrom > total
            ? total
            : resumeFrom;
        if (target > Duration.zero) {
          await player.seek(target);
        }
      }
      // seek / 倍速设置等待期间可能已经切集，旧请求不能再改变新流的播停态。
      if (superseded()) return;
      // 位置就位之后才决定播还是停，避免"先播一瞬再跳"。
      if (playWhenReady) {
        await player.play();
      } else {
        await player.pause();
      }
      if (superseded()) return;
      _currentStream = chosen;
      _preferredDefinition = chosen.definition;
      _probe?.note('player_opened', <String, Object>{
        'episode': episode.number,
        'encrypted': bundle.hasKey,
      });
      unawaited(_loadDanmaku(episode.id));

      if (mounted) {
        setState(() {
          _loading = false;
          // 自动连播的过渡到「新流已就绪」为止：控制层保持收起，加载圈
          // 也不再出现；下一帧起就是正常播放的观感。
          _autoAdvanceTransition = false;
        });
            _autoAdvanceTimeout?.cancel();
        _autoAdvanceTimeout = null;
        _scheduleFreezeFrameRelease();
        _lastProgressWriteAt = 0;
        unawaited(_persistProgress(force: true));
        // 当前集开播后再预解析下一集，避免未观看也消耗解析额度。
        unawaited(_prefetchNext());
      }
    } on ApiException catch (error) {
      debugPrint('[player] 解析失败 ${error.code}: ${error.message}');
      if (superseded()) {
        return; // 旧启动的失败不能覆盖新启动的结果。
      }
      if (usedCachedBundle && !isQualitySwitch) {
        // 预取地址有时效，暂停久了可能已过期：丢弃缓存按正常链路重试一次。
        unawaited(
          _retryWithoutCache(
            stream: stream,
            resumeFrom: resumeFrom,
            playWhenReady: playWhenReady,
          ),
        );
        return;
      }
      if (isQualitySwitch) {
        await _handleSwitchFailure(stream, resumeFrom);
      } else if (mounted) {
        _probe?.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.api,
        });
        setState(() {
          _loading = false;
          _error = error.userMessage;
          _errorPosition = player.state.position;
          _endAutoAdvanceTransition(revealControls: true);
        });
          }
    } catch (error) {
      if (superseded()) {
        return;
      }
      if (usedCachedBundle && !isQualitySwitch) {
        unawaited(
          _retryWithoutCache(
            stream: stream,
            resumeFrom: resumeFrom,
            playWhenReady: playWhenReady,
          ),
        );
        return;
      }
      if (isQualitySwitch) {
        await _handleSwitchFailure(stream, resumeFrom);
      } else if (mounted) {
        _probe?.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.exception,
        });
        setState(() {
          _loading = false;
          _error = '播放失败，请重试';
          _errorPosition = player.state.position;
          _endAutoAdvanceTransition(revealControls: true);
        });
          }
    } finally {
      if (!identical(warmedHead, _activeHead)) unawaited(warmedHead?.close());
      if (!identical(previousHead, _activeHead)) unawaited(previousHead?.close());
    }
  }

  /// 已下载则返回只含本地文件的假 bundle（成品是已解密 MP4）；未下载返回
  /// null。纯同步探测（目录列表缓存在内存、existsSync 不进事件循环），
  /// widget 测试的 fake async 里也能安全调用。
  PlaybackBundle? _localBundleIfDownloaded(
    String dramaId,
    String episodeId,
  ) {
    try {
      for (final String root in DownloadPaths.knownRootsSync()) {
        final String path =
            DownloadStore.episodePath(root, dramaId, episodeId);
        final File file = File(path);
        if (file.existsSync()) {
          return PlaybackBundle(
            episodeId: episodeId,
            streams: <StreamInfo>[
              StreamInfo(
                definition: '已下载',
                url: Uri.file(path).toString(),
                backupUrl: '',
              ),
            ],
          );
        }
      }
    } catch (_) {
      // 文件系统探测失败按未下载处理，走线上解析。
    }
    return null;
  }

  /// 从 bundle 里挑出要播放的流：优先显式指定的档位，其次用户最近
  /// 选择的清晰度，最后按 [PlaybackBundle.preferred]（未加密 + 最高分辨率）。
  /// 同档位/兜底选择都优先跳过无法解码的流（bytevc2，issue #8）。
  StreamInfo _pickStream(PlaybackBundle bundle, StreamInfo? requested) {
    if (requested != null) {
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == requested.definition &&
            item.url.isNotEmpty &&
            !item.undecodable) {
          return item;
        }
      }
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == requested.definition && item.url.isNotEmpty) {
          return item;
        }
      }
    }
    if (_preferredDefinition.isNotEmpty) {
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == _preferredDefinition &&
            item.url.isNotEmpty &&
            !item.undecodable) {
          return item;
        }
      }
      for (final StreamInfo item in bundle.streams) {
        if (item.definition == _preferredDefinition && item.url.isNotEmpty) {
          return item;
        }
      }
    }
    return bundle.decodablePreferred ??
        bundle.preferred ??
        const StreamInfo(definition: '未知', url: '', backupUrl: '');
  }

  /// 清晰度切换：mediacodec_embed 下在旧 Player 上复用 Surface 直接
  /// open 新流可能黑屏，因此走 dispose → 重建 Player → [._boot] 重开
  /// → seek 回原位置的整条链路，Surface 等待时序与首次进场完全一致。
  Future<void> _switchQuality(StreamInfo target) async {
    if (_switchingQuality || _loading) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration resume = player.state.position;
    final bool wasPlaying = player.state.playing;
    // 换清晰度会重建当前播放器，预加载的下一集也要作废重来。
    _disposePreload();
    // 换流前落盘当前进度；重建后节流写入会在新流上继续。
    _persistProgress(force: true);
    _switchingQuality = true;
    _probe?.note('player_quality_switch');
    try {
      await _completedSub?.cancel();
      _completedSub = null;
      _releaseProbe();
      try {
        await player.dispose();
      } catch (_) {
        // 旧 Player 销毁失败不阻塞重建，继续尝试换新实例。
      }
      _player = null;
      _controller = null;
      if (mounted) {
        setState(() {});
      }
      try {
        _buildPlayer();
      } catch (_) {
        widget.environment.diagnosticSink?.record(
          'player_open_failure',
          <String, Object>{'failure': PlayerOpenFailure.exception},
        );
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '播放器初始化失败';
            _errorPosition = _player?.state.position;
          });
        }
        return;
      }
      await _boot(
        stream: target,
        resumeFrom: resume,
        playWhenReady: wasPlaying,
        isQualitySwitch: true,
      );
    } finally {
      _switchingQuality = false;
    }
  }

  /// 统一恢复入口：按「备用地址 → 作废缓存重解析 → 停止」依次尝试。
  /// 每个会话内 backup / refresh 各最多一次，由 [_recovery] 保证。
  Future<void> _runRecovery({
    required PlaybackBundle bundle,
    required StreamInfo stream,
    required Duration resumeFrom,
    required bool playWhenReady,
  }) async {
    switch (_recovery.next(stream)) {
      case PlaybackRecoveryAction.backup:
        _probe?.note('player_recovery', <String, Object>{
          'action': 'backup',
          'episode': _resolvedEpisodeId,
        });
        await _boot(
          forcedUrl: stream.backupUrl,
          stream: _currentStream,
          resumeFrom: resumeFrom,
          playWhenReady: playWhenReady,
        );
      case PlaybackRecoveryAction.refresh:
        _probe?.note('player_recovery', <String, Object>{
          'action': 'refresh',
          'episode': _resolvedEpisodeId,
        });
        await _retryWithoutCache(
          stream: _currentStream,
          resumeFrom: resumeFrom,
          playWhenReady: playWhenReady,
        );
      case PlaybackRecoveryAction.stop:
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '播放失败，请稍后重试';
            _errorPosition = _player?.state.position;
          });
          _endAutoAdvanceTransition(revealControls: true);
        }
    }
  }

  /// 复用的预取地址开流 / 启动失败：先作废该集在仓库里的解析缓存再重试。
  /// 只作废这一集——仓库缓存不淘汰，不作废的话 [._boot] 会拿回同一个
  /// 失效地址；整库作废则会丢掉其余分集已解析的结果。
  Future<void> _retryWithoutCache({
    StreamInfo? stream,
    Duration resumeFrom = Duration.zero,
    bool playWhenReady = true,
  }) {
    if (_resolvedEpisodeId.isNotEmpty) {
      ref.read(playbackRepositoryProvider).invalidate(_resolvedEpisodeId);
    }
    return _boot(
      stream: stream,
      resumeFrom: resumeFrom,
      playWhenReady: playWhenReady,
    );
  }

  /// 切档失败兜底：流 URL 带 expiresAt，过期是失败主因。
  /// 作废本集的解析缓存（下次 resolve 强制重新拉取），提示后用新地址重试一次；
  /// 重试再失败则落到通用错误态，不无限递归。
  Future<void> _handleSwitchFailure(
    StreamInfo? target,
    Duration resumeFrom,
  ) async {
    if (_resolvedEpisodeId.isNotEmpty) {
      ref.read(playbackRepositoryProvider).invalidate(_resolvedEpisodeId);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('清晰度切换失败，请重新解析'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
    if (_player == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '播放器初始化失败';
          _errorPosition = _player?.state.position;
        });
      }
      return;
    }
    await _boot(stream: target, resumeFrom: resumeFrom);
  }

  /// 流自然播完：定时选了「播完本集」就退出，否则按自动播放决定是否切下一集。
  void _onStreamCompleted() {
    switch (episodeEndAction(
      autoPlay: _autoPlay,
      sleepTimerStopsAtEpisodeEnd: _sleepTimer.stopsAtEpisodeEnd,
    )) {
      case EpisodeEndAction.closeForSleepTimer:
        _closeForSleepTimer();
      case EpisodeEndAction.advance:
        if (_autoAdvanceExpected) {
          _beginAutoAdvance();
        } else if (!_hasNextEpisode) {
          unawaited(_advanceSeasonAtEnd());
        }
      case EpisodeEndAction.none:
        break;
    }
  }

  Future<void> _advanceSeasonAtEnd() async {
    if (_lookingForNextSeason) return;
    final int token = _bootToken;
    _lookingForNextSeason = true;
    try {
      final List<SeasonInfo> seasons = await _loadSeasons();
      if (!mounted || _route?.isActive != true || token != _bootToken ||
          !_autoPlay || _sleepTimer.stopsAtEpisodeEnd || _sleepTimerClosing ||
          _player?.state.completed != true) {
        return;
      }
      final current = seasons.where((s) => s.seriesId == _seriesId).firstOrNull;
      if (current == null) {
        // 单季剧、或 seriesId 与季列表对不上：没有可续播的下一季。
        debugPrint('[player] 季末续播跳过：当前季不在季列表里($_seriesId)');
        return;
      }
      final next = seasons.where((s) => s.index == current.index + 1).firstOrNull;
      if (next != null && next.episodeCount > 0 && next.seriesId.isNotEmpty) {
        _switchKeepsControlsHidden = !_controlsVisible || _controlsLocked;
        _switchSeason(next);
      }
    } catch (error) {
      // 续播失败只能放弃本次：片尾已经停住，用户仍可手动选集切季。
      debugPrint('[player] 季末续播失败: $error');
    } finally {
      _lookingForNextSeason = false;
    }
  }

  /// 进入自动连播过渡：立即收起控制层且不做淡出。
  ///
  /// 若只靠上面 [_onPlayingChanged] 的压制，控制层本来已经收起时没问题；
  /// 但用户刚暂停/暂停中播完时它是可见的，这里要让它立刻消失，避免旧标题、
  /// 旧进度条与下一集集号在同一帧里闪一下。
  void _beginAutoAdvance() {
    _autoAdvanceTransition = true;
    _cancelControlsHide();
    _pendingControlsReveal?.cancel();
    _pendingControlsReveal = null;
    // 解析挂住 / bytevc2 重试时不能一直“冻结帧 + 无控件 + 无加载圈”。
    _autoAdvanceTimeout?.cancel();
    _autoAdvanceTimeout = Timer(_autoAdvanceTimeoutLimit, () {
      if (!mounted || !_autoAdvanceTransition) {
        return;
      }
      debugPrint('[player] 连播过渡超时，恢复控制层');
      setState(() {
        _endAutoAdvanceTransition(revealControls: true);
      });
    });
    // 预加载播放器已经出好首帧：直接换纹理，既没有黑帧也没有冻结帧。
    if (_preloadReady) {
      _freezeFrame?.dispose();
      _freezeFrame = null;
      _lastFrame?.dispose();
      _lastFrame = null;
      _hideControlsNow();
      _promotePreload();
      return;
    }
    // 用片尾截到的最后一帧盖住重新 open 的黑帧；没有截图就维持原样。
    _freezeFrame?.dispose();
    _freezeFrame = _lastFrame;
    _lastFrame = null;
    _hideControlsNow();
    if (!_onEpisodeCompleted()) {
      _endAutoAdvanceTransition(revealControls: true);
      setState(() {});
    }
  }

  /// 结束连播过渡。[revealControls] 用于启动失败：错误页不能没有控制栏。
  void _endAutoAdvanceTransition({bool revealControls = false}) {
    if (!_autoAdvanceTransition) {
      return;
    }
    _autoAdvanceTransition = false;
    _autoAdvanceTimeout?.cancel();
    _autoAdvanceTimeout = null;
    _pendingControlsReveal?.cancel();
    _pendingControlsReveal = null;
    if (revealControls) {
      _showControls(autoHide: false);
    }
    _freezeFrame?.dispose();
    _freezeFrame = null;
  }

  Future<void> _showSleepTimerSheet() async {
    final SleepTimerOption? picked = await _showPlayerSheet<SleepTimerOption>(
      builder: (BuildContext context) =>
          SleepTimerSheet(current: _sleepTimer.state.value),
    );
    if (picked == null || !mounted) {
      return;
    }
    _applySleepTimer(picked);
  }

  /// 应用定时选项并提示。重新选择即覆盖：倒计时与「播完本集」互斥。
  void _applySleepTimer(SleepTimerOption option) {
    if (option == SleepTimerOption.off) {
      _sleepTimer.cancel();
    } else if (option == SleepTimerOption.episodeEnd) {
      _sleepTimer.armUntilEpisodeEnd();
      _cancelNextHead();
    } else {
      _sleepTimer.startCountdown(option.duration);
    }
    debugPrint('[player] 定时关闭：${option.label}');
    _showPlayerSnackBar(sleepTimerFeedback(option));
  }

  /// 播放页的短提示：底部悬浮条，会盖住底部控制行几秒（与页面内其它提示一致）。
  void _showPlayerSnackBar(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  /// 定时关闭到点：停播并退出播放页。
  ///
  /// 必须显式停掉播放器再退页：应用退到后台 / 息屏时 Flutter 不调度帧，
  /// 路由退场动画不会推进，[dispose] 要等下次回到前台才执行——只 pop 的话
  /// 声音会一直放到用户点亮屏幕。
  void _closeForSleepTimer() {
    if (_sleepTimerClosing || !mounted) {
      return;
    }
    _sleepTimerClosing = true;
    debugPrint('[player] 定时关闭到点：停止播放并退出');
    // 先解除定时：到点后不再处于任何模式，入口随之恢复成未开启的样子。
    _sleepTimer.cancel();
    // 作废还在路上的启动（例如刚触发的自动连播）：退场的 180ms 里本页仍
    // mounted，不作废的话它会把下一集开流。
    _bootToken++;
    _cancelNextHead();
    _persistProgress(force: true);
    unawaited(_stopPlayback());
    // 用户刚好自己按了返回（路由已在退场）时不再提示，也不再多 pop 一次。
    if (_popPlayerRoute()) {
      _showPlayerSnackBar('定时关闭，已停止播放');
    }
  }

  /// 停播并吞掉异常：[Player.stop] 是异步的，退页过程中播放器可能正被切档
  /// 重建销毁；失败也不阻塞退页，dispose 还会再停一次。
  Future<void> _stopPlayback() async {
    try {
      await _player?.stop();
    } catch (_) {}
  }

  /// 退出播放页，返回退页是否由本次调用发起。
  ///
  /// 上面还盖着弹层（选集 / 定时面板 / 弹幕设置）时一并关掉——否则 pop 只会
  /// 关掉最上层的弹层，播放器继续播。以 `true` 作为路由结果，让 [openPlayer]
  /// 的调用方知道这次退出来自定时关闭。
  bool _popPlayerRoute() {
    final ModalRoute<Object?>? route = _route;
    final NavigatorState? navigator = route?.navigator;
    // 路由已在退场（用户刚按了返回，180ms 动画里本页仍 mounted）或已被移除时
    // isActive 为 false，它也就不是「当前路由」：再往下走 popUntil 的谓词永远
    // 不成立，会一路 pop 到根路由，把整个导航栈清空。
    if (route == null ||
        !route.isActive ||
        navigator == null ||
        !navigator.mounted) {
      return false;
    }
    if (!route.isCurrent) {
      navigator.popUntil((Route<dynamic> above) => above == route);
    }
    if (!route.isCurrent) {
      return false;
    }
    navigator.pop(true);
    return true;
  }

  /// Android 自然播完时直接开下一集，iOS 竖屏保留上滑过渡。
  ///
  /// 返回是否真的启动了切集；没启动时调用方要把连播过渡收掉。
  bool _onEpisodeCompleted() {
    if (_autoAdvancing) {
      return false;
    }
    if (_episodeCount > 0 && _episode + 1 > _episodeCount) {
      return false;
    }
    if (_switchingQuality) {
      return false;
    }
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    if (isAndroid || !_isMobilePlatform || _isWideLayout) {
      if (isAndroid && (_swipeDirection != 0 || _swipeController.isAnimating)) {
        ++_swipeToken;
        _swipeController.stop();
        _swipeDy = 0;
        _swipeDirection = 0;
      }
      _playNext(androidAutoAdvance: isAndroid);
      return true;
    }
    _autoAdvancing = true;
    setState(() => _swipeDirection = 1);
    unawaited(
      _commitSwipe(1).whenComplete(() => _autoAdvancing = false),
    );
    return true;
  }

  /// 投屏期间本地播放器只是被暂停着：这些入口必须转给投屏会话，否则会出现
  /// 本地与电视同时出声，或下一集的预加载快路径（不经过 `_boot`）绕过停投屏。
  void _playNext({bool androidAutoAdvance = false}) {
    final CastController? cast = _cast;
    if (cast != null) {
      unawaited(cast.next());
      return;
    }
    if (_switchingQuality) {
      return;
    }
    final int next = _episode + 1;
    if (_episodeCount > 0 && next > _episodeCount) {
      return;
    }
    // 下一集已经预加载好：直接换纹理，零黑帧。
    if (_preloadReady) {
      _promotePreload();
      return;
    }
    _disposePreload();
    // 切集前把当前集的最终进度落盘（播完时 progress==duration，
    // 该集会自然移出「继续观看」但保留在历史里）。
    _persistProgress(force: true);
    setState(() {
      _switchKeepsControlsHidden = !_controlsVisible;
      _episode = next;
    });
    _boot(androidAutoAdvance: androidAutoAdvance);
  }

  void _playPrevious() {
    final CastController? cast = _cast;
    if (cast != null) {
      unawaited(cast.previous());
      return;
    }
    if (_switchingQuality) {
      return;
    }
    final int previous = _episode - 1;
    if (previous < 1) {
      return;
    }
    _disposePreload();
    _persistProgress(force: true);
    setState(() {
      _switchKeepsControlsHidden = !_controlsVisible;
      _episode = previous;
    });
    _boot();
  }

  /// 是否走 Windows 窗口全屏形态：用 defaultTargetPlatform 而非
  /// Platform.isWindows，widget 测试才能以 debugDefaultTargetPlatformOverride
  /// 模拟 Windows；真实 Windows 桌面上二者一致。
  bool get _isWindowsPlatform => defaultTargetPlatform == TargetPlatform.windows;

  Future<void> _configureWindowsAudio(Player player) async {
    final PlatformPlayer? platform = player.platform;
    if (_isWindowsPlatform && platform is NativePlayer) {
      // Windows 的 libmpv 默认在高倍速下静音，放宽变速滤镜的上限。
      await platform.setProperty('af', 'scaletempo2:max-speed=8');
    }
  }

  /// 是否走窗口全屏（无标题栏）而不是「强制横屏 + 沉浸式系统栏」。
  ///
  /// Windows、macOS 和 Linux 通过 window_manager 控制窗口。
  /// 小窗（[_toggleMiniPlayer]）在 Windows 与 macOS 都有原生实现，见
  /// `apexduanju/mini_player` 通道。
  bool get _isWindowFullscreenPlatform =>
      _isWindowsPlatform ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// 是否需要退页时复位窗口置顶（macOS 的原生标题栏图钉）。
  /// Windows 的置顶是原生图钉（caption_pin.cpp，由系统标题栏管理），原生端
  /// 自己负责，这里不掺和。用 defaultTargetPlatform 以便测试覆盖。
  bool get _isMacOSPlatform => defaultTargetPlatform == TargetPlatform.macOS;

  /// 小窗有原生实现的平台：Windows 的二级 Win32 窗口、macOS 的 NSWindow
  /// 搬移（macos/Runner/MiniPlayerWindow.swift）。通道未注册的平台上
  /// invoke 会 MissingPluginException，入口必须先按平台收住。
  bool get _miniPlayerSupported => _isWindowsPlatform || _isMacOSPlatform;

  /// 「旋转画面」放出的平台：Windows 与 macOS。同一套纯 Dart 实现理论
  /// 上 Linux 也走得通，但全屏/窗口链路未在那边验收过，先不放出入口。
  bool get _screenRotationSupported => _isWindowsPlatform || _isMacOSPlatform;

  /// 退页兜底：让原生把 macOS 标题栏图钉复位，避免退出播放页后窗口永久悬浮。
  /// dispose 里 fire-and-forget，吞异常只打日志；非 macOS 平台没有该通道实现，
  /// 调用会被 MissingPluginException 接住，直接不发。
  void _resetWindowPin() {
    if (!_isMacOSPlatform) return;
    unawaited(
      _windowPinChannel.invokeMethod<void>('unpin').catchError(
        (Object error) => debugPrint('window pin unpin error: $error'),
      ),
    );
  }

  Future<void> _toggleMiniPlayer() async {
    if (_windowBusy) return;
    _windowBusy = true;
    final bool entering = !_miniPlayer;
    try {
      // 小窗只展示当前一路视频，预加载的下一集先释放。
      if (entering) {
        _disposePreload();
        // 旋转生效时先进小窗，主窗口视图会被搬走，方向先还原。
        _resetScreenRotationIfAny();
      }
      // macOS 从全屏进小窗：原生 enter 里先退全屏、等过渡结束再搬视图，
      // 这里先记住来源态，退小窗后补回全屏（见 [_miniWasFullscreen]）。
      if (entering && _isMacOSPlatform) {
        _miniWasFullscreen = _isFullscreen;
      }
      // 先收起完整控制栏，避免缩窗时短暂溢出；恢复时等窗口放大再显示。
      if (entering) setState(() => _miniPlayer = true);
      await _miniPlayerChannel.invokeMethod<void>(
        entering ? 'enter' : 'exit',
        entering ? _videoHeight > _videoWidth : null,
      );
      if (!entering && mounted) {
        setState(() {
          _miniPlayer = false;
          _miniSeekPreview = null;
        });
        // 补回全屏：Windows 的主窗口全程保持全屏无需此步；macOS 的原生
        // 全屏在进小窗时退掉了，这里走与 F 键进全屏完全相同的链路。失败
        // 只落回窗口态（[_applyWindowsFullscreen] 内部会把标题栏恢复好），
        // [_isFullscreen] 跟着归位，不显示假全屏态。
        if (_miniWasFullscreen && _isMacOSPlatform) {
          _miniWasFullscreen = false;
          try {
            await _applyWindowsFullscreen(true);
          } catch (error) {
            debugPrint('mini player fullscreen restore error: $error');
            if (mounted) setState(() => _isFullscreen = false);
          }
        }
      }
    } catch (error) {
      _miniWasFullscreen = false;
      if (entering && mounted) setState(() => _miniPlayer = false);
      debugPrint('mini player error: $error');
    } finally {
      _windowBusy = false;
    }
  }

  /// Windows 全屏形态切换：先藏系统标题栏再进窗口全屏；退出时先出全屏
  /// 再恢复标题栏（finally 保证必恢复，避免残留在无标题栏的中间态）。
  Future<void> _applyWindowsFullscreen(bool fullscreen) async {
    if (fullscreen) {
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
      try {
        await windowManager.setFullScreen(true);
      } catch (_) {
        // 进全屏失败必须把标题栏放回来，否则窗口无标题栏又不是全屏。
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        rethrow;
      }
      return;
    }
    try {
      await windowManager.setFullScreen(false);
    } finally {
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      // 兜底：全屏链路里 window_manager 会把窗口标成不可 resize，
      // 某些失败路径会残留，表现为标题栏拖不动、边框拉不动。
      await windowManager.setResizable(true);
      // macOS 的置顶由原生 WindowPinManager 管理，退出全屏后由它自己监听
      // didExitFullScreenNotification 补回 floating level，Dart 不掺和。
    }
  }

  /// 把主窗口恢复到「可拖动 / 可缩放 / 系统标题栏」状态。
  ///
  /// 只在 Windows 播放页使用；全屏失败、dispose 中途等路径都可能留下
  /// 无标题栏或不可 resize 的中间态。
  Future<void> _ensureWindowInteractive() async {
    if (!_isWindowFullscreenPlatform) {
      return;
    }
    try {
      await windowManager.setResizable(true);
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    } catch (error) {
      debugPrint('windowManager restore interactive error: $error');
    }
  }

  /// dispose 路径的恢复：吞异常只打日志，不阻塞销毁。
  Future<void> _restoreWindowsWindow() async {
    try {
      await _applyWindowsFullscreen(false);
    } catch (error) {
      debugPrint('windowManager restore error: $error');
    }
    await _ensureWindowInteractive();
  }

  /// 全屏切换：桌面（Windows）用无标题栏的窗口全屏（不转方向、
  /// 不动系统栏）；移动端维持原「强制横屏 + 沉浸式系统栏」。
  Future<void> _toggleFullscreen() async {
    if (_miniPlayer || _windowBusy) return;
    final bool fullscreen = !_isFullscreen;
    setState(() => _isFullscreen = fullscreen);
    if (_isWindowFullscreenPlatform) {
      _windowBusy = true;
      try {
        await _applyWindowsFullscreen(fullscreen);
      } catch (error) {
        debugPrint('windowManager fullscreen error: $error');
        // 切换失败把 UI 状态回滚，不显示假全屏态。
        if (mounted && _isFullscreen == fullscreen) {
          setState(() => _isFullscreen = !fullscreen);
        }
        return;
      } finally {
        _windowBusy = false;
      }
      if (!mounted) return;
      // 桌面进入/退出全屏都重新展示控制栏并重置计时：播放中按空闲超时
      // 隐藏，暂停时常显。
      _showControls();
      return;
    }
    if (fullscreen) {
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      // 进入全屏即开始计时，播放中 2 秒后收起控制层。
      _scheduleControlsHide();
    } else {
      // 退出全屏回到竖屏：取消计时并保证控制层可见。
      _showControls(autoHide: false);
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      // 等方向恢复后再预取，避免仍处于横屏时被 gate 掉。
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (mounted) {
          unawaited(_prefetchNext());
        }
      });
    }
  }

  /// 桌面「旋转画面」状态机：0 → 顺时针 90° → 逆时针 90° → 还原，循环。
  ///
  /// 首次旋转先自动进全屏（旋转的意义就是铺满物理竖放的那块屏幕）；
  /// 窗口全屏链路失败（如测试环境没有 window_manager 通道）只落日志，
  /// [_toggleFullscreen] 内部会回滚 UI 态，不阻断旋转本身。还原不强制
  /// 退全屏，全屏交给独立的开关管。
  Future<void> _cycleScreenRotation() async {
    if (_miniPlayer || _windowBusy) return;
    if (screenRotationTurns.value % 4 == 0 && !_isFullscreen) {
      await _toggleFullscreen();
    }
    const List<int> cycle = <int>[0, 1, 3];
    final int current = screenRotationTurns.value % 4;
    screenRotationTurns.value = cycle[(cycle.indexOf(current) + 1) % 3];
  }

  /// 旋转生效时进小窗前先还原方向：小窗把主窗口视图搬进独立悬浮窗，
  /// 旋转着进去窗口形态不可预期。
  void _resetScreenRotationIfAny() {
    if (screenRotationTurns.value % 4 != 0) {
      screenRotationTurns.value = 0;
    }
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _player?.setVolume(_muted ? 0 : _volume * 100);
  }

  void _setVolume(double value) {
    setState(() {
      _volume = value;
      _muted = value <= 0.01;
    });
    _player?.setVolume(_volume * 100);
  }

  /// 播放页底部弹层统一容器（选集 / 清晰度 / 倍速共用同款样式）。
  Future<T?> _showPlayerSheet<T>({required WidgetBuilder builder}) {
    // 手机横屏时屏幕又宽又矮，弹层限宽居中，选项才不会被拉成大方块。
    // 判据与 [_isMobilePlatform] 一致用 shortestSide：主流手机横屏宽度
    // 普遍超过 720（844/851/932），按宽度判会把它们全漏掉。
    final Size size = MediaQuery.sizeOf(context);
    final bool phoneLandscape =
        size.width > size.height && size.shortestSide < 600;
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: AppTokens.immersiveSurface,
      isScrollControlled: true,
      constraints: phoneLandscape
          ? const BoxConstraints(maxWidth: _phoneSheetMaxWidth)
          : null,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: builder,
    );
  }

  /// 手机横屏时底部弹层的最大宽度。
  static const double _phoneSheetMaxWidth = 460;

  /// 移动端播放设置：右栏「设置」和长按中间共用同一入口。
  void _showPlayerActions() {
    final (String label, bool done) = _downloadStateOf(_currentEpisodeId);
    showPlayerActionsSheet(
      context,
      autoPlay: _autoPlay,
      onAutoPlayChanged: _setAutoPlay,
      volume: _muted ? 0 : _volume,
      muted: _muted,
      onVolumeChanged: (double value) {
        setState(() {
          _volume = value;
          _muted = value <= 0.01;
        });
        _player?.setVolume(_volume * 100);
      },
      qualityLabel: _currentStream?.definition ?? '',
      onQuality: _showQualitySheet,
      onDanmakuSettings: () => showDanmakuSettings(context),
      downloadLabel: label.isEmpty ? '下载本集' : label,
      downloadDone: done,
      onDownload: done ? null : () => _downloadCurrentEpisode(),
    );
  }

  /// 当前集的 episodeId（boot 时由服务端回填；本地兜底时是本地集 id）。
  String get _currentEpisodeId => _resolvedEpisodeId;

  /// 桌面顶栏下载按钮的状态（每次 build 读一次，避免重复扫描）。
  bool get _downloadDoneNow => _downloadStateOf(_currentEpisodeId).$2;
  String get _downloadLabelNow => _downloadStateOf(_currentEpisodeId).$1;

  /// 当前集的下载状态文案；已下载或已在队列中返回 (label, true)。
  (String, bool) _downloadStateOf(String episodeId) {
    if (episodeId.isEmpty) {
      // 本集还没解析出来（切集瞬间）：按可下载展示，点击会被
      // _downloadCurrentEpisode 拦下；不能标成「已下载」误导用户。
      return ('', false);
    }
    final DownloadSnapshot? snapshot =
        ref.read(downloadStoreProvider).value;
    if (snapshot != null && snapshot.hasEpisode(_seriesId, episodeId)) {
      return ('已下载', true);
    }
    final DownloadManager manager = ref.read(downloadManagerProvider);
    if (manager.isQueuedOrRunning(episodeId)) {
      final double progress = manager.progressOf(episodeId).value;
      return progress > 0
          ? ('下载中 ${(progress * 100).toStringAsFixed(0)}%', true)
          : ('排队下载中', true);
    }
    return ('', false);
  }

  /// 下载当前集（播放设置弹层 / 桌面顶栏入口）。
  void _downloadCurrentEpisode() {
    final String episodeId = _currentEpisodeId;
    if (episodeId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这一集还没准备好，稍后再试')),
      );
      return;
    }
    ref
        .read(downloadManagerProvider)
        .enqueue(
          _activeDrama,
          EpisodeInfo(
            id: episodeId,
            seriesId: _seriesId,
            number: _episode,
            title: '',
            playable: true,
          ),
        );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('已加入下载：第$_episode 集，可在「我的下载」查看进度')),
      );
  }

  Future<void> _showEpisodes() async {
    // 幂等：面板已在「准备中 / 打开中」就直接忽略，避免连点叠出多层弹窗。
    if (_episodesSheetOpen) {
      return;
    }
    _episodesSheetOpen = true;
    try {
      // 季列表可能还没缓存（刚从首页进播放页）：只把 future 交给面板，
      // 面板先开出来、季行等结果到了再补，不让点击表现为「没反应」。
      final Future<List<SeasonInfo>> seasonsFuture = _loadSeasons();
      final _EpisodePick? picked = await _showPlayerSheet<_EpisodePick>(
        builder: (BuildContext context) => _EpisodeSheet(
          episodes: _episodes,
          current: _episode,
          seasonsFuture: seasonsFuture,
          currentSeriesId: _seriesId,
          // 点其他季时按需拉该季分集，面板内先切列表、等用户选集。
          loadEpisodes: (String seriesId) =>
              ref.read(playbackRepositoryProvider).episodes(seriesId),
        ),
      );
      if (picked == null || !mounted) {
        return;
      }
      if (picked.seriesId != _seriesId) {
        // 换季 + 换集一起生效：找到对应季信息后整条重开。
        // 面板能点到其他季，说明季列表早就回来了，这里不会真的等。
        final List<SeasonInfo> seasons = await seasonsFuture;
        if (!mounted) {
          return;
        }
        for (final SeasonInfo season in seasons) {
          if (season.seriesId == picked.seriesId) {
            _switchSeason(season, episode: picked.number);
            break;
          }
        }
        return;
      }
      if (picked.number != _episode) {
        if (_switchingQuality) {
          return;
        }
        _persistProgress(force: true);
        if (_isWindowsPlatform) _disposePreload();
        setState(() => _episode = picked.number);
        _boot();
      }
    } finally {
      _episodesSheetOpen = false;
    }
  }

  /// 取多季列表；播放页可能是从追剧/历史直接进来的，缓存未命中时补拉一次。
  Future<List<SeasonInfo>> _loadSeasons() async {
    final SeriesDetailData? cached =
        ref.read(seriesDetailProvider(widget.drama.id)).value;
    if (cached != null) {
      return cached.isMultiSeason ? cached.seasons : const <SeasonInfo>[];
    }
    try {
      final SeriesDetailData detail =
          await ref.read(seriesDetailProvider(widget.drama.id).future);
      return detail.isMultiSeason ? detail.seasons : const <SeasonInfo>[];
    } catch (_) {
      return const <SeasonInfo>[];
    }
  }

  /// 拉取这一集的弹幕；失败或切集后返回的旧结果直接丢弃。
  Future<void> _loadDanmaku(String episodeId) async {
    final String seriesId = _seriesId;
    _danmakuEpisodeId = episodeId;
    if (mounted) {
      setState(() => _danmakuCues = const <DanmakuCue>[]);
    }
    final List<DanmakuCue> cues =
        await ref.read(playbackRepositoryProvider).danmaku(seriesId, episodeId);
    if (!mounted || _danmakuEpisodeId != episodeId) {
      return;
    }
    setState(() => _danmakuCues = cues);
  }

  /// 弹幕开关：全局记忆，与倍速一样跨剧、跨会话保持。
  void _toggleDanmaku() {
    setState(() => _danmakuOn = !_danmakuOn);
    unawaited(saveDanmakuEnabled(_danmakuOn));
  }

  /// 切季：进度按季独立记账，所以先落盘当前季，再整体替换为新季并开播
  /// [episode]（选集面板里选的那一集，默认第 1 集）。
  void _switchSeason(SeasonInfo season, {int episode = 1}) {
    if (season.seriesId == _seriesId || _switchingQuality) {
      return;
    }
    if (season.episodeCount <= 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('该季暂未开播，敬请期待')),
        );
      return;
    }
    _persistProgress(force: true);
    // 预取 / 预加载的是上一季的地址，不清掉会播错集。
    _clearPrefetch();
    _disposePreload();
    setState(() {
      _activeDrama = dramaForSeason(widget.drama, season);
      _seriesId = season.seriesId;
      _episode = episode;
      _episodeCount = season.episodeCount;
      _episodes = const <EpisodeInfo>[];
    });
    _boot();
  }

  Future<void> _showQualitySheet() async {
    if (_switchingQuality) {
      return;
    }
    final StreamInfo? picked = await _showPlayerSheet<StreamInfo>(
      builder: (BuildContext context) => _QualitySheet(
        streams: _bundle?.streams ?? const <StreamInfo>[],
        currentDefinition: _currentStream?.definition ?? '',
      ),
    );
    if (picked == null || !mounted) {
      return;
    }
    // 同档不切换。
    if (picked.definition == _currentStream?.definition) {
      return;
    }
    await _switchQuality(picked);
  }

  Future<void> _showSpeedSheet() async {
    final double? picked = await _showPlayerSheet<double>(
      builder: (BuildContext context) => _SpeedSheet(current: _rate),
    );
    if (picked == null || picked == _rate) {
      return;
    }
    _applyRate(picked);
  }

  /// 倍速即时生效并记住：状态记在 [_rate]，切集 / 切清晰度后由 _boot 保持，
  /// 同时写入本地偏好，下次进任何一部剧都沿用这个值。
  void _applyRate(double rate) {
    setState(() => _rate = rate);
    _player?.setRate(rate);
    unawaited(rememberPlaybackRate(rate));
  }

  /// 倍速在右侧按钮上的短标签：1.0 显示「倍速」，其余显示如「1.5x」。
  String get _speedLabel => _rate == 1.0 ? '倍速' : '${_compactRate(_rate)}x';

  static String _compactRate(double rate) {
    if (rate == rate.roundToDouble()) {
      return rate.toStringAsFixed(0);
    }
    return '$rate';
  }

  void _togglePlay() {
    // 投屏中点画面 / 按空格：唤出投屏面板，而不是让本地播放器恢复出声。
    if (_cast != null) {
      unawaited(_openCast());
      return;
    }
    _player?.playOrPause();
  }

  /// 桌面键盘快捷键表（↔ 移动端手势的键鼠映射，见类文档）。
  ///
  /// 空格不在表内：由 HardwareKeyboard 处理器兜底（控件点击夺走焦点
  /// 后 CallbackShortcuts 会失效，见 [_handleKeyEvent]）。
  ///
  /// 复用现有手势/按钮的同一批 handler；[Focus] 的 autofocus 只是普通
  /// 焦点节点（非文本输入），不弹软键盘也不抢别处输入框焦点——本页
  /// 范围内没有文本输入，弹层（选集/清晰度/倍速）是独立路由，打开时
  /// 焦点随之切走、快捷键自然暂停生效，关闭后回到本页继续。
  Map<ShortcutActivator, VoidCallback> get _shortcutBindings {
    final Map<ShortcutActivator, VoidCallback> bindings =
        <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyM): _toggleMute,
      const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (_miniPlayer) {
          _toggleMiniPlayer();
        } else if (_isFullscreen) {
          _toggleFullscreen();
        }
      },
    };
    // 控制栏可见时方向键归焦点系统（在控制栏内部走位），不再抢来切集/快进。
    // 桌面键盘保留 master 的快捷键：鼠标用户不靠方向键走焦点。
    if (!_controlsVisible || _isDesktopPlatform) {
      bindings[const SingleActivator(LogicalKeyboardKey.arrowUp)] =
          _playPrevious;
      bindings[const SingleActivator(LogicalKeyboardKey.pageUp)] = _playPrevious;
      bindings[const SingleActivator(LogicalKeyboardKey.arrowDown)] = _playNext;
      bindings[const SingleActivator(LogicalKeyboardKey.pageDown)] = _playNext;
      bindings[const SingleActivator(LogicalKeyboardKey.arrowLeft)] =
          () => _seekBy(-_keyboardSeekStep);
      // 桌面 → 由 [_handleArrowRight] 独占（点按快进 / 长按临时倍速）；
      // 手机 / 电视没有那套桌面硬件处理，快进仍走这里。
      if (!_isDesktopPlatform) {
        bindings[const SingleActivator(LogicalKeyboardKey.arrowRight)] =
            () => _seekBy(_keyboardSeekStep);
      }
    }
    return bindings;
  }

  /// 控制栏显隐时同步焦点：出现就把焦点放到「播放/暂停」，消失就交还页面。
  ///
  /// 遥控器上这是唯一能解释"现在按 OK 会作用到哪"的线索，配合全局焦点描边
  /// 用户才看得见自己站在哪个按钮上。
  // 初始为 false：首帧控制栏就是可见的，用 true 会判定"没变化"从而
  // 一次都不请求焦点，遥控器进来时焦点就停在整页的 Focus 上。
  bool _syncedControlsVisible = false;

  /// 页面级焦点节点（挂在 [CallbackShortcuts] 的 [Focus] 上）。
  ///
  /// 控制层收起后必须把焦点交回它：`_playButtonFocus.unfocus()` 默认用
  /// [UnfocusDisposition.scope]，会连整个 FocusScope 一起弹掉，
  /// CallbackShortcuts 所在的子树随之失焦，方向键 / F / M / Esc 全部失效。
  final FocusNode _pageFocus = FocusNode(debugLabel: 'player.page');

  void _syncControlsFocus() {
    if (_controlsVisible == _syncedControlsVisible) {
      return;
    }
    _syncedControlsVisible = _controlsVisible;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (_controlsVisible && !_controlsLocked) {
        _requestPlayFocus('sync');
      } else {
        _releaseControlsFocus();
      }
    });
  }

  /// 控制层收起 / 锁定时把焦点交还页面。
  ///
  /// 显式落到 [_pageFocus]，控制层里其余子节点（静音 / 选集…）也就一并
  /// 交出来了，不会再留着一个看不见的焦点位置。
  void _releaseControlsFocus() {
    _cancelFocusRetry();
    // 弹层 / 别的路由盖在上面时焦点归它，不去抢。
    if (_route?.isCurrent != true) {
      return;
    }
    _pageFocus.requestFocus();
  }

  /// 补请求焦点还剩几帧（见 [_scheduleFocusRetry]）。
  int _focusRetryFrames = 0;
  bool _focusRetryScheduled = false;

  void _cancelFocusRetry() {
    _focusRetryFrames = 0;
  }

  /// 请求播放键焦点，并在没拿到时用帧回调补两次。
  ///
  /// 控件可能在焦点层完成布局前还没挂到树上（控制栏有淡入/条件构建），
  /// 一次 requestFocus 落空就再也不会有第二次机会。
  ///
  /// 不用 `Future.delayed`：页面销毁 / 控制层收起 / 用户已把焦点移到别处
  /// 时，延时任务既拦不住也清不掉，会变成页面关掉之后仍在跑的 pending
  /// timer，还会把用户自己的选择（或弹层的焦点）抢回来。
  void _requestPlayFocus(String why) {
    if (_route?.isCurrent != true) {
      return; // 弹层 / 别的路由在上面：焦点归它。
    }
    _playButtonFocus.requestFocus();
    debugPrint(
      '[tv-focus] $why hasFocus=${_playButtonFocus.hasFocus} '
      'attached=${_playButtonFocus.context != null} '
      'visible=$_controlsVisible locked=$_controlsLocked',
    );
    _focusRetryFrames = 2;
    _scheduleFocusRetry();
  }

  void _scheduleFocusRetry() {
    if (_focusRetryScheduled) {
      return;
    }
    _focusRetryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusRetryScheduled = false;
      if (!mounted || _focusRetryFrames <= 0) {
        return;
      }
      // 收起 / 锁定 / 弹层：都不再补焦点。
      if (!_controlsVisible || _controlsLocked || _route?.isCurrent != true) {
        _focusRetryFrames = 0;
        return;
      }
      final FocusNode? primary = FocusManager.instance.primaryFocus;
      final bool pageLevel =
          primary == null ||
          primary is FocusScopeNode ||
          identical(primary, _pageFocus) ||
          identical(primary, _playButtonFocus);
      if (!pageLevel) {
        // 用户已经自己选了别的控件：不抢。
        _focusRetryFrames = 0;
        return;
      }
      if (_playButtonFocus.hasFocus) {
        _focusRetryFrames = 0;
        return;
      }
      _focusRetryFrames--;
      _playButtonFocus.requestFocus();
      debugPrint(
        '[tv-focus] retry hasFocus=${_playButtonFocus.hasFocus} '
        'attached=${_playButtonFocus.context != null}',
      );
      _scheduleFocusRetry();
    });
  }

  void _seekToFraction(double fraction) {
    if (_cast != null) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration total = player.state.duration;
    if (total == Duration.zero) {
      return;
    }
    player.seek(total * fraction.clamp(0.0, 1.0));
  }

  /// 长按开始：临时切到 [_activeHoldRate] 倍速，松手恢复用户原倍速。
  /// 左右两侧行为一致（快进/快退交给左右滑动）。
  void _startHoldSpeed() {
    final Player? player = _player;
    if (player == null || _holdSpeedActive) {
      return;
    }
    _holdSpeedActive = true;
    player.setRate(_activeHoldRate);
    if (mounted) {
      setState(() {});
    }
  }

  void _stopHoldSpeed() {
    if (!_holdSpeedActive) {
      return;
    }
    _holdSpeedActive = false;
    _player?.setRate(_rate);
    if (mounted) {
      setState(() {});
    }
  }

  void _onSwipeTick() {
    final Animation<double>? animation = _swipeAnimation;
    if (animation == null || !mounted) {
      return;
    }
    setState(() => _swipeDy = animation.value);
  }

  Future<void> _animateSwipe(
    double target, {
    Duration duration = const Duration(milliseconds: 240),
  }) {
    final Completer<void> done = Completer<void>();
    _swipeController.stop();
    _swipeAnimation = Tween<double>(begin: _swipeDy, end: target).animate(
      CurvedAnimation(parent: _swipeController, curve: Curves.easeOutCubic),
    );
    _swipeController.duration = duration;
    // stop() 会取消 ticker；用 whenCompleteOrCancel 保证 Future 一定落地，
    // 否则快速二次滑动会让上一次 _commitSwipe 永久挂起。
    final TickerFuture ticker = _swipeController.forward(from: 0);
    ticker.whenCompleteOrCancel(() {
      _swipeAnimation = null;
      if (!done.isCompleted) {
        done.complete();
      }
    });
    return done.future;
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (!_isMobilePlatform) {
      return;
    }
    // 作废上一次未完成的提交/回弹，避免旧动画在松手后继续改集号。
    _swipeToken++;
    _swipeController.stop();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (!_isMobilePlatform) {
      return;
    }
    final double height = MediaQuery.sizeOf(context).height;
    final double next = (_swipeDy + details.delta.dy).clamp(-height, height);
    if (next == _swipeDy) {
      return;
    }
    setState(() {
      _swipeDy = next;
      _swipeDirection = next < 0
          ? 1
          : next > 0
          ? -1
          : 0;
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (!_isMobilePlatform) {
      return;
    }
    final double height = MediaQuery.sizeOf(context).height;
    final int direction = swipeCommitDirection(
      dy: _swipeDy,
      velocity: details.velocity.pixelsPerSecond.dy,
      height: height,
    );
    if (direction == 0) {
      final int token = ++_swipeToken;
      unawaited(
        _animateSwipe(0, duration: const Duration(milliseconds: 220)).then((_) {
          if (mounted && token == _swipeToken) {
            setState(() => _swipeDirection = 0);
          }
        }),
      );
      return;
    }
    unawaited(_commitSwipe(direction));
  }

  Future<void> _commitSwipe(int direction) async {
    final int token = ++_swipeToken;
    final double height = MediaQuery.sizeOf(context).height;
    await _animateSwipe(-direction * height);
    if (!mounted || token != _swipeToken) {
      return;
    }
    if (direction > 0) {
      _playNext();
      setState(() {
        _swipeDy = 0;
        _swipeDirection = 0;
      });
      return;
    }
    _playPrevious();
    setState(() {
      _swipeDy = 0;
      _swipeDirection = 0;
    });
  }

  EpisodeInfo? _episodeByNumber(int number) {
    for (final EpisodeInfo item in _episodes) {
      if (item.number == number) {
        return item;
      }
    }
    return null;
  }

  /// 当前集画面 + 弹幕。
  ///
  /// 独立成方法：静止时不要包 Transform——Android mediacodec_embed 的
  /// Video 是原生 PlatformView，放进 Transform 层会导致整块黑屏。
  Widget _buildCurrentVideoLayer(Drama drama) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (_controller == null ||
            (_currentStream == null && (_loading || _error != null)))
          PosterArtwork(drama: drama, variant: PosterVariant.full)
        else
          IgnorePointer(
            child: Center(
              child: Video(
                controller: _controller!,
                controls: NoVideoControls,
                fit: BoxFit.contain,
              ),
            ),
          ),
        // 弹幕层压在画面上、控制层之下；关掉时不构建。
        // 只画在视频画面内：手机竖屏上下黑边、状态栏都不放弹幕。
        if (_danmakuOn && _danmakuCues.isNotEmpty)
          Positioned.fromRect(
            rect: danmakuVideoRect(
              area: MediaQuery.sizeOf(context),
              videoWidth: _videoWidth,
              videoHeight: _videoHeight,
            ),
            child: ValueListenableBuilder<DanmakuSettings>(
              valueListenable: danmakuSettingsNotifier,
              builder:
                  (
                    BuildContext context,
                    DanmakuSettings settings,
                    _,
                  ) {
                    return DanmakuLayer(
                      cues: _danmakuCues,
                      position: _danmakuClock,
                      playing: _danmakuPlaying,
                      travel: settings.travel,
                      fontSize: settings.fontSize,
                      area: settings.area,
                      // 长按临时倍速同样需要让弹幕跟上进度。
                      rate: _holdSpeedActive ? _activeHoldRate : _rate,
                    );
                  },
            ),
          ),
      ],
    );
  }

  /// 预解析相邻一集：只缓存解析结果，不创建第二个播放器。
  ///
  /// Android 真机上第二路 `mediacodec_embed` 会抢占视频输出（有声无画），
  /// 而真正稀缺的是解析额度——缓存 bundle 已足够让切集免二次解析。
  ///
  /// 所有平台都预取：这里既不建播放器也不碰视频输出，不存在双播放器的
  /// Surface 冲突；Windows 之前被 `_isMobilePlatform` 挡掉，导致每次自动
  /// 连播都要现场取址（一次网络往返 + 可能的 1s/3s/6s 重试），换集明显卡顿。
  Future<void> _prefetchNext() async {
    if (!_prefetchEnabled) {
      return;
    }
    final int next = nextPreloadEpisode(_episode, _episodeCount);
    if (next == 0) {
      _clearPrefetch();
      return;
    }
    if (_prefetchedEpisode == next) {
      return;
    }
    if (_prefetching) {
      // 切集很快时把请求排队，等当前预取结束后按新集重跑。
      _prefetchQueued = true;
      return;
    }
    _prefetching = true;
    // 预取期间可能切季：旧季在途的结果不能留给新季（集号相同但不是同一集）。
    final String seriesId = _seriesId;
    try {
      final EpisodeInfo? info = _episodeByNumber(next);
      if (info == null) {
        return;
      }
      final PlaybackBundle bundle = await ref
          .read(playbackRepositoryProvider)
          .resolve(info.id);
      if (!mounted) {
        return;
      }
      if (_episode != next - 1 || seriesId != _seriesId || !_prefetchEnabled) {
        return;
      }
      _prefetchedBundle = bundle;
      _prefetchedEpisode = next;
    } catch (error) {
      // 预解析失败不打扰正片：切集时 _boot 会重新解析。
      debugPrint('[player] 预解析失败 第$next集: $error');
    } finally {
      _prefetching = false;
      if (_prefetchQueued) {
        _prefetchQueued = false;
        unawaited(_prefetchNext());
      }
    }
  }

  void _clearPrefetch() {
    _prefetchedBundle = null;
    _prefetchedEpisode = null;
    _cancelNextHead();
  }

  void _cancelNextHead() {
    final head = _nextHead;
    _nextHead = null;
    unawaited(head?.close());
  }

  void _maybePrefetchAndroidHead(Player player, Duration position) {
    if (defaultTargetPlatform != TargetPlatform.android ||
        _controller == null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        _headPrefetchAttempted ||
        !_autoAdvanceExpected ||
        _loading ||
        _switchingQuality ||
        _cast != null ||
        !player.state.playing ||
        player.state.buffering ||
        _prefetchedEpisode != _episode + 1) {
      return;
    }
    final remaining = player.state.duration - position;
    if (!shouldPrefetchAndroidHead(
      remaining: remaining,
      bufferedAhead: player.state.buffer - position,
    )) {
      return;
    }
    final bundle = _prefetchedBundle;
    if (bundle == null) return;
    final stream = _pickStream(bundle, null);
    final uri = Uri.tryParse(stream.url);
    if (bundle.hasKey ||
        stream.protected ||
        stream.undecodable ||
        stream.hls ||
        stream.dash ||
        uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        (bundle.expiresAt > 0 &&
            bundle.expiresAt * 1000 <
                widget.environment.now().add(remaining + const Duration(seconds: 5))
                    .millisecondsSinceEpoch)) {
      return;
    }
    _headPrefetchAttempted = true;
    final head = EpisodeHeadCache(uri);
    _nextHead = head;
    _probe?.note('player_head_start', <String, Object>{
      'episode': _episode + 1,
      'remaining_ms': remaining.inMilliseconds,
    });
    unawaited(
      head.prepare().then((_) {
        if (mounted && identical(_nextHead, head)) {
          _probe?.note('player_head_prepared', <String, Object>{
            'episode': _episode + 1,
            'ready': head.playableUri != null,
          });
        }
      }),
    );
  }

  /// 临近片尾时预加载下一集：只建第二路播放器、静音暂停在首帧。
  void _maybePreloadNext(Duration position) {
    if (!_seamlessPreloadEnabled) {
      return;
    }
    // macOS 窗口不在前台时无 VSync 帧回调，media_kit_video 的 VideoController
    // 构造会死等 addPostFrameCallback；而 media_kit 的 NativePlayer.lock 是
    // 全局静态锁，后台新建预加载播放器会占死全局锁并拖垮主播放器自动连播。
    if (defaultTargetPlatform == TargetPlatform.macOS &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration total = player.state.duration;
    if (total <= Duration.zero) {
      return;
    }
    final Duration remaining = total - position;
    // 已经有预加载：只在用户明显往回拖（离开片尾窗口）时释放，
    // 片尾那一刻 remaining 归零不能误释放。
    if (_preloadPlayer != null) {
      if (remaining > _preloadLead + const Duration(seconds: 2)) {
        _disposePreload();
      }
      return;
    }
    if (!shouldStartPreload(
      enabled: _seamlessPreloadEnabled,
      alreadyPreloaded: false,
      preloading: _preloading,
      miniPlayer: _miniPlayer,
      switchingQuality: _switchingQuality,
      loading: _loading,
      failedThisEpisode: _preloadFailedEpisode == _episode + 1,
      autoAdvanceExpected: _autoAdvanceExpected,
      remaining: remaining,
      lead: _preloadLead,
      minimum: _preloadMinRemaining,
    )) {
      return;
    }
    unawaited(_preloadNext());
  }

  Future<void> _preloadNext() async {
    final int next = _episode + 1;
    if (_episodeCount > 0 && next > _episodeCount) {
      return;
    }
    final EpisodeInfo? info = _episodeByNumber(next);
    if (info == null) {
      // 没有分集信息时也记录失败，避免每次进度更新都重试。
      _preloadFailedEpisode = next;
      return;
    }
    _preloading = true;
    final int generation = _preloadGeneration;
    bool superseded() => !mounted || generation != _preloadGeneration ||
        !_seamlessPreloadEnabled || _episode != next - 1;
    Player? player;
    PlayerProbe? probe;
    widget.environment.diagnosticSink?.record(
      'player_preload_start',
      <String, Object>{'episode': next},
    );
    try {
      final PlaybackBundle bundle =
          _prefetchedEpisode == next && _prefetchedBundle != null
          ? _prefetchedBundle!
          : await ref.read(playbackRepositoryProvider).resolve(info.id);
      if (superseded()) {
        return;
      }
      if (defaultTargetPlatform == TargetPlatform.macOS &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final StreamInfo chosen = _pickStream(bundle, _currentStream);
      if (chosen.url.isEmpty || (_isWindowsPlatform && bundle.allUndecodable)) {
        _preloadFailedEpisode = next;
        widget.environment.diagnosticSink?.record(
          'player_preload_fail',
          <String, Object>{
            'episode': next,
            'failure': PlayerOpenFailure.noStream,
          },
        );
        return;
      }
      final PlayerBundle created = widget.environment.createPlayer(
        videoOutputConfiguration(VideoOutputMode.texture),
        role: PlayerRole.preload,
        outputMode: VideoOutputMode.texture,
      );
      player = created.player;
      probe = created.probe;
      final VideoController? controller = created.controller;
      if (controller == null) {
        _preloadFailedEpisode = next;
        probe?.note('player_preload_fail', <String, Object>{
          'failure': PlayerOpenFailure.noOutput,
        });
        return;
      }
      await player.setVolume(0);
      await player.setRate(_rate);
      if (bundle.hasKey) {
        await (player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${bundle.contentKeyHex}',
        );
      }
      await (player.platform as dynamic).setProperty(
        'user-agent',
        kCdnUserAgent,
      );
      if (_isWindowsPlatform) {
        await _configureWindowsAudio(player);
        await player.open(Media(chosen.url), play: false);
        // Windows 初始化时也会分配 1×1 纹理。等真实尺寸和片头数据，
        // 避免把尚在等 CDN 的播放器当成缓存命中。
        final deadline = Stopwatch()..start();
        while (!_windowsPreloadReady(controller.rect.value, player.state)) {
          if (superseded()) return;
          if (deadline.elapsed >= _preloadLead) {
            probe?.note('player_preload_timeout', <String, Object>{
              'elapsed_s': deadline.elapsed.inSeconds,
            });
            throw TimeoutException('片头缓冲超时');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } else {
        await player.open(Media(chosen.url));
        await player.setVolume(0);
        await player.pause();
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (superseded()) {
        return;
      }
      _preloadPlayer = player;
      _preloadController = controller;
      _preloadEpisode = next;
      _preloadBundle = bundle;
      _preloadStream = chosen;
      _preloadProbe = probe;
      probe = null;
      player = null; // 所有权交给预加载字段
      _preloadProbe?.note('player_preload_ready', <String, Object>{
        'episode': next,
      });
      if (mounted) {
        setState(() {});
      }
    } catch (error) {
      // 预加载失败不打扰正片：片尾仍走原来的重新 open 路径。
      if (!superseded()) _preloadFailedEpisode = next;
      probe?.note('player_preload_fail', <String, Object>{
        'failure': PlayerOpenFailure.exception,
      });
      debugPrint('[player] 下一集预加载失败: $error');
    } finally {
      if (player != null) {
        try {
          await player.dispose();
        } catch (_) {}
      }
      probe?.release();
      _preloading = false;
    }
  }

  bool get _preloadReady =>
      _preloadPlayer != null &&
      _preloadController != null &&
      shouldPromotePreload(
        hasPreload: true,
        preloadEpisode: _preloadEpisode,
        currentEpisode: _episode,
      );

  void _disposePreload() {
    _preloadGeneration++;
    final Player? player = _preloadPlayer;
    _preloadPlayer = null;
    _preloadController = null;
    _preloadEpisode = null;
    _preloadBundle = null;
    _preloadStream = null;
    _preloadProbe?.release();
    _preloadProbe = null;
    if (player != null) {
      unawaited(_stopAndDisposePreload(player));
    }
  }

  /// 先 await stop 再 dispose：两个命令都异步，直接连发会竞争。
  Future<void> _stopAndDisposePreload(Player player) async {
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }

  /// 把预加载播放器提升为当前集：纹理已经在画首帧，因此没有黑帧。
  void _promotePreload() {
    final Player? nextPlayer = _preloadPlayer;
    final VideoController? nextController = _preloadController;
    final int? nextEpisode = _preloadEpisode;
    final PlaybackBundle? bundle = _preloadBundle;
    final StreamInfo? stream = _preloadStream;
    if (nextPlayer == null || nextController == null || nextEpisode == null) {
      return;
    }
    final EpisodeInfo? info = _episodeByNumber(nextEpisode);
    _autoAdvanceTimeout?.cancel();
    _autoAdvanceTimeout = null;
    _persistProgress(force: true);
    final Player? oldPlayer = _player;
    _cachedOpenErrorSub?.cancel();
    _cachedOpenErrorSub = null;
    final PlayerProbe? promoted = _preloadProbe;
    _preloadProbe = null;
    _preloadPlayer = null;
    _preloadController = null;
    _preloadEpisode = null;
    _preloadBundle = null;
    _preloadStream = null;
    // 旧主播放器的探针随它一起结束，这一路从现在起是新的主播放器。
    _releaseProbe();
    _probe = promoted;
    promoted?.setRole(PlayerRole.main);
    promoted?.note('player_preload_promote', <String, Object>{
      'episode': nextEpisode,
    });
    _lastFrame?.dispose();
    _lastFrame = null;
    _freezeFrame?.dispose();
    _freezeFrame = null;
    setState(() {
      _player = nextPlayer;
      _controller = nextController;
      _episode = nextEpisode;
      _bundle = bundle;
      _currentStream = stream;
      _resolvedEpisodeId = info?.id ?? '';
      _preferredDefinition = stream?.definition ?? _preferredDefinition;
      _loading = false;
      _error = null;
      _errorPosition = null;
      _openedSeriesId = _seriesId;
      _openedEpisode = nextEpisode;
      _autoAdvanceTransition = false;
    });
    _hideControlsNow();
    _listenCompleted(nextPlayer);
    _observeProgress(nextPlayer);
    unawaited(_persistProgress(force: true));
    _listenPlayerLog(nextPlayer);
    nextPlayer.setVolume(_muted ? 0 : _volume * 100);
    nextPlayer.setRate(_rate);
    // Windows 在第零帧暂停开流，交接时 seek 会打断已经准备好的解码管线。
    if (!_isWindowsPlatform) unawaited(nextPlayer.seek(Duration.zero));
    nextPlayer.play();
    if (info != null) {
      unawaited(_loadDanmaku(info.id));
    }
    // 旧播放器已经停在片尾；稍等一帧再释放，避免切纹理时抢音频设备。
    if (oldPlayer != null) {
      Future<void>.delayed(const Duration(milliseconds: 300), () async {
        try {
          await oldPlayer.stop();
        } catch (_) {}
        try {
          await oldPlayer.dispose();
        } catch (_) {}
      });
    }
    unawaited(_prefetchNext());
  }

  /// 单步 seek（桌面 ←/→ 快捷键用）：在当前位置上叠加
  /// [delta]（正 = 快进、负 = 快退），钳制在 [0, duration]；
  /// 时长未知时忽略。
  void _seekBy(Duration delta) {
    if (_cast != null) {
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    final Duration total = player.state.duration;
    if (total == Duration.zero) {
      return;
    }
    Duration target = player.state.position + delta;
    if (target < Duration.zero) {
      target = Duration.zero;
    }
    if (target > total) {
      target = total;
    }
    player.seek(target);
    if (mounted) {
      setState(() {}); // 刷新中央指示器的时间。
    }
  }

  /// 左右滑调进度：整屏宽的位移 = 整集时长的比例换算，松手提交。
  void _startScrub() {
    final Player? player = _player;
    if (player == null || player.state.duration == Duration.zero) {
      return;
    }
    _scrubbing = true;
    _cancelControlsHide();
    _scrubTarget = player.state.position;
    setState(() {});
  }

  void _updateScrub(double dx, double width) {
    final Player? player = _player;
    if (player == null || width <= 0) {
      return;
    }
    final Duration total = player.state.duration;
    if (total == Duration.zero) {
      return;
    }
    Duration next = _scrubTarget + total * (dx / width);
    if (next < Duration.zero) {
      next = Duration.zero;
    }
    if (next > total) {
      next = total;
    }
    _scrubTarget = next;
    setState(() {});
  }

  void _endScrub() {
    if (!_scrubbing) {
      return;
    }
    _scrubbing = false;
    final Player? player = _player;
    if (player != null && player.state.duration > Duration.zero) {
      player.seek(_scrubTarget);
      _persistProgress(force: true);
    }
    // 拖动结束后重新计时，让控制层回到自动隐藏节奏。
    _scheduleControlsHide();
    setState(() {});
  }

  Widget _buildMiniPlayerControls() {
    final Player? player = _player;
    const TextStyle timeStyle = TextStyle(
      color: Colors.white,
      fontSize: 11,
      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    );
    return Stack(
      children: <Widget>[
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.black38,
                    Colors.transparent,
                    Colors.black87,
                  ],
                  stops: <double>[0, 0.5, 1],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 2,
          right: 4,
          child: _GlassSquareButton(
            icon: Icons.open_in_full_rounded,
            tooltip: '返回播放窗口',
            onPressed: _toggleMiniPlayer,
          ),
        ),
        if (player != null && !_loading && _error == null) ...<Widget>[
          Center(
            child: DecoratedBox(
              decoration: const ShapeDecoration(
                color: Colors.black54,
                shape: StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _GlassSquareButton(
                    icon: Icons.replay_10_rounded,
                    tooltip: '后退 10 秒',
                    onPressed: () => _seekBy(const Duration(seconds: -10)),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: _danmakuPlaying,
                    builder: (context, playing, _) => IconButton(
                      tooltip: playing ? '暂停' : '播放',
                      focusNode: _playButtonFocus,
                      icon: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      iconSize: 30,
                      color: Colors.white,
                      onPressed: _togglePlay,
                    ),
                  ),
                  _GlassSquareButton(
                    icon: Icons.forward_10_rounded,
                    tooltip: '前进 10 秒',
                    onPressed: () => _seekBy(const Duration(seconds: 10)),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 10,
            right: 10,
            bottom: 2,
            child: StreamBuilder<Duration>(
              stream: player.stream.duration,
              initialData: player.state.duration,
              builder: (context, snapshot) {
                final Duration total = snapshot.data ?? Duration.zero;
                return ValueListenableBuilder<Duration>(
                  valueListenable: _danmakuClock,
                  builder: (context, position, _) {
                    final double fraction =
                        _miniSeekPreview ??
                        (total.inMilliseconds > 0
                            ? (position.inMilliseconds / total.inMilliseconds)
                                  .clamp(0.0, 1.0)
                            : 0.0);
                    return Row(
                      children: <Widget>[
                        Text(
                          _formatDuration(total * fraction),
                          style: timeStyle,
                        ),
                        Expanded(
                          child: _EscapableSlider(
                            builder: (FocusNode node) => Slider(
                            focusNode: node,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 14,
                            ),
                            activeColor: AppTokens.immersiveAccent,
                            inactiveColor: Colors.white38,
                            thumbColor: Colors.white,
                            value: fraction,
                            semanticFormatterCallback: (value) =>
                                _formatDuration(total * value),
                            onChangeStart: (value) {
                              _cancelControlsHide();
                              setState(() => _miniSeekPreview = value);
                            },
                            onChanged: total > Duration.zero
                                ? (value) =>
                                      setState(() => _miniSeekPreview = value)
                                : null,
                            onChangeEnd: (value) {
                              _seekToFraction(value);
                              setState(() => _miniSeekPreview = null);
                              _scheduleControlsHide();
                            },
                            ),
                          ),
                        ),
                        Text(_formatDuration(total), style: timeStyle),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  /// 收藏 / 分享操作栏（竖屏与横屏全屏共用一份）。
  /// 收藏与详情页 / 追剧页共用同一 store，状态天然联动。
  /// 手机端将高频的倍速 / 选集移到右侧，并隐藏分享；
  /// 移动端右栏收成毛玻璃胶囊工具条（自动隐藏后随控制层一起淡出）。
  Widget _buildActionRail({required bool compact}) {
    final Widget rail = _ActionRail(
      onFavorite: _toggleFavorite,
      onShare: () {
        // 分享面板关闭后重新计时，保证控制层不会被面板挡着时超时隐藏。
        DramaShare.share(context, _activeDrama.title).then((_) {
          if (mounted) {
            _scheduleControlsHide();
          }
        });
      },
      favorited: ref.watch(isFavoriteProvider(_seriesId)),
      compact: compact,
      speedLabel: _speedLabel,
      onSpeed: _showSpeedSheet,
      danmakuOn: _danmakuOn,
      onToggleDanmaku: _toggleDanmaku,
      onDanmakuSettings: () => showDanmakuSettings(context),
      onMore: _showPlayerActions,
    );
    // 竖屏胶囊容器：半透明深底 + 细描边，让按钮组在画面上是一个
    // 悬浮工具条而不是散落的大字按钮；横屏（compact=false）保持原样。
    if (!compact) {
      return rail;
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x8C141418),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: rail,
      ),
    );
  }

  /// 收藏切换：带上当前集与播放进度，收藏列表可显示「看到第 N 集」。
  Future<void> _toggleFavorite() async {
    final Player? player = _player;
    await ref
        .read(favoritesProvider.notifier)
        .toggleFavorite(
          snapshotFromDrama(
            _activeDrama,
            episodeNumber: _episode,
            episodeTitle: _titleForEpisode(_episode),
            progressSeconds: player?.state.position.inSeconds ?? 0,
            durationSeconds: player?.state.duration.inSeconds ?? 0,
          ),
        );
  }

  /// 中央指示器的文案与图标：左右滑动 = 松手跳转，长按 = 临时 2x。
  ({IconData icon, String label, String time}) _seekIndicatorData() {
    final Duration total = _player?.state.duration ?? Duration.zero;
    final Duration shown = _scrubbing
        ? _scrubTarget
        : (_player?.state.position ?? Duration.zero);
    final String time = '${_formatDuration(shown)} / ${_formatDuration(total)}';
    if (_scrubbing) {
      return (
        icon: shown >= (_player?.state.position ?? Duration.zero)
            ? Icons.fast_forward_rounded
            : Icons.fast_rewind_rounded,
        label: '松手跳转',
        time: time,
      );
    }
    return (
      icon: Icons.fast_forward_rounded,
      label: '${_compactRate(_activeHoldRate)}x 播放中',
      time: time,
    );
  }

  /// 取某一集的标题：优先真实分集数据，回退到剧集内置的占位标题。
  String _titleForEpisode(int number) {
    for (final EpisodeInfo item in _episodes) {
      if (item.number == number) {
        return item.title;
      }
    }
    return _activeDrama.episodeTitle(number);
  }

  @override
  Widget build(BuildContext context) {
    _syncControlsFocus();
    final Drama drama = _activeDrama;
    final int nextEpisode = _episodeCount > 0 && _episode >= _episodeCount
        ? 1
        : _episode + 1;
    // 横屏布局跟随窗口形状：全屏按钮（SystemChrome 请求）与物理旋转
    // 任一生效都表现为宽>高。避免部分设备方向请求被系统忽略时，竖屏
    // 锚点把操作栏顶到画面上半部；折叠屏内屏方向与形状不一致时同理。
    final bool isWide = _isWideLayout;
    // 移动端竖屏：底部只留进度 + 全屏，传输按钮交给点按/滑动。
    final bool compactControls = !isWide && _isMobilePlatform;
    final double screenHeight = MediaQuery.sizeOf(context).height;
    // 锁定态：除锁角标外全部手势禁用（识别器直接不注册，最干净）。
    final bool locked = _controlsLocked;
    final bool windowsLocked = _isWindowsPlatform && locked;
    // 移动端（竖屏 / 横屏）上下滑跟手切集；锁定态与小窗不注册。
    final bool swipeToSwitch = _isMobilePlatform && !locked && !_miniPlayer;
    final bool canEnterMiniPlayer =
        _miniPlayerSupported &&
        !_loading &&
        _error == null &&
        _videoWidth > 0 &&
        _videoHeight > 0;
    final Widget? miniPlayerButton = canEnterMiniPlayer
        ? _GlassSquareButton(
            icon: Icons.picture_in_picture_alt_rounded,
            tooltip: '打开小窗',
            onPressed: _toggleMiniPlayer,
          )
        : null;
    // 桌面「旋转画面」：状态本身在全局 notifier（旋转包在 App 根部），
    // 这里只做入口，包 ValueListenableBuilder 让提示文案跟着状态变。
    final Widget? rotateButton = _screenRotationSupported && !_miniPlayer
        ? ValueListenableBuilder<int>(
            valueListenable: screenRotationTurns,
            builder: (BuildContext context, int turns, _) => _GlassSquareButton(
              icon: Icons.screen_rotation_alt_rounded,
              tooltip: screenRotationTooltip(turns),
              onPressed: _cycleScreenRotation,
            ),
          )
        : null;
    // 横屏片源 + 竖屏播放：画面下方会留出黑边，在黑边右侧放一个「全屏」
    // 快捷入口（抖音式）。只对真横屏片源生效；画面本来就竖着铺满时没有
    // 黑边可放，也就没有这个入口。黑边太浅（<40）时不放，避免压到进度条。
    final Rect fullscreenHintVideoRect = danmakuVideoRect(
      area: MediaQuery.sizeOf(context),
      videoWidth: _videoWidth,
      videoHeight: _videoHeight,
    );
    final bool showFullscreenHint =
        compactControls &&
        !locked &&
        _error == null &&
        _videoHeight > 0 &&
        _videoWidth > _videoHeight &&
        screenHeight - fullscreenHintVideoRect.bottom >= 40;
    final Widget? miniPlayerControls = _miniPlayer ? _buildMiniPlayerControls() : null;
    // 连播过渡期间控制层必须完全收起（含小窗的加载/错误兜底）。
    final bool showControls =
        !windowsLocked &&
        !_autoAdvanceTransition &&
        (_controlsVisible || (_miniPlayer && (_loading || _error != null)));
    final bool hideCursor = _desktopFullscreen &&
        _playerRouteCurrent &&
        _playing &&
        !_loading &&
        _error == null &&
        !showControls &&
        !(windowsLocked && _unlockVisible);

    return PopScope(
      canPop: !_backNeedsPortraitExit,
      onPopInvokedWithResult: (bool didPop, Object? result) async {
        if (didPop) {
          // canPop = true 时 pop 先发生再回调：旋转复位必须在 pop 已
          // 发生的分支做，让下面的页面从退场动画第一帧起就是正的。
          _resetScreenRotationIfAny();
          return;
        }
        // 移动端全屏态：先转回竖屏再退出，详情页不再经历横屏帧。
        await _restorePortraitBeforePop();
        // 桌面旋转态：退页前先还原方向（canPop = false 的拦截路径，
        // 复位后手动 pop）。
        _resetScreenRotationIfAny();
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: CallbackShortcuts(
      bindings: _shortcutBindings,
      child: Focus(
        focusNode: _pageFocus,
        skipTraversal: true,
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: AppTokens.playerBackground,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: Scaffold(
            backgroundColor: AppTokens.playerBackground,
            // 手势方案：
            // - 点击按 PointerEvent 来源分流（[_handleScreenTapUp]）：
            //   鼠标维持桌面语义，单击立即切播放；触摸/触控笔复用移动横屏
            //   语义，单击显隐控制栏、双击切播放（桌面触屏同样生效）；
            //   移动端竖屏触摸保留一次点击切播放/暂停；
            //   触摸与合成鼠标按位置和时间窗去重，优先真实触摸。
            // - 锁定后仅通过角标解锁，桌面/移动端点击画面可唤出角标。
            // - 上下滑切集用底层 Listener 直接比对指针位移，绕开手势竞技场，
            //   避免被子级滚动/滑块等识别器抢走；
            // - 长按左/右半屏持续快退/快进，左右滑拖动进度（竞技场里按住不动
            //   → 长press 胜出，先滑动 → drag 胜出，与上/下滑切集天然互斥）。
            body: MouseRegion(
              onHover: _onMouseHover,
              cursor: hideCursor
                  ? SystemMouseCursors.none
                  : _isWindowsPlatform
                  ? SystemMouseCursors.basic
                  : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 点击统一走自建单击/双击序列（[_handleScreenTapUp]）：
                // 不注册 onTap/onDoubleTap，避免 Flutter 默认 300ms 双击
                // 窗口把手速稍慢的双击退化成两次单击。控制层按钮的点击
                // 会被手势竞技场吃掉，不会误触发画面点击。
                onTapUp: locked
                    ? (_) => _showUnlockBadge()
                    : _handleScreenTapUp,
                // 长按画面：仅移动端临时 2x，松手恢复原倍速。
                // 桌面端不挂长按，保持原有鼠标/空格交互不变。
                // 移动端竖屏：长按中间 1/3 弹播放设置，左右两侧仍是临时 2x。
                // 全屏保持原行为（任意位置长按 2x）；桌面不挂长按。
                onLongPressStart: _isMobilePlatform && !locked
                    ? (LongPressStartDetails details) {
                        final double width =
                            MediaQuery.sizeOf(context).width;
                        if (!isWide &&
                            isPlayerSheetZone(
                              details.localPosition.dx,
                              width,
                            )) {
                          _showPlayerActions();
                        } else {
                          _startHoldSpeed();
                        }
                      }
                    : null,
                onLongPressEnd: _isMobilePlatform && !locked
                    ? (_) => _stopHoldSpeed()
                    : null,
                onLongPressCancel: _isMobilePlatform && !locked
                    ? _stopHoldSpeed
                    : null,
                onHorizontalDragStart: locked || _miniPlayer
                    ? null
                    : (_) => _startScrub(),
                onHorizontalDragUpdate: locked || _miniPlayer
                    ? null
                    : (DragUpdateDetails details) {
                        final Size size = MediaQuery.sizeOf(context);
                        _updateScrub(details.delta.dx, size.width);
                      },
                onHorizontalDragEnd: locked || _miniPlayer
                    ? null
                    : (_) => _endScrub(),
                onHorizontalDragCancel: locked || _miniPlayer
                    ? null
                    : _endScrub,
                // 移动端竖屏 / 横屏：上下滑跟手切集（同一阈值与松手判定）。
    // 桌面不注册竖向识别器，仍走下方 Listener 的位移比对，也避免抢走长按。
    onVerticalDragStart: swipeToSwitch ? _onVerticalDragStart : null,
    onVerticalDragUpdate: swipeToSwitch ? _onVerticalDragUpdate : null,
    onVerticalDragEnd: swipeToSwitch ? _onVerticalDragEnd : null,
    onVerticalDragCancel: !swipeToSwitch
                    ? null
                    : () {
                        _swipeToken++;
                        unawaited(_animateSwipe(0));
                      },
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  // 桌面滚轮上下切集（与触摸上/下滑同语义：下滚 = 下一集）。
                  onPointerSignal: _handleWheelSignal,
                  onPointerDown: (PointerDownEvent event) {
                    _pointerStart = event.position;
                    _activePointers.add(event.pointer);
                    if (_isDirectPointerKind(event.kind)) {
                      _recordDirectInput(event.position);
                    }
                    // 按住任意控件（含控制栏按钮）期间先停表，
                    // 松手后再恢复自动隐藏计时；锁定态则唤出解锁角标。
                    if (_controlsLocked) {
                      _showUnlockBadge();
                    } else {
                      _scheduleControlsHide();
                    }
                  },
                  onPointerUp: (PointerUpEvent event) {
                    _activePointers.remove(event.pointer);
                    if (_controlsLocked) {
                      _scheduleUnlockHide();
                    } else {
                      _scheduleControlsHide();
                    }
                    final Offset? start = _pointerStart;
                    _pointerStart = null;
                    if (_controlsLocked) {
                      return; // 锁定态禁用滑动切集。
                    }
                    if (_miniPlayer || _isMobilePlatform) {
                      return; // 移动端竖向切集交给跟手动画
                    }
                    if (start == null) {
                      return;
                    }
                    final Offset delta = event.position - start;
                    // 垂直滑动：上滑 = 下一集，下滑 = 上一集（与主流短剧一致）。
                    if (delta.dy.abs() >= 90 &&
                        delta.dy.abs() > delta.dx.abs() * 1.5) {
                      if (delta.dy < 0) {
                        _playNext();
                      } else {
                        _playPrevious();
                      }
                    }
                  },
                  onPointerCancel: (PointerCancelEvent event) {
                    _activePointers.remove(event.pointer);
                    _pointerStart = null;
                    if (_controlsLocked) {
                      _scheduleUnlockHide();
                    } else {
                      _scheduleControlsHide();
                    }
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      // 当前集画面 + 弹幕：整体跟手上移/下移。
                      // 注意：vo=mediacodec_embed 下 Video 是原生 PlatformView，
                      // 会吞掉其覆盖范围内的全部触摸（导致点按切换控制层、上滑/下滑、
                      // 选集面板点击全部失效），因此必须包一层 IgnorePointer，
                      // 把所有手势交还给上层的 Flutter 手势层。
                      // 只要已经开过流就保留视频层：否则一次失败的启动会把
                      // 正在播放的画面换成封面，表现为"有声音、没画面还在报错"。
                      // 静止态完全保持改动前的树：Video/弹幕直接作为 Stack
                      // 子节点。Android mediacodec_embed 的 Video 是原生
                      // PlatformView，放进 Positioned/Transform/嵌套 Stack
                      // 都会导致整块黑屏。只有拖动位移非 0 时才切到嵌套层。
                      // 移动端横屏只让过渡封面滑动、当前画面不动：横屏画面
                      // 占满全屏，整体平移时 mediacodec_embed 的黑块会先于
                      // 封面露出来，表现成「一碰就黑」。
                      if (_swipeDy == 0 || _isMobilePlatform) ...<Widget>[
                        // 下一集预加载画面：先藏在当前画面后面，纹理持续
                        // 出帧；切集时把它提升为主画面，直接换 key 显示。
                        if (_preloadController != null && !_isMobilePlatform)
                          IgnorePointer(
                            child: Center(
                              child: Video(
                                key: ValueKey<VideoController>(
                                  _preloadController!,
                                ),
                                controller: _preloadController!,
                                controls: NoVideoControls,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        // 黑底隔断：两集画幅不同时，当前集的上下黑边不会
                        // 露出下一集的首帧。
                        if (_preloadController != null && !_isMobilePlatform)
                          const Positioned.fill(
                            child: ColoredBox(
                              color: AppTokens.playerBackground,
                            ),
                          ),
                        if (_controller == null ||
                            (_currentStream == null &&
                                (_loading || _error != null)))
                          PosterArtwork(
                            drama: drama,
                            variant: PosterVariant.full,
                          )
                        else
                          IgnorePointer(
                            child: Center(
                              child: Video(
                                key: ValueKey<VideoController>(_controller!),
                                controller: _controller!,
                                controls: NoVideoControls,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        if (_danmakuOn && _danmakuCues.isNotEmpty)
                          Positioned.fromRect(
                            rect: danmakuVideoRect(
                              area: MediaQuery.sizeOf(context),
                              videoWidth: _videoWidth,
                              videoHeight: _videoHeight,
                            ),
                            child: ValueListenableBuilder<DanmakuSettings>(
                              valueListenable: danmakuSettingsNotifier,
                              builder:
                                  (
                                    BuildContext context,
                                    DanmakuSettings settings,
                                    _,
                                  ) {
                                    return DanmakuLayer(
                                      cues: _danmakuCues,
                                      position: _danmakuClock,
                                      playing: _danmakuPlaying,
                                      travel: settings.travel,
                                      fontSize: settings.fontSize,
                                      area: settings.area,
                                      // 长按临时倍速同样需要让弹幕跟上进度。
                                      rate: _holdSpeedActive
                                          ? _activeHoldRate
                                          : _rate,
                                    );
                                  },
                            ),
                          ),
                      ] else
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(0, _swipeDy),
                            child: _buildCurrentVideoLayer(drama),
                          ),
                        ),
                      // 上滑（下一集）不再挂第二路 Video：Android 的
                      // mediacodec_embed 抢占视频输出会导致有声无画。
                      // 过渡期间用封面，松手后由 _boot 走缓存重开。
                      if (_swipeDirection > 0 && !_miniPlayer)
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(0, screenHeight + _swipeDy),
                            child: PosterArtwork(
                              drama: _activeDrama,
                              variant: PosterVariant.full,
                            ),
                          ),
                        ),
                      // 下滑（上一集）同样用封面从顶部进入。
                      if (_swipeDirection < 0 && !_miniPlayer)
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(0, -screenHeight + _swipeDy),
                            child: PosterArtwork(
                              drama: _activeDrama,
                              variant: PosterVariant.full,
                            ),
                          ),
                        ),
                      if (_miniPlayer)
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (_) => _miniPlayerChannel.invokeMethod<void>('drag'),
                          ),
                        ),
                      // 桌面自动连播：重新 open 期间先盖住最后一帧，避免黑屏。
                      // 手机竖屏的连播走整页上滑动画，不叠这层。
                      if (_freezeFrame != null && !_isMobilePlatform)
                        Positioned.fill(
                          child: ColoredBox(
                            color: AppTokens.playerBackground,
                            child: RawImage(
                              image: _freezeFrame,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      // 连播过渡期间不显示加载圈：片尾到下一集起播之间只该
                      // 保留画面，不该出现"正在加载一集"的观感。
                      if (_loading && !_autoAdvanceTransition)
                        const _CenteredStatus(loading: true),
                      if (_error != null)
                        _CenteredStatus(message: _error!, onRetry: _boot),
                      AnimatedOpacity(
                        key: const Key('player-controls'),
                        opacity: showControls ? 1 : 0,
                        // 过渡期不走淡出：旧标题/进度条一帧都不该露出来。
                        duration: _autoAdvanceTransition || windowsLocked
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        child: IgnorePointer(
                          ignoring: !showControls,
                          child: miniPlayerControls ?? DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: <Color>[
                                  Color(0xB3000000),
                                  Color(0x1F000000),
                                  Color(0xE6000000),
                                ],
                                stops: <double>[0, 0.38, 1],
                              ),
                            ),
                            // 用 top/bottom 对齐而不是 Column+Spacer：
                            // Spacer 会铺满中间区域并吞掉点击，导致下层手势层收不到事件。
                            child: SafeArea(
                              child: Stack(
                                children: <Widget>[
                                  Align(
                                    alignment: Alignment.topCenter,
                                    child: _PlayerTopBar(
                                      drama: drama,
                                      episodeNumber: _episode,
                                      qualityLabel:
                                          _currentStream?.definition ?? '',
                                      sleepTimer: _sleepTimer.state,
                                      onSleepTimer: _showSleepTimerSheet,
                                      showMobileActions: compactControls,
                                      speedLabel: _speedLabel,
                                      onSpeed: _showSpeedSheet,
                                      isFullscreen: _fullscreenIndicator,
                                      onToggleFullscreen: _toggleFullscreen,
                                      onCast: castEntryAvailable()
                                          ? _openCast
                                          : null,
                                      casting: _cast?.isCasting ?? false,
                                      // 移动端顶栏不放下载（收进播放设置弹层）。
                                      onDownload:
                                          (compactControls ||
                                              _currentEpisodeId.isEmpty)
                                          ? null
                                          : () => _downloadCurrentEpisode(),
                                      downloadDone: _downloadDoneNow,
                                      downloadTooltip: _downloadLabelNow.isEmpty
                                          ? '下载本集'
                                          : _downloadLabelNow,
                                    ),
                                  ),
                                  // 播放锁与 Windows 缓存开关放在顶栏下方。
                                  if (_lockAvailable)
                                    Align(
                                      alignment: Alignment.topLeft,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          left: 8,
                                          top: 52,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _GlassSquareButton(
                                              icon: Icons.lock_open_rounded,
                                              tooltip: '锁定控制层',
                                              onPressed: _toggleLock,
                                            ),
                                            if (_isWindowsPlatform)
                                              IconButton(
                                                tooltip: windowsPreloadEnabled
                                                    ? '关闭下一集预缓存'
                                                    : '开启下一集预缓存',
                                                isSelected: windowsPreloadEnabled,
                                                icon: const Icon(Icons.cloud_off_outlined),
                                                selectedIcon: const Icon(Icons.cloud_download_outlined),
                                                color: Colors.white,
                                                onPressed: _toggleWindowsPreload,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        if (_player != null)
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              16,
                                              0,
                                              16,
                                              2,
                                            ),
                                            child: _PlaybackProgress(
                                              // 预加载期间总时长可能已经发出，切集时重读新播放器状态。
                                              key: ObjectKey(_player),
                                              player: _player!,
                                              onTogglePlay: _togglePlay,
                                              playFocusNode: _playButtonFocus,
                                              onSeek: _seekToFraction,
                                              onPrevious: _playPrevious,
                                              onNext: _playNext,
                                              muted: _muted,
                                              volume: _volume,
                                              onToggleMute: _toggleMute,
                                              onVolumeChanged: (double value) {
                                                if (_muted) {
                                                  _toggleMute();
                                                }
                                                _setVolume(value);
                                              },
                                              // 桌面音量条聚焦时 → 仍归长按
                                              // 判定管（issue #88）；电视保留
                                              // Slider 内建调值。
                                              onArrowRightHold: _isDesktopPlatform
                                                  ? _handleArrowRight
                                                  : null,
                                              speedLabel: _speedLabel,
                                              onSpeed: _showSpeedSheet,
                                              onShowQuality: _showQualitySheet,
                                              onOpenEpisodes: _showEpisodes,
                                              rotateButton: rotateButton,
                                              miniPlayerButton: miniPlayerButton,
                                              isFullscreen:
                                                  _fullscreenIndicator,
                                              onToggleFullscreen:
                                                  _toggleFullscreen,
                                              // 手机端才收进右侧操作栏；
                                              // Windows 始终保持原桌面布局。
                                              compact: compactControls,
                                              // 竖屏选集条用的集号与总集数。
                                              episodeNumber: _episode,
                                              episodeTotal: _episodeCount > 0
                                                  ? _episodeCount
                                                  : drama.episodes,
                                            ),
                                          )
                                        else
                                          // Player 未就绪（纯 UI 环境）：右侧
                                          // 按钮组不依赖播放器实例，照常可用；
                                          // 只隐藏播放/切集/音量这些需要实例的。
                                          Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              12,
                                              0,
                                              8,
                                              0,
                                            ),
                                            child: Row(
                                              children: <Widget>[
                                                const Spacer(),
                                                if (!compactControls) ...<
                                                  Widget
                                                >[
                                                  _RailTextAction(
                                                    label: _speedLabel,
                                                    onTap: _showSpeedSheet,
                                                  ),
                                                  _GlassSquareButton(
                                                    icon: Icons
                                                        .high_quality_rounded,
                                                    tooltip: '清晰度',
                                                    onPressed:
                                                        _showQualitySheet,
                                                  ),
                                                  _GlassSquareButton(
                                                    icon: Icons.list_rounded,
                                                    tooltip: '选集',
                                                    onPressed: _showEpisodes,
                                                  ),
                                                ],
                                                // 移动端竖屏：全屏与倍速在顶栏，
                                                // Player 未就绪时底部不再兜底。
                                                if (!compactControls)
                                                  _GlassSquareButton(
                                                    icon: _fullscreenIndicator
                                                        ? Icons
                                                              .fullscreen_exit_rounded
                                                        : Icons
                                                              .fullscreen_rounded,
                                                    tooltip:
                                                        _fullscreenIndicator
                                                        ? '退出全屏'
                                                        : '全屏',
                                                    onPressed:
                                                        _toggleFullscreen,
                                                  ),
                                              ],
                                            ),
                                          ),
                                        // 桌面端保留原「下一集」面板；移动端
                                        // 竖屏已改成上下滑切集，不再展示。
                                        if (!isWide && !_isMobilePlatform) ...<
                                          Widget
                                        >[
                                          const SizedBox(height: 10),
                                          _NextEpisodePanel(
                                            drama: drama,
                                            nextEpisode: nextEpisode,
                                            episodeTitle: _titleForEpisode(
                                              nextEpisode,
                                            ),
                                            autoPlay: _autoPlay,
                                            enabled:
                                                _episodeCount == 0 ||
                                                _episode < _episodeCount,
                                            onToggleAutoPlay: () =>
                                                _setAutoPlay(!_autoPlay),
                                            onOpenNext: _playNext,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 竖屏播放横屏片源：黑边里的「全屏」快捷入口，水平居中。
                      // 刻意放在控制层外面——它不随控制层自动隐藏，
                      // 否则画面一暗用户就没机会发现这个入口。
                      if (showFullscreenHint)
                        Positioned(
                          top: fullscreenHintVideoRect.bottom + 4,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: _PortraitFullscreenHint(
                              key: const Key('portrait-fullscreen-hint'),
                              onPressed: _toggleFullscreen,
                            ),
                          ),
                        ),
                      // 移动端暂停反馈：中心半透明灰白播放图标（抖音式）。
                      IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: shouldShowPausedIndicator(
                                mobile: _isMobilePlatform,
                                hasPlayer: _player != null,
                                playing: _playing,
                                // 连播过渡不算暂停，别闪一下中央播放图标。
                                loading: _loading || _autoAdvanceTransition,
                                hasError: _error != null,
                              )
                              ? 1
                              : 0,
                          duration: const Duration(milliseconds: 160),
                          child: const Center(
                            child: Icon(
                              Icons.play_arrow_rounded,
                              size: 64,
                              color: Color(0x9EFFFFFF),
                              shadows: <Shadow>[
                                Shadow(
                                  color: Color(0x59000000),
                                  blurRadius: 10,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // 长按 2x 提示贴顶部居中（不挡画面）；
                      // 左右滑调进度仍用中央指示器。
                      // 时间接位置流实时刷新：桌面长按动辄几十秒，
                      // 用 build 时的快照会一直停在长按起点（issue #88）。
                      if (_holdSpeedActive)
                        Align(
                          alignment: Alignment.topCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 104),
                            child: StreamBuilder<Duration>(
                              stream: _player?.stream.position,
                              initialData: _player?.state.position,
                              builder: (BuildContext context, _) =>
                                  _SeekIndicator(data: _seekIndicatorData()),
                            ),
                          ),
                        ),
                      // 锁定角标独立于遮罩，桌面端与移动端统一随用户活动显示，
                      // 按 5 秒超时自动隐藏；与控制层无关地放在最上层，保证
                      // 锁定态唯一可点目标。
                      if (locked && _unlockVisible)
                        Align(
                          alignment: Alignment.topLeft,
                          child: SafeArea(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 8, top: 52),
                              child: _GlassSquareButton(
                                icon: Icons.lock_rounded,
                                tooltip: '解除锁定',
                                onPressed: _toggleLock,
                              ),
                            ),
                          ),
                        ),
                      if (_scrubbing)
                        Center(
                          child: _SeekIndicator(data: _seekIndicatorData()),
                        ),
                      // 操作栏：竖屏右侧垂直居中（手机端只放倍速 / 选集 /
                      // 收藏，不再贴着进度条，避免下方控制行拥挤）；
                      // 横屏（全屏 / 物理旋转）同样右侧垂直居中。
                      if (_controlsVisible && !_miniPlayer && !windowsLocked)
                        isWide
                            ? Positioned(
                                right: 10,
                                top: 0,
                                bottom: 0,
                                child: Center(
                                  child: _buildActionRail(compact: false),
                                ),
                              )
                            : Positioned(
                                right: 12,
                                top: 0,
                                bottom: 0,
                                child: Center(
                                  // 桌面端即使窗口偏窄也保持原操作栏
                                  // （收藏 / 分享），不换成手机版布局。
                                  child: _buildActionRail(
                                    compact: compactControls,
                                  ),
                                ),
                              ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}

/// 长按快进/快退、左右滑调进度时的中央指示胶囊。
class _SeekIndicator extends StatelessWidget {
  const _SeekIndicator({required this.data});

  final ({IconData icon, String label, String time}) data;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(data.icon, size: 20, color: Colors.white),
          const SizedBox(width: 8),
          Text(
            data.label,
            style: const TextStyle(
              fontSize: 14,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            data.time,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

class _CenteredStatus extends StatelessWidget {
  const _CenteredStatus({this.loading = false, this.message, this.onRetry});

  final bool loading;
  final String? message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: loading
          ? const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  message ?? '',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Colors.white.withValues(alpha: 0.86),
                  ),
                ),
                const SizedBox(height: 14),
                Material(
                  color: AppTokens.immersiveAccent,
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    onTap: onRetry,
                    borderRadius: BorderRadius.circular(9),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      child: Text(
                        '重试',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _PlayerTopBar extends StatelessWidget {
  const _PlayerTopBar({
    required this.drama,
    required this.episodeNumber,
    required this.qualityLabel,
    required this.sleepTimer,
    required this.onSleepTimer,
    this.showMobileActions = false,
    this.speedLabel = '',
    this.onSpeed,
    this.isFullscreen = false,
    this.onToggleFullscreen,
    this.onCast,
    this.casting = false,
    this.onDownload,
    this.downloadDone = false,
    this.downloadTooltip = '下载本集',
  });

  final Drama drama;
  final int episodeNumber;

  /// 当前流清晰度（如 1080P）；空串表示未就绪，副标题只显示集数。
  final String qualityLabel;

  /// 定时关闭的状态与入口：各布局都放在顶栏右侧，随状态切换倒计时。
  final ValueListenable<SleepTimerState?> sleepTimer;
  final VoidCallback onSleepTimer;

  /// 移动端竖屏：标题右侧放倍速 pill 与全屏按钮（全屏从底部控制行上移）。
  final bool showMobileActions;
  final String speedLabel;
  final VoidCallback? onSpeed;
  final bool isFullscreen;
  final VoidCallback? onToggleFullscreen;

  /// 投屏入口；null 表示当前平台不展示（例如 iOS 未开启实验性开关）。
  final VoidCallback? onCast;
  final bool casting;

  /// 下载入口：null 不展示（移动端收进播放设置弹层）；[downloadDone] 置灰。
  final VoidCallback? onDownload;
  final bool downloadDone;
  final String downloadTooltip;

  @override
  Widget build(BuildContext context) {
    final String subtitle = qualityLabel.isEmpty
        ? '第$episodeNumber集'
        : '第$episodeNumber集 · $qualityLabel';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 6, 0),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: '返回',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              size: 20,
              color: Colors.white,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  drama.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.94),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    color: Colors.white.withValues(alpha: 0.60),
                  ),
                ),
              ],
            ),
          ),
          if (onCast != null)
            _GlassSquareButton(
              icon: casting
                  ? Icons.cast_connected_rounded
                  : Icons.cast_rounded,
              tooltip: casting ? '正在投屏' : '投屏',
              onPressed: onCast!,
            ),
          // 桌面端顶栏放下载按钮（移动端顶栏挤，下载收进播放设置弹层）。
          if (onDownload != null)
            _GlassSquareButton(
              icon: downloadDone
                  ? Icons.download_done_rounded
                  : Icons.download_rounded,
              tooltip: downloadTooltip,
              onPressed: downloadDone ? null : onDownload,
            ),
          // macOS 窗口置顶在原生标题栏图钉（WindowPinManager），顶栏不放入口。
          // 定时关闭：竖屏与宽屏布局都放在顶栏右侧，标题是 Expanded 不会挤溢出。
          SleepTimerEntry(timer: sleepTimer, onTap: onSleepTimer),
          if (showMobileActions) ...<Widget>[
            _RailTextAction(label: speedLabel, onTap: onSpeed ?? () {}),
            _GlassSquareButton(
              icon: isFullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              tooltip: isFullscreen ? '退出全屏' : '全屏',
              onPressed: onToggleFullscreen ?? () {},
            ),
          ],
        ],
      ),
    );
  }
}

class _GlassSquareButton extends StatelessWidget {
  const _GlassSquareButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;

  /// 为 null 时按钮置灰不可点（如「已下载」状态下的下载按钮）。
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 20, color: Colors.white.withValues(alpha: 0.86)),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    );
  }
}

/// 移动端暂停反馈：有播放器、未播放、未加载、无错误时显示中心播放图标。
@visibleForTesting
bool shouldShowPausedIndicator({
  required bool mobile,
  required bool hasPlayer,
  required bool playing,
  required bool loading,
  required bool hasError,
}) {
  return mobile && hasPlayer && !playing && !loading && !hasError;
}

/// 长按中间 1/3 打开播放设置；两侧仍走临时 2x。
@visibleForTesting
bool isPlayerSheetZone(double x, double width) {
  if (width <= 0) {
    return false;
  }
  return x >= width / 3 && x <= width * 2 / 3;
}

const double _swipeCommitFraction = 0.28;
const double _swipeCommitVelocity = 800;

/// 相邻集预解析开关（只缓存解析结果，不建第二个播放器）。
const bool _kEnablePrefetch = true;

const Duration _nextEpisodeLead = Duration(seconds: 30);

@visibleForTesting
bool shouldPrefetchAndroidHead({
  required Duration remaining,
  required Duration bufferedAhead,
}) =>
    remaining <= _nextEpisodeLead &&
    remaining >= const Duration(seconds: 2) &&
    bufferedAhead >= const Duration(seconds: 2);

/// 下一集预解析目标；最后一集或不合法输入返回 0。
@visibleForTesting
int nextPreloadEpisode(int current, int count) {
  if (count <= 0 || current < 1 || current >= count) {
    return 0;
  }
  return current + 1;
}

/// 片尾暂停是否要压住控制层（不弹标题与进度条）。
///
/// 只有「确实会连播」且「暂停来自片尾」时才压；最后一集、关自动播放、
/// 定时「播完本集」都要正常唤出控制层。
@visibleForTesting
bool shouldSuppressPauseControls({
  required bool autoPlay,
  required bool sleepTimerStopsAtEpisodeEnd,
  required bool lastEpisode,
  required bool episodeEnded,
}) {
  return episodeEnded &&
      autoPlay &&
      !sleepTimerStopsAtEpisodeEnd &&
      !lastEpisode;
}

/// 是否应该开始预加载下一集。
@visibleForTesting
bool shouldStartPreload({
  required bool enabled,
  required bool alreadyPreloaded,
  required bool preloading,
  required bool miniPlayer,
  required bool switchingQuality,
  required bool loading,
  required bool failedThisEpisode,
  required bool autoAdvanceExpected,
  required Duration remaining,
  Duration lead = const Duration(seconds: 8),
  Duration minimum = const Duration(seconds: 1),
}) {
  if (!enabled ||
      alreadyPreloaded ||
      preloading ||
      miniPlayer ||
      switchingQuality ||
      loading ||
      failedThisEpisode ||
      !autoAdvanceExpected) {
    return false;
  }
  return remaining <= lead && remaining >= minimum;
}

/// 预加载播放器是否可以提升为当前集。
@visibleForTesting
bool shouldPromotePreload({
  required bool hasPreload,
  required int? preloadEpisode,
  required int currentEpisode,
}) {
  return hasPreload && preloadEpisode == currentEpisode + 1;
}

/// Windows 的备用播放器停在开头，至少缓存两秒（超短片缓存到片尾）。
bool _windowsPreloadReady(Rect? texture, PlayerState state) {
  if (texture == null || texture.width <= 1 || texture.height <= 1 ||
      state.duration <= Duration.zero) {
    return false;
  }
  const lead = Duration(seconds: 2);
  final target = state.duration < lead ? state.duration : lead;
  return state.buffer >= target;
}

/// 上下滑松手方向：1 = 下一集，-1 = 上一集，0 = 回弹。
@visibleForTesting
int swipeCommitDirection({
  required double dy,
  required double velocity,
  required double height,
}) {
  if (height <= 0) {
    return 0;
  }
  final double threshold = height * _swipeCommitFraction;
  if (dy < 0 && (dy.abs() >= threshold || velocity <= -_swipeCommitVelocity)) {
    return 1;
  }
  if (dy > 0 && (dy.abs() >= threshold || velocity >= _swipeCommitVelocity)) {
    return -1;
  }
  return 0;
}

String _formatDuration(Duration value) {
  final int totalSeconds = value.inSeconds;
  final int minutes = (totalSeconds ~/ 60) % 60;
  final int seconds = totalSeconds % 60;
  final int hours = totalSeconds ~/ 3600;
  final String mm = minutes.toString().padLeft(2, '0');
  final String ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// 底部控制区（参考桌面播放器惯例）：
/// 上行——当前时间、全宽细进度条、总时长两端对齐；
/// 下行——上一集 / 播放暂停 / 下一集 / 静音 + 内联音量条靠左，
/// 倍速 / 清晰度 / 选集 / 全屏靠右。
class _PlaybackProgress extends StatelessWidget {
  const _PlaybackProgress({
    super.key,
    required this.player,
    required this.onTogglePlay,
    this.playFocusNode,
    required this.onSeek,
    required this.onPrevious,
    required this.onNext,
    required this.muted,
    required this.volume,
    required this.onToggleMute,
    required this.onVolumeChanged,
    this.onArrowRightHold,
    required this.speedLabel,
    required this.onSpeed,
    required this.onShowQuality,
    required this.onOpenEpisodes,
    this.rotateButton,
    this.miniPlayerButton,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    this.compact = false,
    this.episodeNumber = 1,
    this.episodeTotal = 0,
  });

  final Player player;
  final VoidCallback onTogglePlay;

  /// 宽屏/电视控制栏里那个播放键的焦点节点（遥控器进入时落在这里）。
  final FocusNode? playFocusNode;
  final ValueChanged<double> onSeek;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final bool muted;
  final double volume;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onVolumeChanged;

  /// 桌面：音量条聚焦时长按 → 的点按/长按判定（[_PlayerScreenState
  /// ._handleArrowRight]）。传 null（电视端）保持 Slider 内建 ←/→ 调值。
  final bool Function(KeyEvent event)? onArrowRightHold;
  final String speedLabel;
  final VoidCallback onSpeed;
  final VoidCallback onShowQuality;
  final VoidCallback onOpenEpisodes;

  /// 桌面「旋转画面」入口；null 不展示（移动端 / 小窗）。
  final Widget? rotateButton;
  final Widget? miniPlayerButton;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final bool compact;

  /// 竖屏底部选集条要显示的当前集与总集数（0 = 未知）。
  final int episodeNumber;
  final int episodeTotal;
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        StreamBuilder<Duration>(
          stream: player.stream.position,
          initialData: player.state.position,
          builder: (BuildContext context, AsyncSnapshot<Duration> posSnap) {
            return StreamBuilder<Duration>(
              stream: player.stream.duration,
              initialData: player.state.duration,
              builder: (BuildContext context, AsyncSnapshot<Duration> durSnap) {
                final Duration position = posSnap.data ?? Duration.zero;
                final Duration total = durSnap.data ?? Duration.zero;
                final double fraction = total.inMilliseconds > 0
                    ? (position.inMilliseconds / total.inMilliseconds).clamp(
                        0.0,
                        1.0,
                      )
                    : 0.0;
                return Column(
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          _formatDuration(position),
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.2,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                        Expanded(
                          child: Semantics(
                            label: '播放进度 ${(fraction * 100).round()}%',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: _ProgressBar(
                                value: fraction,
                                onSeek: onSeek,
                              ),
                            ),
                          ),
                        ),
                        Text(
                          _formatDuration(total),
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.2,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    // 移动端竖屏：进度条下方一行选集入口，点开选集面板。
                    // 侧栏的选集已移除，这里是竖屏唯一的选集入口，所以只有
                    // 「确定只有一集」（电影 / 单集）才不展示；分集没拉到
                    // （总数为 0）仍要留着，否则用户会没有入口。
                    if (compact && episodeTotal != 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 6),
                        child: _CompactEpisodeBar(
                          episodeNumber: episodeNumber,
                          total: episodeTotal,
                          onTap: onOpenEpisodes,
                        ),
                      ),
                    Row(
                      children: <Widget>[
                        // 移动端竖屏：点画面暂停、上下滑切集；全屏与倍速
                        // 已上移到顶栏，底部只留时间与进度条。
                        if (!compact) ...<Widget>[
                          _GlassSquareButton(
                            icon: Icons.skip_previous_rounded,
                            tooltip: '上一集',
                            onPressed: onPrevious,
                          ),
                          StreamBuilder<bool>(
                            stream: player.stream.playing,
                            initialData: player.state.playing,
                            builder:
                                (
                                  BuildContext context,
                                  AsyncSnapshot<bool> snapshot,
                                ) {
                                  final bool playing =
                                      snapshot.data ?? false;
                                  return Semantics(
                                    button: true,
                                    label: playing ? '暂停' : '播放',
                                    child: IconButton(
                                      tooltip: playing ? '暂停' : '播放',
                                      focusNode: playFocusNode,
                                      onPressed: onTogglePlay,
                                      icon: Icon(
                                        playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        size: 26,
                                        color: Colors.white,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 34,
                                            height: 34,
                                          ),
                                    ),
                                  );
                                },
                          ),
                          _GlassSquareButton(
                            icon: Icons.skip_next_rounded,
                            tooltip: '下一集',
                            onPressed: onNext,
                          ),
                          const SizedBox(width: 6),
                          _GlassSquareButton(
                            icon: muted
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                            tooltip: muted ? '取消静音' : '静音',
                            onPressed: onToggleMute,
                          ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: SizedBox(
                                width: 90,
                                child: SliderTheme(
                                  data: SliderThemeData(
                                    trackHeight: 3,
                                    overlayShape: SliderComponentShape.noOverlay,
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 5,
                                    ),
                                    activeTrackColor: AppTokens.immersiveAccent,
                                    inactiveTrackColor: Colors.white.withValues(
                                      alpha: 0.24,
                                    ),
                                    thumbColor: Colors.white,
                                  ),
                                  child: _EscapableSlider(
                                    // 音量条聚焦时长按 → 也归临时倍速管，
                                    // 不再被 Slider 抢成持续调高音量（issue #88）。
                                    onArrowRight: onArrowRightHold,
                                    builder: (FocusNode node) => Slider(
                                      focusNode: node,
                                      value: (muted ? 0.0 : volume).clamp(
                                        0.0,
                                        1.0,
                                      ),
                                      onChanged: onVolumeChanged,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _RailTextAction(
                            label: speedLabel,
                            onTap: onSpeed,
                          ),
                          _GlassSquareButton(
                            icon: Icons.high_quality_rounded,
                            tooltip: '清晰度',
                            onPressed: onShowQuality,
                          ),
                          _GlassSquareButton(
                            icon: Icons.list_rounded,
                            tooltip: '选集',
                            onPressed: onOpenEpisodes,
                          ),
                          ?rotateButton,
                          ?miniPlayerButton,
                          _GlassSquareButton(
                            icon: isFullscreen
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            tooltip: isFullscreen ? '退出全屏' : '全屏',
                            onPressed: onToggleFullscreen,
                          ),
                        ],
                      ],
                    ),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }
}

/// 竖屏播放横屏片源时，画面下方黑边右侧的「全屏」入口。
/// 常驻显示（不进控制层），点一下进横屏全屏，和顶栏的全屏按钮同一个动作。
class _PortraitFullscreenHint extends StatelessWidget {
  const _PortraitFullscreenHint({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '全屏播放',
      child: Material(
        color: const Color(0x73000000),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x1FFFFFFF)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.fullscreen_rounded,
                  size: 16,
                  color: Color(0xE6FFFFFF),
                ),
                SizedBox(width: 4),
                Text(
                  '全屏',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Color(0xE6FFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 移动端竖屏、进度条下方的选集入口。
/// 一行深色胶囊：列表图标 +「选集」+ 当前集 / 总集数 + 上箭头，
/// 点开的是和右侧操作栏同一个选集面板。
class _CompactEpisodeBar extends StatelessWidget {
  const _CompactEpisodeBar({
    required this.episodeNumber,
    required this.total,
    required this.onTap,
  });

  final int episodeNumber;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final String count = total > 0 ? '共 $total 集' : '';
    final String subtitle = count.isEmpty
        ? '第 $episodeNumber 集'
        : '第 $episodeNumber 集 · $count';
    return Semantics(
      button: true,
      label: '选集，当前$subtitle',
      child: Material(
        color: const Color(0x8C141418),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x1FFFFFFF)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.video_library_outlined,
                  size: 17,
                  color: Color(0xFFE8E8EC),
                ),
                const SizedBox(width: 8),
                const Text(
                  '选集',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      color: Color(0xB3FFFFFF),
                    ),
                  ),
                ),
                const Icon(
                  Icons.keyboard_arrow_up_rounded,
                  size: 20,
                  color: Color(0xB3FFFFFF),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部控制行的文字按钮（倍速「1.5x」等）。
class _RailTextAction extends StatelessWidget {
  const _RailTextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Text(
            label,
            textScaler: MediaQuery.textScalerOf(context).clamp(
              maxScaleFactor: 1.3,
            ),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.90),
            ),
          ),
        ),
      ),
    );
  }
}

/// 主播放进度条：拖动中只本地预览位置，松手才提交一次 seek。
///
/// issue #142：旧实现把每个拖动事件都变成一次 seek，快速拖动时
/// 每秒几十上百个 seek 连发砸向播放器，画面卡顿甚至整进程崩溃。
/// 与小窗进度条、全屏滑动调进度同一语义：预览只改显示，松手落点才 seek。
class _ProgressBar extends StatefulWidget {
  const _ProgressBar({required this.value, required this.onSeek});

  final double value;
  final ValueChanged<double> onSeek;

  @override
  State<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends State<_ProgressBar> {
  /// 拖动中的预览分数；非拖动时为 null，显示播放器真实位置。
  double? _dragPreview;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 22,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double width = constraints.maxWidth;
          final double playedWidth = width * (_dragPreview ?? widget.value);

          double? fractionAt(Offset localPosition) {
            if (width <= 0) {
              return null;
            }
            return (localPosition.dx / width).clamp(0.0, 1.0);
          }

          return GestureDetector(
            key: const Key('player-progress-bar'),
            behavior: HitTestBehavior.opaque,
            // 单击：抬起时 seek 一次；拖动获胜后 tap 不再触发，
            // 故一次拖动全程只在松手时发一次 seek。
            onTapUp: (TapUpDetails details) {
              final double? fraction = fractionAt(details.localPosition);
              if (fraction != null) {
                widget.onSeek(fraction);
              }
            },
            onHorizontalDragStart: (DragStartDetails details) {
              setState(() => _dragPreview = fractionAt(details.localPosition));
            },
            onHorizontalDragUpdate: (DragUpdateDetails details) {
              setState(() => _dragPreview = fractionAt(details.localPosition));
            },
            onHorizontalDragEnd: (DragEndDetails details) {
              final double? preview = _dragPreview;
              setState(() => _dragPreview = null);
              if (preview != null) {
                widget.onSeek(preview);
              }
            },
            onHorizontalDragCancel: () {
              setState(() => _dragPreview = null);
            },
            child: Stack(
              alignment: Alignment.centerLeft,
              children: <Widget>[
                Container(
                  height: 2,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
                Container(
                  width: playedWidth,
                  height: 2,
                  decoration: BoxDecoration(
                    color: AppTokens.immersiveAccent,
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
                Positioned(
                  left: (playedWidth - 4).clamp(0, width),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTokens.immersiveAccent,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.85),
                        width: 1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ActionRail extends StatelessWidget {
  const _ActionRail({
    required this.onFavorite,
    required this.onShare,
    required this.speedLabel,
    required this.onSpeed,
    required this.danmakuOn,
    required this.onToggleDanmaku,
    required this.onDanmakuSettings,
    required this.onMore,
    this.favorited = false,
    this.compact = false,
  });

  final VoidCallback onFavorite;
  final VoidCallback onShare;
  final String speedLabel;
  final VoidCallback onSpeed;
  final bool danmakuOn;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onDanmakuSettings;

  /// 移动端右栏的「播放设置」入口：稳定打开清晰度/弹幕设置/自动播放/音量。
  final VoidCallback onMore;
  final bool favorited;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (compact) ...<Widget>[
          // 倍速已上移顶栏；选集改由底部选集条承担（带集数信息、更靠拇指），
          // 胶囊只保留弹幕 / 设置 / 收藏。
          _RailAction(
            icon: danmakuOn
                ? Icons.subtitles_rounded
                : Icons.subtitles_off_rounded,
            label: danmakuOn ? '弹幕开' : '弹幕关',
            onTap: onToggleDanmaku,
          ),
          const SizedBox(height: 10),
          _RailAction(
            icon: Icons.tune_rounded,
            label: '设置',
            tooltip: '播放设置',
            onTap: onMore,
          ),
          const SizedBox(height: 18),
          _RailAction(
            icon: favorited ? Icons.star_rounded : Icons.star_border_rounded,
            label: favorited ? '已收藏' : '收藏',
            onTap: onFavorite,
            iconColor: favorited ? const Color(0xFFFFC94D) : null,
          ),
        ] else ...<Widget>[
          _RailAction(
            icon: danmakuOn
                ? Icons.subtitles_rounded
                : Icons.subtitles_off_rounded,
            label: danmakuOn ? '弹幕开' : '弹幕关',
            onTap: onToggleDanmaku,
          ),
          const SizedBox(height: 10),
          // 开关旁边紧邻设置入口：桌面端开浮动面板。
          _RailAction(
            icon: Icons.tune_rounded,
            label: '弹幕设置',
            onTap: onDanmakuSettings,
          ),
          const SizedBox(height: 18),
          _RailAction(
            icon: favorited ? Icons.star_rounded : Icons.star_border_rounded,
            label: favorited ? '已收藏' : '收藏',
            onTap: onFavorite,
            iconColor: favorited ? const Color(0xFFFFC94D) : null,
          ),
          const SizedBox(height: 20),
          _RailAction(
            icon: Icons.forward_rounded,
            label: '分享',
            onTap: onShare,
          ),
        ],
      ],
    );
  }
}

class _RailAction extends StatelessWidget {
  const _RailAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// 覆盖图标颜色（如收藏选中态的金色）；不传用默认白色。
  final Color? iconColor;

  /// 可选 tooltip；右栏「播放设置」用它给测试和辅助功能一个稳定入口。
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final Widget action = Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 26,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: 27,
              color: iconColor ?? Colors.white.withValues(alpha: 0.94),
              shadows: <Shadow>[
                Shadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 8,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.86),
                shadows: <Shadow>[
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (tooltip == null) {
      return action;
    }
    return Tooltip(message: tooltip!, child: action);
  }
}

class _NextEpisodePanel extends StatelessWidget {
  const _NextEpisodePanel({
    required this.drama,
    required this.nextEpisode,
    required this.episodeTitle,
    required this.autoPlay,
    required this.enabled,
    required this.onToggleAutoPlay,
    required this.onOpenNext,
  });

  final Drama drama;
  final int nextEpisode;

  /// 当前集标题；用于在「下一集」卡片里展示剧集名。
  final String episodeTitle;
  final bool autoPlay;

  /// 已是最后一集时禁用跳转。
  final bool enabled;
  final VoidCallback onToggleAutoPlay;
  final VoidCallback onOpenNext;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 12),
      decoration: const BoxDecoration(
        color: Color(0xFF101014),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: Color(0x14FFFFFF), width: 0.8)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Text(
                  '下一集',
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const Spacer(),
                Text(
                  '自动播放',
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    color: Colors.white.withValues(alpha: 0.52),
                  ),
                ),
                const SizedBox(width: 7),
                _AutoPlaySwitch(value: autoPlay, onToggle: onToggleAutoPlay),
              ],
            ),
            const SizedBox(height: 11),
            Opacity(
              opacity: enabled ? 1 : 0.45,
              child: InkWell(
                onTap: enabled ? onOpenNext : null,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: SizedBox(
                          width: 56,
                          height: 72,
                          child: PosterArtwork(
                            drama: drama,
                            variant: PosterVariant.thumb,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '第$nextEpisode集',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                height: 1.25,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              episodeTitle.isNotEmpty
                                  ? episodeTitle
                                  : drama.episodeTitle(nextEpisode),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.3,
                                color: Colors.white.withValues(alpha: 0.58),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.play_circle_outline_rounded,
                        size: 26,
                        color: Colors.white.withValues(alpha: 0.74),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AutoPlaySwitch extends StatelessWidget {
  const _AutoPlaySwitch({required this.value, required this.onToggle});

  final bool value;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: value,
      label: '自动播放',
      child: GestureDetector(
        onTap: onToggle,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 36,
          height: 21,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value
                ? AppTokens.immersiveAccent
                : Colors.white.withValues(alpha: 0.20),
            borderRadius: BorderRadius.circular(11),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 17,
              height: 17,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 选集面板：季 chips + 分集网格。
///
/// 点季只切换"当前要选哪一季的分集列表"，不立即换播放画面；
/// 选中某一集后才把「季 + 集」一起交给播放页，避免误点季就跳走。
class _EpisodeSheet extends StatefulWidget {
  const _EpisodeSheet({
    required this.episodes,
    required this.current,
    required this.seasonsFuture,
    required this.currentSeriesId,
    required this.loadEpisodes,
  });

  /// 当前播放季的分集（首屏直接复用，不重复请求）；为空表示还没拉回来。
  final List<EpisodeInfo> episodes;
  final int current;

  /// 多季剧的季列表（可能还在请求中）；不足两季时不显示季行。
  final Future<List<SeasonInfo>> seasonsFuture;
  final String currentSeriesId;

  /// 按季拉分集；点其他季时按需调用。
  final Future<List<EpisodeInfo>> Function(String seriesId) loadEpisodes;

  @override
  State<_EpisodeSheet> createState() => _EpisodeSheetState();
}

class _EpisodeSheetState extends State<_EpisodeSheet> {
  late String _seriesId = widget.currentSeriesId;
  late List<EpisodeInfo> _episodes = widget.episodes;
  List<SeasonInfo> _seasons = const <SeasonInfo>[];
  bool _loading = false;
  String? _error;

  /// 季切换请求序号：连点多个季时只认最后一次的结果。
  int _seasonToken = 0;

  /// 分集网格滚动控制器：打开面板时定位到当前集所在行。
  final ScrollController _gridController = ScrollController();

  /// 是否需要在下一次布局后把网格滚到当前集（首次打开 / 换季拉回数据）。
  bool _scrollToCurrentPending = false;

  @override
  void initState() {
    super.initState();
    // 面板先开、数据后补：季列表在请求中，或刚进播放页分集还没回来，
    // 都先让面板立即可见，不让用户觉得点了没反应。
    unawaited(_loadSeasons());
    if (widget.episodes.isEmpty) {
      _loading = true; // initState 里直接赋值即可，无需 setState
      unawaited(_fetchEpisodes(_seriesId));
    }
    _scrollToCurrentPending = true;
  }

  @override
  void dispose() {
    _gridController.dispose();
    super.dispose();
  }

  Future<void> _loadSeasons() async {
    final List<SeasonInfo> seasons = await widget.seasonsFuture;
    if (!mounted) {
      return;
    }
    setState(() => _seasons = seasons);
  }

  Future<void> _selectSeason(SeasonInfo season) async {
    if (season.seriesId == _seriesId) {
      return;
    }
    final bool empty = season.episodeCount <= 0;
    setState(() {
      _seriesId = season.seriesId;
      _episodes = const <EpisodeInfo>[];
      _error = empty ? '该季暂未开播，敬请期待' : null;
      _loading = !empty;
    });
    if (empty) {
      return;
    }
    await _fetchEpisodes(season.seriesId);
  }

  /// 拉某一季的分集：点季切换与「面板先开后补首屏」共用，只认最后一次请求。
  Future<void> _fetchEpisodes(String seriesId) async {
    final int token = ++_seasonToken;
    try {
      final List<EpisodeInfo> list = await widget.loadEpisodes(seriesId);
      if (!mounted || token != _seasonToken) {
        return;
      }
      setState(() {
        _episodes = list;
        _loading = false;
        _error = list.isEmpty ? '该季暂未开播，敬请期待' : null;
        // 数据到位后布局会变，下一帧再定位当前集。
        _scrollToCurrentPending = true;
      });
    } on ApiException catch (error) {
      if (!mounted || token != _seasonToken) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error.userMessage;
      });
    }
  }

  /// 当前集号在分集列表里的下标；找不到（未开播等）返回 0，回落到列表顶部。
  int _indexOfNumber(int number) {
    for (int i = 0; i < _episodes.length; i++) {
      if (_episodes[i].number == number) {
        return i;
      }
    }
    return 0;
  }

  /// 把网格滚到当前集所在行并尽量居中；面板刚开时视口还没量好， clamp 兜底。
  void _scrollToCurrent(BuildContext gridContext, int row) {
    if (!_gridController.hasClients || row < 0) {
      return;
    }
    final RenderBox? grid = gridContext.findRenderObject() as RenderBox?;
    final double? width = grid?.size.width;
    if (width == null || width <= 0) {
      return;
    }
    final int columns = width >= 560 ? 10 : (width >= 380 ? 7 : 5);
    final double cellWidth = (width - 32 - (columns - 1) * 7) / columns;
    final double cellHeight = cellWidth / 1.6;
    final double rowPitch = cellHeight + 7;
    final double viewport = _gridController.position.viewportDimension;
    final double target = row * rowPitch - (viewport - cellHeight) / 2;
    _gridController.jumpTo(
      target.clamp(0.0, _gridController.position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    final bool sameSeason = _seriesId == widget.currentSeriesId;
    final String subtitle = _loading
        ? '加载中'
        : _episodes.isEmpty
        ? '暂无分集'
        : '共${_episodes.length}集';
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            PlayerSheetHeader(title: '选集', subtitle: subtitle),
            if (_seasons.length > 1)
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  itemCount: _seasons.length,
                  separatorBuilder: (BuildContext _, int _) =>
                      const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int index) {
                    final SeasonInfo season = _seasons[index];
                    final bool selected = season.seriesId == _seriesId;
                    return Material(
                      color: selected
                          ? AppTokens.immersiveAccent
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        // 只切换列表，不换播放画面；选集后再一起切。
                        onTap: () => _selectSeason(season),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Center(
                            child: Text(
                              season.index > 0
                                  ? '第${season.index}季'
                                  : season.title,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.1,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.78),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Flexible(child: _buildBody(context, sameSeason)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool sameSeason) {
    if (_loading) {
      return _hint('正在加载分集…');
    }
    if (_error != null) {
      return _hint(_error!);
    }
    if (_episodes.isEmpty) {
      return _hint('分集还在加载，请稍候…');
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        // 格子尺寸随弹层宽度收紧：桌面宽弹层 10 列、
        // 中等 7 列、手机 5 列，避免百集面板被巨格撑爆。
        final double width = box.maxWidth;
        final int columns = width >= 560 ? 10 : (width >= 380 ? 7 : 5);
        // 当前集所在行：打开面板时把网格滚过去，省得百集剧翻半天。
        final int currentRow = sameSeason && widget.current > 0
            ? _indexOfNumber(widget.current) ~/ columns
            : -1;
        if (_scrollToCurrentPending) {
          _scrollToCurrentPending = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _scrollToCurrent(context, currentRow);
          });
        }
        return GridView.builder(
          controller: _gridController,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 7,
            crossAxisSpacing: 7,
            childAspectRatio: 1.6,
          ),
          itemCount: _episodes.length,
          itemBuilder: (BuildContext context, int index) {
            final EpisodeInfo episode = _episodes[index];
            final bool selected =
                sameSeason && episode.number == widget.current;
            // 服务端禁止播放的分集不可选，避免点了才失败。
            final bool enabled = episode.playable;
            return Material(
              color: !enabled
                  ? Colors.white.withValues(alpha: 0.04)
                  : selected
                  ? AppTokens.immersiveAccent
                  : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(7),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled
                    ? () => Navigator.of(context).pop(
                        _EpisodePick(
                          seriesId: _seriesId,
                          number: episode.number,
                        ),
                      )
                    : null,
                child: Center(
                  child: Text(
                    '${episode.number}',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: !enabled
                          ? Colors.white.withValues(alpha: 0.30)
                          : selected
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.78),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _hint(String message) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
      child: Text(
        message,
        style: TextStyle(
          fontSize: 12.5,
          color: Colors.white.withValues(alpha: 0.52),
        ),
      ),
    );
  }
}

/// 清晰度面板：列出当前分集的全部候选流，当前档高亮。
/// 点选后 pop 回 [StreamInfo]，由播放页执行切档。
class _QualitySheet extends StatelessWidget {
  const _QualitySheet({required this.streams, required this.currentDefinition});

  final List<StreamInfo> streams;
  final String currentDefinition;

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    // 高分辨率在前，便于从高往低选。
    final List<StreamInfo> ordered = <StreamInfo>[...streams]
      ..sort((StreamInfo a, StreamInfo b) => b.height.compareTo(a.height));
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            PlayerSheetHeader(
              title: '清晰度',
              subtitle: ordered.isEmpty ? '解析中' : '共${ordered.length}档',
            ),
            Flexible(
              child: ordered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                      child: Text(
                        '播放地址还在解析，请稍候…',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.white.withValues(alpha: 0.52),
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                      itemCount: ordered.length,
                      itemBuilder: (BuildContext context, int index) {
                        final StreamInfo stream = ordered[index];
                        final bool selected =
                            stream.definition == currentDefinition;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: selected
                                ? AppTokens.immersiveAccent
                                : Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => Navigator.of(context).pop(stream),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        stream.label,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          height: 1.2,
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: selected
                                              ? Colors.white
                                              : Colors.white.withValues(
                                                  alpha: 0.78,
                                                ),
                                        ),
                                      ),
                                    ),
                                    if (selected) ...<Widget>[
                                      const SizedBox(width: 8),
                                      const Icon(
                                        Icons.check_rounded,
                                        size: 18,
                                        color: Colors.white,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 倍速面板：点选后 pop 回速率值，播放页 setRate 即时生效。
class _SpeedSheet extends StatelessWidget {
  const _SpeedSheet({required this.current});

  final double current;

  static const List<double> _rates = kPlaybackRateOptions;

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const PlayerSheetHeader(title: '倍速播放', subtitle: '立即生效'),
            Flexible(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                shrinkWrap: true,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.4,
                ),
                itemCount: _rates.length,
                itemBuilder: (BuildContext context, int index) {
                  final double rate = _rates[index];
                  final bool selected = rate == current;
                  return Material(
                    color: selected
                        ? AppTokens.immersiveAccent
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(rate),
                      child: Center(
                        child: Text(
                          '${rate}x',
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.1,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: selected
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 选集弹层的返回值：seriesId 与集号。换季时 seriesId 变化、集号回到 1。
class _EpisodePick {
  const _EpisodePick({required this.seriesId, required this.number});

  final String seriesId;
  final int number;
}


/// 让横向 Slider 不再"抓住"遥控器焦点。
///
/// Slider 自己响应 ←/→ 调值是对的，但焦点落在它上面之后 ↑/↓ 也被吞掉，
/// 遥控器就再也移不出去。这里给 Slider 挂一个自带 [FocusNode.onKeyEvent]
/// 的节点：事件先到我们手里，把 ↑/↓ 翻译成方向焦点移动；桌面上的 →
/// 可经 [onArrowRight] 转交页面做点按/长按判定，其余照旧交给 Slider
/// （← 调值、OK 无操作）。
class _EscapableSlider extends StatefulWidget {
  const _EscapableSlider({
    required this.builder,
    this.onArrowRight,
  });

  final Widget Function(FocusNode focusNode) builder;

  /// 桌面：→ 键先于 Slider 内建行为处理（返回 true 表示已消费）。
  ///
  /// 焦点链先于页面级 HardwareKeyboard 处理器分发（FocusManager 在绑定
  /// 初始化时就注册了全局处理器，注册顺序在前），Slider 内建方向键行为
  /// 会把按住 → 抢成持续调值，页面处理器根本收不到，所以必须在焦点
  /// 节点这一层拦下转交（issue #88）。
  final bool Function(KeyEvent event)? onArrowRight;

  @override
  State<_EscapableSlider> createState() => _EscapableSliderState();
}

class _EscapableSliderState extends State<_EscapableSlider> {
  late final FocusNode _node = FocusNode(
    debugLabel: 'player.slider',
    onKeyEvent: _onKey,
  );

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // → 在 KeyDown/KeyRepeat/KeyUp 三种事件上都要拦：交给页面的
    // 点按/长按二义判定（[_PlayerScreenState._handleArrowRight]）。
    if (widget.onArrowRight != null &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      return widget.onArrowRight!(event)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    final TraversalDirection? direction = key == LogicalKeyboardKey.arrowUp
        ? TraversalDirection.up
        : key == LogicalKeyboardKey.arrowDown
        ? TraversalDirection.down
        : null;
    if (direction == null) {
      return KeyEventResult.ignored;
    }
    Actions.invoke(context, DirectionalFocusIntent(direction));
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_node);
}
