import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// macOS 后台播放保活桥接（通道 `apexduanju/playback_activity`）。
///
/// 按播放页面实例做引用计数：至少有一个页面处于播放中时向原生申请
/// `ProcessInfo.beginActivity` 禁用 App Nap，全部暂停或退页后释放，
/// 避免窗口切到后台、被遮挡或隐藏时音视频被系统节流停播。
class MacPlaybackActivity {
  MacPlaybackActivity._();

  @visibleForTesting
  static const MethodChannel channel =
      MethodChannel('apexduanju/playback_activity');

  static final Set<Object> _owners = <Object>{};
  static bool _nativeActive = false;

  static void setActive(Object owner, bool active) {
    if (defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    if (active) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    final bool shouldBeActive = _owners.isNotEmpty;
    if (shouldBeActive == _nativeActive) {
      return;
    }
    _nativeActive = shouldBeActive;
    unawaited(
      channel
          .invokeMethod<void>('setActive', shouldBeActive)
          .catchError((Object _) {}),
    );
  }

  @visibleForTesting
  static void resetForTest() {
    _owners.clear();
    _nativeActive = false;
  }
}
