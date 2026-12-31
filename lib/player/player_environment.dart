import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/playback.dart';
import '../services/diagnostic_log.dart';
import 'video_output.dart';

/// 播放入口：正常播放页，或「看剧」推荐流。
enum PlayerEntry { playerScreen, watchFeed }

/// 播放器在入口内的角色：正在播放的那一路，或为下一集预热的第二路。
enum PlayerRole { main, preload }

/// 开流失败的固定类别；原始错误文本与接口码都不进入日志。
enum PlayerOpenFailure {
  api,
  noStream,
  noOutput,
  unsupported,
  firstFrame,
  exception,
}

/// 播放器上报错误的归类，只用于日志，不作为可展示文案。
enum PlayerErrorKind { open, auth, network, decode, audio, other }

/// 把 mpv / 媒体层的报错文本归类；文本只用来判断类别，绝不写入日志。
PlayerErrorKind classifyPlayerErrorText(
  String text, {
  required PlayerErrorKind fallback,
}) {
  final String value = text.toLowerCase();
  for (final (PlayerErrorKind kind, List<String> keys) in _errorKeys) {
    if (keys.any(value.contains)) {
      return kind;
    }
  }
  return fallback;
}

const List<(PlayerErrorKind, List<String>)> _errorKeys = [
  (PlayerErrorKind.decode, ['codec', 'decode', 'bytevc2']),
  (PlayerErrorKind.auth, ['401', '403', 'forbidden', 'unauthorized']),
  (PlayerErrorKind.network, ['timeout', 'connection', 'network', 'tcp']),
  (PlayerErrorKind.audio, ['ao/', 'audio', 'device']),
  (PlayerErrorKind.open, ['open', 'load']),
];

/// 把分段流（如电影）的独立音轨挂到 mpv；没有独立音轨时清空列表。
///
/// 不能把 `audio-files` 设为空字符串：mpv 会把它当成一个空路径去打开，
/// 短剧开流时报 `Cannot open file ''`。也不能用 `setProperty('audio-files', url)`
/// 一次性写入：`audio-files` 是路径列表选项，Unix 平台按 `:` 分隔会把
/// `https://...` 拆成两项；`change-list ... append` 单条追加不解析分隔符。
Future<void> applyExternalAudioTrack(
  Player player,
  PlaybackBundle bundle,
) async {
  final dynamic platform = player.platform;
  await platform.command(<String>['change-list', 'audio-files', 'clr', '']);
  if (bundle.audioUrl.isNotEmpty) {
    await platform.command(<String>[
      'change-list',
      'audio-files',
      'append',
      bundle.audioUrl,
    ]);
  }
}

/// FFmpeg 在 CENC/DASH 分片 seek 后可能报样本数与加密信息对不上。
///
/// 上游修复见 FFmpeg `038d8b6cfcf1`（2026-12-09，avformat/mov: retain
/// encryption data for a populated initial moov）；当前预编译 libmpv
/// （2026-11-23 构建）尚未包含，libmpv 升级后本兜底可单独回退。
bool isCencEncryptionInfoError(String text) =>
    text.contains('Incorrect number of samples in encryption info');

/// mpv demuxer 连续读包失败后把流当成致命错误并结束（EOF）。
///
/// 多路播放器并存时，先销毁的 mpv 实例会把 FFmpeg 日志回调恢复成默认实现，
/// 后续播放器收不到 FFmpeg 原文，只剩 mpv 自己的这条 error 日志；因此 CENC
/// seek 兜底不能只匹配 FFmpeg 报错，还要兜住这条 fatal 日志。
bool isCencDemuxerFatalError(String text) =>
    text.contains('treating it as fatal error');

/// 一路播放器的诊断探针：只订阅事件流、在固定节点记一条，不起定时器；
/// 事件名与字段名固定，值只有布尔 / 数值 / 自带 enum，mpv 原文不落盘。
class PlayerProbe {
  PlayerProbe._(
    this._player, {
    required this._log,
    required this._now,
    required this.number,
    required this._entry,
    required this._role,
  });

