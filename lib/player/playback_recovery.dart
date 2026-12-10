import 'package:apexduanju/models/playback.dart';

/// 恢复动作：按成本从低到高。
///
/// backup 复用 SDK 已给的备用地址，不消耗解析额度；
/// refresh 作废本集缓存重新取址，消耗一次额度；
/// stop 交给上层显示错误态，不再自动重试。
enum PlaybackRecoveryAction { backup, refresh, stop }

/// 一次播放会话内的恢复决策。
///
/// 决策与执行分离：这里只决定下一步做什么，执行在 PlayerScreen。
/// 每个会话内 backup / refresh 各最多一次，避免自动重试无限循环。
class PlaybackRecovery {
  bool _backupTried = false;
  bool _refreshTried = false;

  void reset() {
    _backupTried = false;
    _refreshTried = false;
  }

  PlaybackRecoveryAction next(StreamInfo stream) {
    if (!_backupTried && stream.backupUrl.isNotEmpty) {
      _backupTried = true;
      return PlaybackRecoveryAction.backup;
    }
    if (!_refreshTried) {
      _refreshTried = true;
      return PlaybackRecoveryAction.refresh;
    }
    return PlaybackRecoveryAction.stop;
  }
}
