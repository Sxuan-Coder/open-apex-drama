import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'app_state/appearance.dart';
import 'app_state/boss_key_prefs.dart';
import 'app_state/cast_prefs.dart';
import 'app_state/category_prefs.dart';
import 'app_state/danmaku_prefs.dart';
import 'app_state/download_prefs.dart';
import 'app_state/feed_prefs.dart';
import 'app_state/playback_prefs.dart';
import 'app_state/privacy_prefs.dart';
import 'app_state/profile.dart';
import 'app_state/search_history.dart';
import 'app_state/tv_prefs.dart';
import 'app_state/ui_scale.dart';
import 'app_state/update_channel_prefs.dart';
import 'data/local/atomic_preferences_store.dart';
import 'dev/perf_probe.dart';
import 'providers/data_providers.dart';
import 'services/device_profile.dart';
import 'services/diagnostic_log.dart';
import 'services/runtime_config.dart';
import 'services/telemetry_service.dart';

/// 编译期数据源开关：`--dart-define=USE_MOCK=true` 时启动即用 Mock 数据
/// 已接入 SDK 的平台仍可在 SDK 调试页手动切换。
const bool _useMock = bool.fromEnvironment('USE_MOCK');

/// Linux 的 SDK 原生桥：openhongguo 插件的 linux 实现随 pub 依赖编入，
/// 构建期把 Go 核心编成 libopenhongguo.so，四个平台都有桥可用。
/// 仅当裁剪构建显式传 `--dart-define=LINUX_SDK_BRIDGE=false` 时才按
/// 无桥处理（Linux 回退演示数据）；其余平台不受影响。
const bool _linuxSdkBridge = bool.fromEnvironment(
  'LINUX_SDK_BRIDGE',
  defaultValue: true,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    // Windows 下接管偏好平台存储为原子写 + 备份自愈，防磁盘满截断清空全部偏好。
    // 必须在任何 SharedPreferences.getInstance() 之前设置。
    SharedPreferencesStorePlatform.instance = AtomicPreferencesStore();
  }
  final DiagnosticLog diagnostics = DiagnosticLog.instance;
  final onFlutterError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    diagnostics.recordAppError(AppDiagnosticError.framework, details.stack);
    onFlutterError?.call(details);
  };
  final dispatcher = PlatformDispatcher.instance;
  final onPlatformError = dispatcher.onError;
  dispatcher.onError = (Object error, StackTrace stack) {
    diagnostics.recordAppError(AppDiagnosticError.unhandled, stack);
    return onPlatformError?.call(error, stack) ?? false;
  };
  diagnostics.record('app_start');
  // window_manager（播放页窗口全屏用）要求在 runApp 前初始化。
  // 该插件只有桌面实现：Android 上调用其 channel 会抛 MissingPluginException
  // 且发生在 runApp 之前 → 黑屏（v1.1.0 线上事故），必须按平台 gating。
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await windowManager.ensureInitialized();
  }
  try {
    MediaKit.ensureInitialized();
  } catch (error) {
    // Windows 桌面壳阶段尚未引入 media_kit_libs_windows_video，libmpv-2.dll
    // 缺失时 ensureInitialized 会抛异常。降级放行让 UI 壳照常启动；播放
    // 内核依赖补齐后此处自然恢复成功，无需改回。Android/iOS 不受影响。
    diagnostics.record('media_kit_init_failed');
    debugPrint('MediaKit.ensureInitialized skipped: $error');
  }
  // 性能探针：只在 --dart-define=PERF_PROBE=true 时接管启动，正常包不受影响。
  if (kPerfProbeEnabled) {
    runApp(const PerfProbeHost());
    return;
  }
  await loadAppearance();
  await loadUiScale();
  await loadProfile();
  await loadPlaybackPrefs();
  await loadBossKeyPrefs();
  // 视频兼容输出（issue #150）：名单设备首次启动自动开启、已选过以手动
  // 为准，然后在任何播放器创建前把选择下发原生置位。非名单设备下发
  // false（原生默认即 false，无行为变化）。
  await autoEnableSurfaceTextureCompatIfNeeded();
  await applySurfaceCompat(surfaceTextureCompatNotifier.value);
  await loadDanmakuPrefs();
  await loadFeedPrefs();
  await loadSearchHistory();
  await loadPrivacyPrefs();
  await loadCastPrefs();
  await loadCategoryPrefs();
  await loadDownloadPrefs();
  await loadTvPrefs();
  await loadUpdateChannel();
  // 先把磁盘里的运行时配置应用上（很快），保证 SDK 客户端创建时已经知道
  // 签名服务地址；网络刷新放到 runApp 之后，不阻塞启动。
  // Linux 自本版起有原生桥（见 [_linuxSdkBridge]），只有裁剪构建才回退演示数据。
  final bool sdkAvailable = !Platform.isLinux || _linuxSdkBridge;
  if (sdkAvailable) {
    await RuntimeConfig.applyCached();
    unawaited(RuntimeConfig.load());
  }
  TelemetryService.instance.trackAppLaunch();
  runApp(
    ProviderScope(
      overrides: [
        if (_useMock || !sdkAvailable)
          dataModeProvider.overrideWith(
            () => DataModeNotifier(
              initialMode: DataMode.mock,
              sdkAvailable: sdkAvailable,
            ),
          ),
      ],
      child: const ApexApp(),
    ),
  );
  // 安卓端探测电视环境：是电视 / 盒子且用户从未设置过，才自动开启
  // 「电视遥控模式」。异步且在 runApp 之后，不阻塞启动（issue #88）。
  unawaited(_autoDetectTvControl());
}

Future<void> _autoDetectTvControl() async {
  if (!await detectTvEnvironment()) {
    return;
  }
  await autoEnableTvControlOnTv();
}