  /// 进度快照间隔：15s 一张，25 分钟的短剧约 100 条。
  static const Duration _gap = Duration(seconds: 15);

  final Player _player;
  final DiagnosticLog _log;
  final DateTime Function() _now;
  final PlayerEntry _entry;

  /// 本次进程内的播放器编号，日志里的 `player` 字段。
  final int number;
  PlayerRole _role;
  final List<StreamSubscription<Object?>> _subs =
      <StreamSubscription<Object?>>[];
  DateTime? _snappedAt;
  DateTime? _erroredAt;
  PlayerErrorKind? _erroredKind;
  (int, int, int) _size = (0, 0, 0);
  bool _released = false;

  void listen() {
    _subs.addAll(<StreamSubscription<Object?>>[
      _player.stream.playing.listen(
        (bool playing) =>
            _emit('player_playing', <String, Object>{'playing': playing}),
      ),
      _player.stream.buffering.listen(
        (bool buffering) => _emit('player_buffering', <String, Object>{
          'buffering': buffering,
          'position_s': _player.state.position.inSeconds,
          'buffer_s': _player.state.buffer.inSeconds,
        }),
      ),
      _player.stream.videoParams.listen(_onVideoParams),
      _player.stream.position.listen(_onPosition),
      _player.stream.error.listen(
        (String message) => _onError(
          'player_error',
          classifyPlayerErrorText(message, fallback: PlayerErrorKind.open),
        ),
      ),
      _player.stream.log.listen((PlayerLog event) {
        if (event.level.contains('error')) {
          _onError(
            'player_log_error',
            classifyPlayerErrorText(
              event.text,
              fallback: PlayerErrorKind.other,
            ),
          );
        }
      }),
    ]);
  }

  /// 预加载的播放器被提升为主播放器后，后续事件按新角色记账。
  void setRole(PlayerRole role) {
    if (role != _role) {
      _role = role;
      _emit('player_role', <String, Object>{'role': role});
    }
  }

  /// 记一条与这路播放器相关的事件，自动带上编号、入口与角色。
  void note(String event, [Map<String, Object> fields = const {}]) =>
      _emit(event, fields);

  /// 随播放器释放：取消订阅并记下释放点，之后不再写任何事件。
  void release() {
    if (_released) {
      return;
    }
    for (final StreamSubscription<Object?> sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    _emit('player_released');
    _released = true;
  }

  void _emit(String event, [Map<String, Object> fields = const {}]) {
    if (!_released) {
      _log.record(event, <String, Object>{
        'player': number,
        'entry': _entry,
        'role': _role,
        ...fields,
      });
    }
  }

  /// 视频尺寸：优先显示尺寸，再按旋转角度换算成画面实际朝向。
  void _onVideoParams(VideoParams params) {
    int width = params.dw ?? 0;
    int height = params.dh ?? 0;
    if (width <= 0 || height <= 0) {
      width = params.w ?? 0;
      height = params.h ?? 0;
    }
    final int rotate = params.rotate ?? 0;
    if (rotate % 180 != 0) {
      (width, height) = (height, width);
    }
    if ((width, height, rotate) == _size) {
      return;
    }
    _size = (width, height, rotate);
    _emit('player_video_size', <String, Object>{
      'width': width,
      'height': height,
      'rotate': rotate,
    });
  }

  /// 进度/缓存快照：位置事件很密，按 [_gap] 节流。
  void _onPosition(Duration position) {
    final DateTime at = _now();
    if (_snappedAt != null && at.difference(_snappedAt!) < _gap) {
      return;
    }
    _snappedAt = at;
    _emit('player_snapshot', <String, Object>{
      'position_s': position.inSeconds,
      'buffer_s': _player.state.buffer.inSeconds,
      'buffering': _player.state.buffering,
    });
  }

  void _onError(String event, PlayerErrorKind kind) {
    final DateTime at = _now();
    if (kind == _erroredKind &&
        _erroredAt != null &&
        at.difference(_erroredAt!) < _gap) {
      return;
    }
    _erroredKind = kind;
    _erroredAt = at;
    _emit(event, <String, Object>{'kind': kind});
  }
}

/// 播放器实例及其视频输出；没有原生视频输出时 [controller] 为 null。
///
/// [probe] 在没有启用诊断时为 null，屏幕用它更新角色、随播放器释放。
typedef PlayerBundle = ({
  Player player,
  VideoController? controller,
  PlayerProbe? probe,
});

/// 播放页与「看剧」信息流共用的播放器依赖。
///
/// 生产环境用 [live]：真实的 media_kit 播放器和系统时钟。widget 测试没有
/// media_kit 的原生库，用 [platformPlayerFactory] 注入假的 `PlatformPlayer`，
/// 让开流 / 停播 / 播完这些真实链路能在测试里跑通。
@immutable
class PlayerEnvironment {
  const PlayerEnvironment({
    this.now = DateTime.now,
    this.platformPlayerFactory,
    this.diagnostics,
  });

