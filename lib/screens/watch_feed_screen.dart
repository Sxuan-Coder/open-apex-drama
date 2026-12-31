import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:foldable/foldable.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_state/feed_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../app_state/route_observer.dart';
import '../data/mock_data.dart';
import '../data/recommend_rotation.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../player/feed_stage_layout.dart';
import '../player/player_environment.dart';
import '../player/video_output.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/duo_layout.dart';
import '../widgets/watch_feed_page.dart';
import 'player_screen.dart';

/// 「看剧」Tab：全屏竖向推荐流，当前剧自动播放，下一部提前预加载。
///
/// 封面只作为加载/解析失败时的兜底；正常情况直接播放第一集。
/// 「看全集」直接进入播放页，不经过作品详情页。
class WatchFeedScreen extends ConsumerStatefulWidget {
  const WatchFeedScreen({
    super.key,
    this.active = true,
    this.environment = PlayerEnvironment.live,
  });

  /// 当前 Tab 是否在前台。IndexedStack 会同时构建所有 Tab，
  /// 只有 active 时才解析/播放，避免启动即消耗解析额度。
  final bool active;

  /// 播放器依赖：时钟与播放器工厂（与播放页共用），widget 测试注入假实现。
  final PlayerEnvironment environment;

  @override
  ConsumerState<WatchFeedScreen> createState() => _WatchFeedScreenState();
}

class _FeedMedia {
  _FeedMedia({
    required this.dramaId,
    required this.player,
    required this.controller,
    required this.bundle,
    required this.stream,
    required this.episodeCount,
    this.probe,
  });

  final String dramaId;
  final Player player;

  /// 没有原生视频输出时为 null（见 [PlayerEnvironment.createPlayer]）。
  final VideoController? controller;
  final PlaybackBundle bundle;
  final StreamInfo stream;
  final int episodeCount;

  /// 这一路播放器的诊断探针（未启用诊断时为 null），随播放器释放。
  final PlayerProbe? probe;

  /// 首帧渲染完成前，页面继续盖封面，避免黑屏。
  bool ready = false;

  /// 是否已被切页作废。异步加载（取流 / open / 等首帧）每一步之后都要
  /// 复查它：一旦为 true 就不能再 open、不能再起播，否则过期的那一路
  /// 会在别的剧页面上自己出声。
  bool cancelled = false;

  /// 只标记作废并掐声音，不负责 dispose。
  ///
  /// 释放必须由创建它的一方（[_ensureCurrent] / [_preloadNext]）在退出时做，
  /// 否则同一路会被两处 dispose：open 还没结束时被释放，mpv 实例反而不回收，
  /// 翻几集之后就会明显变卡。
  void cancel() {
    cancelled = true;
    try {
      unawaited(player.pause());
    } catch (_) {}
  }

  Future<void>? _disposal;

  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    cancelled = true;
    probe?.release();
    try {
      await player.setVolume(0);
    } catch (_) {}
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }
}

