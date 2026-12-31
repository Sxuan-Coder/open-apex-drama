import 'package:flutter/services.dart';

/// 窗口级屏幕亮度（issue #175，手机横屏左半屏竖滑）。
///
/// 通道 `apexduanju/screen` 只在 Android / iOS 注册（见 MainActivity.kt /
/// AppDelegate.swift）：Android 改本窗口的 screenBrightness 属性、iOS 改
/// 正在显示本应用的那块屏的 UIScreen.brightness，都不需要系统设置权限。值域 0..1；页面退出后调用
/// [reset] 恢复为「跟随系统」，避免窗口亮度残留到其他页面。
///
/// 通道不存在 / 平台未注册（桌面、测试未 mock）一律降级为空操作：
/// get 返回 null（调用方自行用兜底值起拖），set/reset 静默跳过。
/// 用 `on Object` 而非只抓 PlatformException：widget 测试里通道未注册时
/// 调用会抛断言错误之外的异常形态，降级路径必须走到兜底才不会挂起页面。
class ScreenBrightnessService {
  const ScreenBrightnessService._();

  static const MethodChannel _channel = MethodChannel('apexduanju/screen');

  /// 当前有效亮度 0..1；读不到返回 null。
  static Future<double?> get() async {
    try {
      final double? value = await _channel.invokeMethod<double>(
        'getBrightness',
      );
      return value?.clamp(0.0, 1.0);
    } on Object catch (_) {
      return null;
    }
  }

  /// 把窗口亮度设为 [value]（0..1）。
  static Future<void> set(double value) async {
    try {
      await _channel.invokeMethod<void>(
        'setBrightness',
        <String, Object?>{'value': value.clamp(0.0, 1.0)},
      );
    } on Object catch (_) {
      // 未注册的平台 / 测试环境：亮度调节不可用，不影响播放。
    }
  }

  /// 恢复「跟随系统亮度」（Android 的 -1 哨兵；iOS 无窗口级亮度，
  /// 调到系统值即等价——原生侧负责记住原值）。
  static Future<void> reset() async {
    try {
      await _channel.invokeMethod<void>('resetBrightness');
    } on Object catch (_) {
      // 同 set。
    }
  }
}
