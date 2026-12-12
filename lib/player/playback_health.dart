/// 播放停滞检测：播放中但进度长时间不动时判定为卡死。
/// 纯 Dart，时间来源由调用方注入，便于在 FakeClock 下做确定性测试。
class PlaybackHealth {
  static const Duration stallTimeout = Duration(seconds: 20);

  Duration? _position;
  DateTime? _lastProgress;

  void reset() {
    _position = null;
    _lastProgress = null;
  }

  bool stalled({
    required Duration position,
    required bool playing,
    required bool foreground,
    required DateTime now,
  }) {
    if (!playing || !foreground || position != _position) {
      _position = position;
      _lastProgress = now;
      return false;
    }
    _lastProgress ??= now;
    return now.difference(_lastProgress!) >= stallTimeout;
  }
}
