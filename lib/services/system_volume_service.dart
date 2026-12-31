import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS 的系统媒体音量：与实体音量键、控制中心是同一个值。
///
/// 通道 `apexduanju/volume` 只在 iOS 注册（见 AppDelegate.swift）。iOS 没有
/// 写系统音量的公开接口，原生侧驱动 MPVolumeView 里的滑杆；调节期间系统
/// 自己的音量提示不出现，由播放页的提示条代替，停手后恢复。值域 0..1。
///
/// 其他平台播放页调的是播放器自身的音量，不走这里（[supported] 为假）。
/// 通道不存在（测试未 mock、原生未注册）一律降级：get 返回 null，调用方
/// 退回播放器音量；set 静默跳过。
class SystemVolumeService {
  const SystemVolumeService._();

  static const MethodChannel _channel = MethodChannel('apexduanju/volume');

  /// 当前平台的音量是否归系统管。
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// 当前系统音量 0..1；读不到返回 null。
  static Future<double?> get() async {
    try {
      final double? value = await _channel.invokeMethod<double>('getVolume');
      return value?.clamp(0.0, 1.0);
    } on Object catch (_) {
      return null;
    }
  }

  /// 把系统音量设为 [value]（0..1）。
  static Future<void> set(double value) async {
    try {
      await _channel.invokeMethod<void>('setVolume', <String, Object?>{
        'value': value.clamp(0.0, 1.0),
      });
    } on Object catch (_) {
      // 通道不可用：音量调节不可用，不影响播放。
    }
  }
}