  static const PlayerEnvironment live = PlayerEnvironment();

  /// 本次进程内创建的播放器编号，从 1 开始，用来关联同一路播放器的事件。
  static int _playerNumbers = 0;

  /// 墙钟：定时关闭据此计算剩余时间，诊断快照也按它节流。
  final DateTime Function() now;

  /// 替换 media_kit 的原生播放器实现；为 null 时创建真实播放器。
  final PlatformPlayer Function()? platformPlayerFactory;

  /// 诊断日志：测试注入带临时目录的实例。
  final DiagnosticLog? diagnostics;

  /// 本次实际使用的诊断服务。
  ///
  /// 显式注入优先；没注入时只给真实播放器（生产）回落到全局单例——
  /// widget 测试注入的是假播放器，默认不产生诊断事件，测试结束时也就不会
  /// 留下未完成的落盘定时器。
  DiagnosticLog? get diagnosticSink =>
      diagnostics ??
      (platformPlayerFactory == null ? DiagnosticLog.instance : null);

  /// 创建播放器及其视频输出。
  ///
  /// 注入的实现没有原生视频输出，不建 [VideoController]（它依赖原生播放器的
  /// 初始化时序），画面位置显示封面。
  ///
  /// [entry] / [role] 只用于诊断：同一次运行里两路播放器（主播放器与下一集
  /// 预加载）靠它们区分。
  PlayerBundle createPlayer(
    VideoControllerConfiguration configuration, {
    PlayerEntry entry = PlayerEntry.playerScreen,
    PlayerRole role = PlayerRole.main,
    VideoOutputMode? outputMode,
  }) {
    final PlatformPlayer? platform = platformPlayerFactory?.call();
    if (platform != null) {
      final Player player = Player(platformPlayer: platform);
      return (
        player: player,
        controller: null,
        probe: _attachProbe(player, entry, role, false, outputMode),
      );
    }
    final Player player = Player();
    try {
      final VideoController controller = VideoController(
        player,
        configuration: configuration,
      );
      return (
        player: player,
        controller: controller,
        probe: _attachProbe(player, entry, role, true, outputMode),
      );
    } catch (_) {
      // 建不出视频输出时把刚建的播放器放掉：异常抛出后调用方拿不到它，
      // 不清理就泄漏一个原生播放器（与提取前两处调用方的兜底一致）。
      try {
        unawaited(player.dispose());
      } catch (_) {}
      rethrow;
    }
  }

  PlayerProbe? _attachProbe(
    Player player,
    PlayerEntry entry,
    PlayerRole role,
    bool hasVideoOutput,
    VideoOutputMode? outputMode,
  ) {
    final DiagnosticLog? log = diagnosticSink;
    if (log == null) {
      return null;
    }
    final int number = ++_playerNumbers;
    log.record('player_created', <String, Object>{
      'player': number,
      'entry': entry,
      'role': role,
      'video_output': hasVideoOutput,
      'output_mode': outputMode ?? defaultVideoOutputMode(),
    });
    return PlayerProbe._(
      player,
      log: log,
      now: now,
      number: number,
      entry: entry,
      role: role,
    )..listen();
  }
}
