import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 桌面端应用内界面缩放档位。
///
/// 「跟随系统」不额外放大（Windows 显示缩放已由引擎按 DPI 处理）；
/// 其余档位对整套界面（文字、图标、间距、弹层）等比放大。
enum UiScaleOption {
  system('system', '跟随系统', 1.0, '按系统显示缩放显示，不额外放大'),
  scale100('100', '100%', 1.0, '系统显示缩放基础上保持默认大小'),
  scale115('115', '115%', 1.15, '在默认大小上把文字、图标与间距放大 15%'),
  scale130('130', '130%', 1.30, '在默认大小上把文字、图标与间距放大 30%'),
  scale150('150', '150%', 1.50, '在默认大小上把文字、图标与间距放大 50%');

  const UiScaleOption(
    this.storageValue,
    this.label,
    this.factor,
    this.description,
  );

  /// SharedPreferences 里的存储值。
  final String storageValue;

  /// 界面展示名。
  final String label;

  /// 应用内缩放倍数。
  final double factor;

  /// 一句话说明，展示在选项下方。
  final String description;

  static UiScaleOption parse(String? raw) {
    for (final UiScaleOption option in UiScaleOption.values) {
      if (option.storageValue == raw) {
        return option;
      }
    }
    return UiScaleOption.system;
  }
}

/// 应用内界面缩放只在桌面端提供：移动端已有系统显示大小 / 字体缩放，
/// 且折叠屏、竖屏旋转会改变视口，不应再叠加一层整体缩放。
bool get uiScaleSupported =>
    Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// 当前界面缩放档位（文件内 load/save + 顶层 notifier，与其它 app_state 一致）。
final ValueNotifier<UiScaleOption> uiScaleOptionNotifier =
    ValueNotifier<UiScaleOption>(UiScaleOption.system);

const String _kUiScaleKey = 'ui.scale.v1';

/// 启动时恢复界面缩放档位（在 runApp 前调用）。
Future<void> loadUiScale() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    uiScaleOptionNotifier.value = UiScaleOption.parse(
      prefs.getString(_kUiScaleKey),
    );
  } catch (_) {
    // 偏好读不出来不影响使用：按跟随系统处理。
    uiScaleOptionNotifier.value = UiScaleOption.system;
  }
}

/// 保存界面缩放档位；写入 [option] 同时同步到 notifier。
Future<void> saveUiScale(UiScaleOption option) async {
  uiScaleOptionNotifier.value = option;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUiScaleKey, option.storageValue);
  } catch (_) {
    // 落盘失败不影响本次会话状态。
  }
}