class _WatchFeedScreenState extends ConsumerState<WatchFeedScreen>
    with RouteAware, WidgetsBindingObserver {
  static const HomeFeedKey _feedKey = HomeFeedKey('推荐');

  static const TextStyle _headerTitleStyle = TextStyle(
    fontSize: 18,
    height: 1.2,
    fontWeight: FontWeight.w800,
    color: Colors.white,
  );

  final PageController _controller = PageController();
  List<Drama> _feed = mockDramas;
  String _cursor = '';
  bool _hasMore = false;
  bool _initialized = false;
  bool _loadingMore = false;
  _FeedMedia? _current;
  _FeedMedia? _next;
  int _index = 0;
  int _loadToken = 0;
  bool _loading = false;
  bool _muted = false;
  bool _listeningDesktopAudio = false;
  bool _scheduledCurrent = false;
  bool _autoplayAllowed = false;
  int? _preloadingToken;
  Future<void> _audioCommands = Future<void>.value();

  /// 全屏播放页压在本页之上。`active` 只反映底部 Tab：播放页是盖在同一个
  /// Tab 上的路由，此时 `didUpdateWidget` 不会触发，信息流不会自己停。
  bool _playerOpen = false;

  /// 每一页「看全集」按钮的焦点节点。翻页后把焦点落回当前这一页，
  /// 遥控器的「确定」才会作用在正在播的这部剧上，而不是列表里第一部。
  final Map<int, FocusNode> _actionNodes = <int, FocusNode>{};

  /// 正在异步打开（open + 等首帧）的那一路媒体。切页时立刻释放它：
  /// 打开是异步的，不主动作废的话，等它回来时已经不在这一页了，
  /// 却还会把声音放出来——这就是"上一部切走了还在响"的根因。
  _FeedMedia? _pending;

  /// 应用是否在前台。退到后台后所有「起播」都要被挡掉：
  /// [didChangeAppLifecycleState] 只能暂停当下那一路，开流是异步的——
  /// 回包时再 `play()` 一样会在后台出声。
  bool _appResumed = true;

  /// 离开前台的那一刻，信息流是否「本意就在出声」。
  ///
  /// 只恢复被系统暂停的那一路：用户手动暂停、定时关闭、以及本来就没在播
  /// 的状态，回前台时都不能自己响起来。开流在途（还没就绪）按「本意要播」
  /// 算——它会在就绪后走 [_playCurrent] 的可见性复查。
  bool _resumeOnForeground = false;

  bool get _feedWantsAudio {
    if (_sleepTimerStopped || !_autoplayAllowed) {
      return false;
    }
    final _FeedMedia? media = _current;
    if (media == null) {
      return _loading;
    }
    return !media.ready || media.player.state.playing;
  }

  /// 定时关闭退出播放页后，信息流保持安静，直到用户明确要播放。
  ///
  /// 退页当下 `_playerOpen` 还是 true，[didPopNext] 不会自己恢复；但播放页
  /// 返回后 AppShell 只要重建（例如焦点输入模式切换），[build] 里的
  /// [_scheduleEnsureCurrent] 就会看到 `_current == null` 而重新开流。
  /// 用户点画面 / 翻页 / 换一批 / 重新进入本 Tab 时解除。
  bool _sleepTimerStopped = false;

  /// 信息流此刻是否允许出声：Tab 在前台、应用在前台，且没有全屏播放页盖着。
  bool get _canPlay =>
      _appResumed && widget.active && !_playerOpen && !_covered;

  /// 是否有别的路由（播放页/详情页…）盖在信息流上面。
  ///
  /// 必须记下来：只看 `widget.active`（底部 Tab 是否选中）是不够的——播放页
  /// 是压在同一个 Tab 上的路由，`active` 仍为 true，于是 `_scheduleEnsureCurrent`
  /// 会在我们释放播放器后立刻再建一路，结果是**两个 mpv 实例同时活着**：
  /// 线程表里 mpv/worker、mpv/demux、av:hevc:df*、AudioTrack 全部成对出现，
  /// CPU 直接翻倍。
  bool _covered = false;

  // 切页时先收回旧播放器的声音，再让当前页出声。
  Future<void> _queueAudio(Future<void> Function() command) {
    return _audioCommands = _audioCommands.then((_) => command()).catchError(
      (Object error, StackTrace stack) {
        _logFeedFailure(PlayerOpenFailure.exception);
      },
    );
  }

  Future<void> _retire(_FeedMedia? media) =>
      media == null ? Future<void>.value() : _queueAudio(media.dispose);

  bool _ownsAudio(_FeedMedia media) =>
      mounted &&
      _canPlay &&
      _autoplayAllowed &&
      identical(_current, media) &&
      media.ready &&
      _currentDrama()?.id == media.dramaId;

  Future<void> _playCurrent(_FeedMedia media) => _queueAudio(() async {
    if (!_ownsAudio(media)) return;
    await media.player.setVolume(_effectivePlayerVolume);
    if (_ownsAudio(media)) {
      await media.player.play();
    }
  });

  Future<void> _pause(_FeedMedia? media) async {
    await _queueAudio(() async {
      if (media == null) return;
      await media.player.setVolume(0);
      await media.player.pause();
    });
  }

  /// 首屏只有一页时静默补一页；置位后不再自动追加，交给滑到底触发。
  bool _prefetchedExtraPage = false;

  /// 解析失败的剧不再每帧重试，避免降级数据刷爆接口；用户点画面可手动重试。
  final Set<String> _failed = <String>{};

  /// 桌面端滚轮累计量与切页中标记：滚一格就整页切换，
  /// 动画期间丢弃后续输入，避免一次滚轮连切好几部。
  double _wheelAccum = 0;
  bool _stepping = false;

  bool get _effectiveMuted =>
      _isDesktop ? desktopAudioNotifier.value.muted : _muted;

  double get _effectivePlayerVolume => _isDesktop
      ? desktopAudioNotifier.value.effectivePlayerVolume
      : (_muted ? 0 : 100);

  /// 用 [defaultTargetPlatform] 而不是 [Platform.isWindows]：widget 测试里也能覆盖。
  bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  @override
  void initState() {
    super.initState();
    if (_isDesktop) {
      _listeningDesktopAudio = true;
      desktopAudioNotifier.addListener(_onDesktopAudioChanged);
    }
    WidgetsBinding.instance.addObserver(this);
    // 桌面端方向键整页切换。HardwareKeyboard 处理器先于焦点链，
    // PageView 自身不会再把 ↓ 当成一小段滚动。
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    if (_listeningDesktopAudio) {
      _listeningDesktopAudio = false;
      desktopAudioNotifier.removeListener(_onDesktopAudioChanged);
    }
    routeObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    for (final FocusNode node in _actionNodes.values) {
      node.dispose();
    }
    _actionNodes.clear();
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _loadToken++;
    final _FeedMedia? pending = _pending;
    _pending = null;
    pending?.cancel();
    unawaited(_retire(pending));
    unawaited(_retire(_current));
    unawaited(_retire(_next));
    _controller.dispose();
    super.dispose();
  }

  /// 滚轮一格（约 100 像素）即切一部；触控板小增量会先累计再触发。
  void _handlePointerSignal(PointerSignalEvent event) {
    if (!_isDesktop || event is! PointerScrollEvent) {
      return;
    }
    _wheelAccum += event.scrollDelta.dy;
    if (_wheelAccum.abs() < 40) {
      return;
    }
    final int direction = _wheelAccum > 0 ? 1 : -1;
    _wheelAccum = 0;
    _stepPage(direction);
  }

  /// 方向键整页切换。这里不按平台判断：有没有按键是**设备能力**问题——没有键盘、
  /// 没有遥控器的设备根本不会产生 [KeyEvent]；反过来 Android TV 遥控器、外接键盘
  /// 都是真实存在的输入源，用平台白名单去猜只会漏掉它们。
  bool _handleKeyEvent(KeyEvent event) {
    if (!widget.active || event is! KeyDownEvent) {
      return false;
    }
    // 播放页、弹窗盖在上面时不抢按键。
    if (ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    // 输入框聚焦时方向键归还输入框：HardwareKeyboard 的处理器跑在焦点链之前，
    // 不挡的话输入框里就没法左右移动光标。
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.pageDown) {
      _stepPage(1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp ||
        event.logicalKey == LogicalKeyboardKey.pageUp) {
      _stepPage(-1);
      return true;
    }
    return false;
  }

  void _stepPage(int direction) {
    if (_stepping || !_controller.hasClients) {
      return;
    }
    final int from = _controller.page?.round() ?? _index;
    final int target = (from + direction).clamp(0, _feed.length - 1);
    if (target == from) {
      return;
    }
    _stepping = true;
    unawaited(
      _controller
          .animateToPage(
            target,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() => _stepping = false),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route is PageRoute) {
      routeObserver.subscribe(this, route);
    }
  }

  /// 被别的页面（详情 / 搜索 / 设置…）盖住时停播：Flutter 不会因为路由被
  /// 覆盖就停下来，不主动暂停的话声音和流量都会在后台继续跑。
  /// 被别的页面（详情 / 搜索 / 设置…）盖住时停播并**释放**播放器。
  ///
  /// 只 pause 不释放的话，信息流的这一路会一直占着一个 mpv 实例 + 视频
  /// 纹理；再叠加播放页自己的主/预加载两路，就是三个 AudioTrack、三百兆
  /// GL 内存，几集之后必卡。
  @override
  void didPushNext() {
    _covered = true;
    _releaseFeedPlayers();
  }

  /// 退到后台 / 回到桌面时立即停播。
  ///
  /// 之前只处理了"被别的页面盖住"，用户按遥控器退回桌面时 App 只是进入
  /// paused，播放器不受影响，声音会一直响到进程被杀。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // macOS 桌面允许切到后台或失去焦点后继续播放/听剧，不因窗口失焦或隐藏
    // 主动暂停。
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return;
    }
    // 只有真正回到前台才允许出声：inactive（来电 / 系统弹窗 / 通知栏）与
    // paused / hidden 都算离开前台，开流回包时不能再自己 play。
    if (state != AppLifecycleState.resumed) {
      // inactive → paused 会连着来两次：只在第一次离开前台时记录本意，
      // 第二次已经是暂停后的状态，再记就变成「用户本来就没在播」。
      if (_appResumed) {
        _resumeOnForeground = _feedWantsAudio;
      }
      _appResumed = false;
      unawaited(_current?.player.pause());
      return;
    }
    final bool wasResumed = _appResumed;
    final bool shouldResume = _resumeOnForeground;
    _appResumed = true;
    _resumeOnForeground = false;
    if (!wasResumed && shouldResume) {
      _resumeAfterForeground();
    }
  }

  /// 回到前台后恢复预览（只在离开前本就在出声时调用）。
  ///
  /// 已就绪的那一路只是被暂停了（[didChangeAppLifecycleState] 不动 `_current`），
  /// 但 [_scheduleEnsureCurrent] 看到「还是同一部」会直接返回，不会重新起播，
  /// 于是画面停在暂停状态。解析 / 开流中的那一路则交给开流完成后的
  /// [_playCurrent]（它用 [_ownsAudio] 复查可见性），这里只能走统一调度，
  /// 直接调 [_ensureCurrent] 会绕过 `_loading` 判重、开出第二路。
  void _resumeAfterForeground() {
    if (!_canPlay || _sleepTimerStopped) {
      return;
    }
    final Drama? drama = _currentDrama();
    if (drama == null) {
      return;
    }
    final _FeedMedia? current = _current;
    if (current != null && current.ready && current.dramaId == drama.id) {
      unawaited(_ensureCurrent(drama));
      return;
    }
    _scheduleEnsureCurrent();
  }

  @override
  void didPopNext() {
    _covered = false;
    if (_canPlay && !_sleepTimerStopped && _feed.isNotEmpty) {
      unawaited(_ensureCurrent(_feed[_index.clamp(0, _feed.length - 1)]));
    }
  }

  /// 释放信息流持有的全部播放器（当前 / 预加载 / 在途）。
  ///
  /// 页面不可见时它们只是噪音：占着 mpv 实例和视频输出纹理，CPU 也降不下来。
  void _releaseFeedPlayers() {
    final _FeedMedia? current = _current;
    final _FeedMedia? preload = _next;
    final _FeedMedia? pending = _pending;
    _current = null;
    _next = null;
    _pending = null;
    _loadToken++;
    // 在途那一轮的 _ensureCurrent 会在 token 校验处直接 return，不会把
    // _loading 复位；不复位的话返回本页后 _togglePlay 永远被它挡住。
    _loading = false;
    pending?.cancel();
    unawaited(current?.dispose());
    unawaited(preload?.dispose());
    unawaited(pending?.dispose());
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant WatchFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      // 重新进入本 Tab 是明确的用户意图，定时关闭留下的静默到此为止。
      _sleepTimerStopped = false;
      final Drama? drama = _currentDrama();
      if (drama != null) {
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama));
      }
    } else if (!widget.active && oldWidget.active) {
      // 切走标签页：已就绪的那一路只暂停（回来立刻续播），其余释放；
      // 在途解析一并作废，免得它在后台起播。
      _loadToken++;
      _loading = false;
      final _FeedMedia? pending = _pending;
      _pending = null;
      pending?.cancel();
      unawaited(_retire(pending));
      final _FeedMedia? preload = _next;
      _next = null;
      final _FeedMedia? current = _current;
      if (current?.ready == true) {
        unawaited(_pause(current));
      } else {
        _current = null;
        unawaited(_retire(current));
      }
      unawaited(_retire(preload));
    }
  }

  Drama? _currentDrama() {
    if (_feed.isEmpty) {
      return null;
    }
    return _feed[_index.clamp(0, _feed.length - 1)];
  }

  /// 把上次看过的那部之后的剧排到最前，进来就是「接着往下刷」；
  /// 记忆点不在本页（内容换过了）时按当天日期轮转，至少不会每次都从头开始。
  /// 只改顺序不改内容，分页游标仍指向真正的下一页。
  List<Drama> _rotateFeed(List<Drama> items) {
    final int at = items.indexWhere((Drama d) => d.id == feedLastSeriesId);
    final DateTime now = DateTime.now();
    final List<Drama> ordered = resumeFrom(
      items,
      lastIndex: at,
      fallbackSeed: 'feed-${now.year}-${now.month}-${now.day}',
    );
    debugPrint(
      '[watchFeed] n=${ordered.length} resumeAt=$at '
      '${ordered.take(3).map((Drama d) => d.title).join(' / ')}',
    );
    return ordered;
  }

  void _scheduleEnsureCurrent() {
    if (!_canPlay ||
        !_autoplayAllowed ||
        _sleepTimerStopped ||
        _feed.isEmpty ||
        _loading ||
        _scheduledCurrent) {
      return;
    }
    final Drama drama = _currentDrama()!;
    if (_current?.dramaId == drama.id || _failed.contains(drama.id)) {
      return;
    }
    _scheduledCurrent = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduledCurrent = false;
      if (!mounted || !_canPlay || _sleepTimerStopped) {
        return;
      }
      unawaited(_ensureCurrent(drama));
    });
  }

  Future<void> _ensureCurrent(Drama drama) async {
    if (!_canPlay ||
        !_autoplayAllowed ||
        _currentDrama()?.id != drama.id ||
        _failed.contains(drama.id)) {
      return;
    }
    if (_current?.dramaId == drama.id && _current!.ready) {
      unawaited(_playCurrent(_current!));
      if (_next == null) {
        unawaited(_preloadNext());
      }
      return;
    }
    if (_loading && _current?.dramaId == drama.id) return;
    final int token = ++_loadToken;
    _loading = true;
    final _FeedMedia? oldCurrent = _current;
    final _FeedMedia? oldNext = _next;
    _current = null;
    _next = null;
    if (mounted) {
      setState(() {});
    }
    final Future<void> stoppedCurrent = _retire(oldCurrent);
    final Future<void> stoppedNext = _retire(oldNext);
    await stoppedCurrent;
    await stoppedNext;
    if (!mounted || token != _loadToken) return;

    final _FeedMedia? media = await _prepareMedia(drama, token: token);
    if (!mounted || token != _loadToken || !widget.active) {
      if (media != null) await media.dispose();
      return;
    }
    if (media == null) {
      _loading = false;
      _failed.add(drama.id);
      if (mounted) {
        setState(() {});
      }
      return;
    }
    // 先把 controller 挂到页面，让 Video 进树并建立 Surface；
    // 首帧完成前页面仍盖着封面。
    _current = media;
    _failed.remove(drama.id);
    if (mounted) {
      setState(() {});
    }
    // 在途解析登记到 _pending：_openMedia 内部要等一帧 + 250ms，这期间
    // 用户完全可能已经切到别的剧 / 切走 Tab，作废与释放由这里统一负责。
    _pending = media;
    final bool ok = await _openMedia(media);
    _pending = null;
    if (!mounted || token != _loadToken || !widget.active) {
      // 只清理**自己这一轮**：新一轮可能已经把 _current 换成它自己的 media，
      // 无脑置空会把那次播放的 controller 摘掉，界面上就会重新触发加载，
      // 于是同一部剧被打开两路播放器、声音叠在一起。
      if (identical(_current, media)) {
        _current = null;
      }
      await _retire(media);
      return;
    }
    _loading = false;
    if (!ok) {
      // 同上：被取消的一轮不要动新一轮的状态。
      if (identical(_current, media)) {
        _current = null;
        _failed.add(drama.id);
      }
      await _retire(media);
      if (mounted) {
        setState(() {});
      }
      return;
    }
    media.ready = true;
    // 起播交给 _playCurrent：内部用 _ownsAudio 复查「还是这一页、还能出声」，
    // 过期的那一轮不会自己响起来。
    unawaited(_playCurrent(media));
    if (mounted) {
      setState(() {});
    }
    unawaited(_preloadNext());
    // 首屏往往只有一页（推荐频道第一页约八部），滑两下就到底会被当成没内容，
    // 这里在首条就绪后静默补一页；只补一次，之后交给滑到底触发。
    if (!_prefetchedExtraPage && _hasMore) {
      _prefetchedExtraPage = true;
      unawaited(_loadMore());
    }
  }

  Future<void> _preloadNext() async {
    if (!_canPlay ||
        !_autoplayAllowed ||
        _loading ||
        _preloadingToken == _loadToken) {
      return;
    }
    final int nextIndex = _index + 1;
    if (nextIndex < 0 || nextIndex >= _feed.length) {
      if (nextIndex >= _feed.length) {
        unawaited(_loadMore());
      }
      return;
    }
    final Drama next = _feed[nextIndex];
    if (_next?.dramaId == next.id ||
        _current?.dramaId == next.id ||
        _failed.contains(next.id)) {
      return;
    }
    final int token = _loadToken;
    _preloadingToken = token;
    try {
      await _loadPreload(next, token);
    } finally {
      if (_preloadingToken == token) _preloadingToken = null;
    }
  }

  Future<void> _loadPreload(Drama next, int token) async {
    final _FeedMedia? media = await _prepareMedia(
      next,
      role: PlayerRole.preload,
      token: token,
    );
    if (!mounted || token != _loadToken || !widget.active) {
      await media?.dispose();
      return;
    }
    if (media == null) {
      _failed.add(next.id);
      return;
    }
    _next = media;
    if (mounted) {
      setState(() {});
    }
    final bool ok = await _openMedia(media);
    if (!mounted || token != _loadToken || !widget.active) {
      await _retire(media);
      return;
    }
    if (!ok) {
      _next = null;
      _failed.add(next.id);
      await _retire(media);
      if (mounted) {
        setState(() {});
      }
      return;
    }
    media.ready = true;
    if (mounted) {
      setState(() {});
    }
  }

  /// 自动翻页：游标来自上一页，追加去重后的新推荐。
  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _cursor.isEmpty) {
      return;
    }
    _loadingMore = true;
    try {
      final HomeFeed next = await ref.read(
        homeFeedProvider(HomeFeedKey('推荐', _cursor)).future,
      );
      if (!mounted) {
        return;
      }
      final Set<String> known = _feed.map((Drama d) => d.id).toSet();
      final List<Drama> more = next.items
          .where((Drama d) => !known.contains(d.id))
          .toList(growable: false);
      if (more.isEmpty && next.cursor == _cursor) {
        _hasMore = false;
        return;
      }
      setState(() {
        _feed = <Drama>[..._feed, ...more];
        _cursor = next.cursor;
        _hasMore = next.hasMore;
      });
    } catch (_) {
      // 下一页失败不影响已加载内容，继续滑动可再次触发。
    } finally {
      _loadingMore = false;
    }
  }

  Future<_FeedMedia?> _prepareMedia(
    Drama drama, {
    PlayerRole role = PlayerRole.main,
    int? token,
  }) async {
    Player? player;
    PlayerProbe? probe;
    try {
      final repo = ref.read(playbackRepositoryProvider);
      final List<EpisodeInfo> episodes = await repo.episodes(drama.id);
      // 取流是网络请求，几秒钟很常见；回来时用户可能早就切到别的剧了。
      // 不在这里中止的话，后面还会建播放器、开流、起播，声音就串了。
      if (token != null && token != _loadToken) {
        return null;
      }
      if (episodes.isEmpty) {
        _logFeedFailure(PlayerOpenFailure.noStream);
        return null;
      }
      final EpisodeInfo first = episodes.firstWhere(
        (EpisodeInfo item) => item.playable,
        orElse: () => episodes.first,
      );
      // 随心看是前台播放：走带恢复的解析，坏流还有机会换到可解码的编码。
      final PlaybackBundle bundle = await repo.resolveForPlayback(first.id);
      if (token != null && token != _loadToken) {
        return null;
      }
      final StreamInfo? stream = bundle.decodablePreferred ??
          bundle.preferred ??
          (bundle.streams.isEmpty ? null : bundle.streams.first);
      if (stream == null || stream.url.isEmpty) {
        _logFeedFailure(PlayerOpenFailure.noStream);
        return null;
      }
      final PlayerBundle created = widget.environment.createPlayer(
        videoOutputConfiguration(defaultVideoOutputMode()),
        entry: PlayerEntry.watchFeed,
        role: role,
      );
      player = created.player;
      probe = created.probe;
      return _FeedMedia(
        dramaId: drama.id,
        player: created.player,
        controller: created.controller,
        bundle: bundle,
        stream: stream,
        episodeCount: episodes.length,
        probe: created.probe,
      );
    } catch (_) {
      _logFeedFailure(PlayerOpenFailure.exception);
      probe?.release();
      try {
        await player?.dispose();
      } catch (_) {}
      return null;
    }
  }

  /// 看剧流开流失败的固定类别；原始错误文本不进入日志。
  void _logFeedFailure(PlayerOpenFailure failure) {
    widget.environment.diagnosticSink?.record(
      'feed_open_failure',
      <String, Object>{'failure': failure},
    );
  }

  bool _isAttached(_FeedMedia media) =>
      mounted && (identical(_current, media) || identical(_next, media));

  Future<bool> _openMedia(_FeedMedia media) async {
    try {
      // 页面已先挂上 Video/Surface，再 open；macOS 窗口在后台无 VSync 时不死等。
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        await WidgetsBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 100),
          onTimeout: () {},
        );
      } else {
        await WidgetsBinding.instance.endOfFrame;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      // 这 250ms 里用户很可能已经翻页了，作废就别再开流。
      if (media.cancelled || !_isAttached(media)) return false;
      if (media.bundle.hasKey) {
        await (media.player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${media.bundle.contentKeyHex}',
        );
      }
      await (media.player.platform as dynamic).setProperty(
        'user-agent',
        kCdnUserAgent,
      );
      await applyExternalAudioTrack(media.player, media.bundle);
      await media.player.setVolume(0);
      if (!_isAttached(media)) return false;
      await media.player.open(Media(media.stream.url), play: false);
      // open 期间被切走：立刻停掉，别让它在后台继续拉流。
      if (media.cancelled) {
        try {
          await media.player.stop();
        } catch (_) {}
        return false;
      }
      bool rendered = true;
      await media.controller?.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 6),
        onTimeout: () {
          rendered = false;
        },
      );
      if (!rendered) {
        media.probe?.note('player_open_failure', <String, Object>{
          'failure': PlayerOpenFailure.firstFrame,
        });
        return false;
      }
      // 等首帧最多 6 秒，这期间被切走同样不能起播。
      if (media.cancelled) {
        return false;
      }
      media.probe?.note('player_opened', <String, Object>{
        'autoplay': identical(_current, media) && _canPlay,
        'encrypted': media.bundle.hasKey,
      });
      return true;
    } catch (_) {
      media.probe?.note('player_open_failure', <String, Object>{
        'failure': PlayerOpenFailure.exception,
      });
      return false;
    }
  }

  void _onPageChanged(int index) {
    // 用户翻到下一部：定时关闭留下的静默到此为止。
    _sleepTimerStopped = false;
    setState(() => _index = index);
    // 先作废正在异步打开的那一路：它回来时已经不属于当前页了。
    // 只标记 + 掐声音，释放交给它自己的 owner，避免重复 dispose。
    final _FeedMedia? pending = _pending;
    _pending = null;
    pending?.cancel();
    // 再同步停掉上一部：只靠后面的 dispose 有时来不及，声音会拖到下一部
    // 起来之后还在响（第一部尤其明显）。
    final _FeedMedia? outgoing = _current;
    if (outgoing != null &&
        index >= 0 &&
        index < _feed.length &&
        outgoing.dramaId != _feed[index].id) {
      unawaited(outgoing.player.pause());
    }
    // 翻页后把焦点交给当前这一页的「看全集」，遥控器的「确定」才会落在
    // 正在播的这部剧上（否则一直指向最初的页面）。
    _actionNodes[index]?.requestFocus();
    if (index >= 0 && index < _feed.length) {
      // 记住停在哪一部，下次进这条流从它的下一部接着往下刷。
      unawaited(saveFeedLastSeriesId(_feed[index].id));
    }
    if (!widget.active) {
      return;
    }
    // 接近列表尾部时自动取下一页推荐，形成无限刷。
    if (index >= _feed.length - 2) {
      unawaited(_loadMore());
    }
    final Drama drama = _feed[index];
    final _FeedMedia? promoted = _next;
    if (promoted != null &&
        promoted.dramaId == drama.id &&
        promoted.ready) {
      final _FeedMedia? old = _current;
      // 同一路已经在播就别再起一次，否则两路声音叠在一起。
      if (identical(old, promoted)) {
        return;
      }
      // 旧的一路先掐声音，再异步回收；不先 pause 的话 dispose 还没跑完，
      // 新的已经开播了，两秒内就是双声道叠加。
      if (old != null) {
        unawaited(old.player.pause());
      }
      _current = promoted;
      _next = null;
      _loadToken++;
      _loading = false;
      promoted.probe?.setRole(PlayerRole.main);
      if (mounted) {
        setState(() {});
      }
      unawaited(_retire(old));
      unawaited(_playCurrent(promoted));
      unawaited(_preloadNext());
      return;
    }
    // 预加载失败过的剧，用户切到这一页时再试一次。
    _failed.remove(drama.id);
    unawaited(_ensureCurrent(drama));
  }

  void _togglePlay(Drama drama) {
    if (!_canPlay || _currentDrama()?.id != drama.id) return;
    // 用户主动点画面：定时关闭留下的静默到此为止。
    _sleepTimerStopped = false;
    final _FeedMedia? media = _current;
    if (media?.ready != true) {
      if (!_loading && _autoplayAllowed) {
        // 手动点画面时允许对失败的剧再试一次。
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama));
      }
      return;
    }
    final _FeedMedia ready = media!;
    unawaited(_queueAudio(() async {
      if (!_ownsAudio(ready)) return;
      if (ready.player.state.playing) {
        await ready.player.pause();
      } else {
        await ready.player.setVolume(_effectivePlayerVolume);
        if (_ownsAudio(ready)) await ready.player.play();
      }
    }));
  }

  Future<void> _openFull(Drama drama) async {
    if (!_canPlay || _currentDrama()?.id != drama.id) {
      return;
    }
    // 真实 feed 的 Drama.episodes 常为 0；用已解析到的分集数补齐，
    // 否则 openPlayer 会把它当成未开播直接拦截。
    final int count = _current?.episodeCount ?? drama.episodes;
    final Drama target = count > 0 && count != drama.episodes
        ? _withEpisodeCount(drama, count)
        : drama;
    // 播放页盖住本页期间信息流一律不出声：预览可能还在解析 / 开流，
    // 只在点按当下 pause 一次挡不住随后完成的自动播放。
    _playerOpen = true;
    // 用户主动进播放页：定时关闭留下的静默到此为止。
    _sleepTimerStopped = false;
    await _pause(_current);
    if (!mounted || !widget.active) {
      _playerOpen = false;
      return;
    }
    final bool closedBySleepTimer = await openPlayer(
      context,
      target,
      assumePlayable: true,
      environment: widget.environment,
    );
    _playerOpen = false;
    if (closedBySleepTimer) {
      // 定时关闭退出的不恢复信息流：否则「已停止播放」的提示下面还在出声。
      // 返回后 AppShell 的任何重建（焦点模式切换等）也不能把它重新拉起来，
      // 直到用户主动播放。
      _sleepTimerStopped = true;
      return;
    }
    if (!mounted || !widget.active) {
      return;
    }
    // 复用正常的恢复路径：已就绪就直接出声并补预加载；预览是在播放页
    // 打开期间才开完流的（或被回收了），也由它重新拉起。
    final Drama? current = _currentDrama();
    if (current == null) {
      return;
    }
    _failed.remove(current.id);
    unawaited(_ensureCurrent(current));
  }

  Drama _withEpisodeCount(Drama drama, int count) {
    return Drama(
      id: drama.id,
      title: drama.title,
      kind: drama.kind,
      category: drama.category,
      tags: drama.tags,
      episodes: count,
      rating: drama.rating,
      viewers: drama.viewers,
      description: drama.description,
      coverColors: drama.coverColors,
      coverUrl: drama.coverUrl,
      episodeTitles: drama.episodeTitles,
      badge: drama.badge,
    );
  }

  /// 本页当前的分区方式；只有 iPhone Duo 内屏会离开单页叠层，
  /// 判据与播放页一致。
  FeedStageLayout _stageLayout(BuildContext context) {
    final Size window = MediaQuery.sizeOf(context);
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return FeedStageLayout.single(window);
    }
    final bool folded =
        DuoMediaQuery.statusOf(context) == HingeStatus.partiallyOpen;
    final DuoPose? pose = DuoPose.of(context);
    return FeedStageLayout.resolve(
      window: window,
      duo: folded || pose != null || DuoMediaQuery.isFoldableOf(context),
      partiallyFolded: folded,
      pose: pose,
    );
  }

  void _onDesktopAudioChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
    final _FeedMedia? media = _current;
    if (media == null) {
      return;
    }
    unawaited(_queueAudio(() async {
      if (_ownsAudio(media)) {
        await media.player.setVolume(_effectivePlayerVolume);
      }
    }));
  }

  void _toggleMute() {
    if (_isDesktop) {
      unawaited(toggleDesktopMute());
      return;
    }
    setState(() => _muted = !_muted);
    final _FeedMedia? media = _current;
    if (media == null) return;
    unawaited(_queueAudio(() async {
      if (_ownsAudio(media)) {
        await media.player.setVolume(_effectivePlayerVolume);
      }
    }));
  }

  void _shuffle() {
    // 用户主动换一批：定时关闭留下的静默到此为止。
    _sleepTimerStopped = false;
    _loadToken++;
    _loading = false;
    final _FeedMedia? oldCurrent = _current;
    final _FeedMedia? oldNext = _next;
    _current = null;
    _next = null;
    _failed.clear();
    _initialized = false;
    _feed = mockDramas;
    _cursor = '';
    _hasMore = false;
    _loadingMore = false;
    _prefetchedExtraPage = false;
    unawaited(_retire(oldCurrent));
    unawaited(_retire(oldNext));
    _index = 0;
    ref.invalidate(homeFeedProvider(_feedKey));
    if (_controller.hasClients) {
      _controller.jumpToPage(0);
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<HomeFeed>>(homeFeedProvider(_feedKey), (
      AsyncValue<HomeFeed>? previous,
      AsyncValue<HomeFeed> next,
    ) {
      final List<Drama>? before = previous?.value?.items;
      final List<Drama>? after = next.value?.items;
      if (before != after) {
        _loadToken++;
        _loading = false;
        final _FeedMedia? oldCurrent = _current;
        final _FeedMedia? oldNext = _next;
        _current = null;
        _next = null;
        _failed.clear();
        _initialized = false;
        _feed = mockDramas;
        _cursor = '';
        _hasMore = false;
        _loadingMore = false;
        _prefetchedExtraPage = false;
        unawaited(_retire(oldCurrent));
        unawaited(_retire(oldNext));
      }
    });

    final AsyncValue<HomeFeed> feedAsync = ref.watch(
      homeFeedProvider(_feedKey),
    );
    final HomeFeed? first = feedAsync.value;
    if (!_initialized && first != null) {
      _initialized = true;
      _feed = first.items.isEmpty ? mockDramas : _rotateFeed(first.items);
      _cursor = first.items.isEmpty ? '' : first.cursor;
      _hasMore = first.items.isEmpty ? false : first.hasMore;
    }
    // 降级 mock 数据的 id 对真实 SDK 无效，只展示封面，不自动解析。
    _autoplayAllowed = first != null && !first.isFallback;
    final int total = _feed.length;
    if (total == 0) {
      return const ColoredBox(
        color: AppTokens.playerBackground,
        child: Center(
          child: Text('暂无推荐', style: TextStyle(color: Colors.white70)),
        ),
      );
    }
    _scheduleEnsureCurrent();
    final FeedStageLayout layout = _stageLayout(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: AppTokens.playerBackground,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: ColoredBox(
        color: AppTokens.playerBackground,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // 桌面端由 [_handlePointerSignal] 接管滚轮：整页切换，
            // 所以这里关掉连续滚动，避免滚轮既滚一段又切一页。
            Listener(
              onPointerSignal: _handlePointerSignal,
              child: PageView.builder(
                controller: _controller,
                scrollDirection: Axis.vertical,
                physics:
                    _isDesktop ? const NeverScrollableScrollPhysics() : null,
                itemCount: total,
                onPageChanged: _onPageChanged,
                itemBuilder: (BuildContext context, int page) {
                  final Drama drama = _feed[page];
                  // 只有当前剧在这一页挂 Video；下一部在屏幕外预热，
                  // 避免 PageView 未构建相邻页时首帧等待超时。
                  final _FeedMedia? media = _current?.dramaId == drama.id
                      ? _current
                      : (_next?.dramaId == drama.id ? _next : null);
                  return WatchFeedPage(
                    drama: drama,
                    episodeCount: media?.episodeCount ?? drama.episodes,
                    player: media?.player,
                    controller: media?.controller,
                    ready: media?.ready ?? false,
                    isLast: page == total - 1,
                    onTogglePlay: () => _togglePlay(drama),
                    onOpenFull: () => _openFull(drama),
                    actionFocusNode:
                        _actionNodes.putIfAbsent(page, () => FocusNode()),
                    layout: layout,
                  );
                },
              ),
            ),
            // 标题栏不随翻页滚动。分窗格后它是信息窗格的第一行：标题与下方
            // 文字左对齐，静音 / 换一批仍在右上、紧挨竖栏，和外屏上的相对
            // 位置一致，也不会落在折痕上；立放时跟着信息一起到折痕以下。
            Positioned(
              top: layout.paned ? layout.headerTop : 0,
              left: layout.infoLeft,
              right: 0,
              child: SafeArea(
                top: !layout.tabletop,
                left: !layout.split,
                bottom: false,
                child: SizedBox(
                  height: FeedStageLayout.headerExtent,
                  child: Stack(
                    children: <Widget>[
                      if (layout.paned)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(
                              left: FeedStageLayout.margin,
                            ),
                            child: Text(
                              '推荐',
                              textScaler: MediaQuery.textScalerOf(context).clamp(
                                maxScaleFactor:
                                    FeedStageLayout.maxPaneTextScale,
                              ),
                              style: _headerTitleStyle,
                            ),
                          ),
                        )
                      else
                        const Center(
                          child: Text('推荐', style: _headerTitleStyle),
                        ),
                      Positioned(
                        right: 4,
                        top: 0,
                        bottom: 0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            IconButton(
                              tooltip: _effectiveMuted ? '取消静音' : '静音',
                              onPressed: _toggleMute,
                              icon: Icon(
                                _effectiveMuted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                size: 21,
                                color: Colors.white,
                              ),
                            ),
                            IconButton(
                              tooltip: '换一批',
                              onPressed: _shuffle,
                              icon: const Icon(
                                Icons.refresh_rounded,
                                size: 22,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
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
