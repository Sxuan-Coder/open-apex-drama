import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/super_resolution.dart';
import '../services/device_profile.dart';

/// 全局播放偏好：倍速、自动连播、默认清晰度、桌面预加载、控制栏自动隐藏延时。
///
/// 这些都是「用户习惯」而不是「单集状态」：在任意一部剧里调过之后，
/// 换剧、切集、重启应用都沿用同一个值。模式与 appearance.dart /
/// profile.dart 一致——全局 ValueNotifier + 启动加载 + 写入即通知。
final ValueNotifier<double> playbackRateNotifier = ValueNotifier<double>(1.0);

/// 自动连播：一集播完是否自动切下一集。
final ValueNotifier<bool> autoPlayNotifier = ValueNotifier<bool>(true);

/// 默认清晰度标签（如 `1080p`）；空串表示「自动」（按可用最高档选）。
final ValueNotifier<String> preferredDefinitionNotifier =
    ValueNotifier<String>('');

/* 竖屏单击行为（issue #161）
 * - alwaysVisible：常显——控制栏不自动隐藏；单击切换播放/暂停，双击同样切换。
 * - toggleWithoutPause：单击出现，不暂停——单击只显/隐控制栏，双击切换播放。
 *   ★默认★ 与横屏同一套手势语义。
 * - pauseWithControls：单击暂停并出现——单击直接暂停并唤出控制栏，双击不切换。
 * 仅本地偏好，不进 WebDAV 同步。
 */
enum PortraitControlsMode {
  alwaysVisible,
  toggleWithoutPause,
  pauseWithControls,
}

extension PortraitControlsModeLabel on PortraitControlsMode {
  String get label => switch (this) {
    PortraitControlsMode.alwaysVisible => '常显',
    PortraitControlsMode.toggleWithoutPause => '单击出现，不暂停',
    PortraitControlsMode.pauseWithControls => '单击暂停并出现',
  };
}

/// 设置页三档的展示顺序与用户列出的顺序一致。
const List<PortraitControlsMode> kPortraitControlsModeOptions =
    <PortraitControlsMode>[
      PortraitControlsMode.alwaysVisible,
      PortraitControlsMode.toggleWithoutPause,
      PortraitControlsMode.pauseWithControls,
    ];

const PortraitControlsMode kDefaultPortraitControlsMode =
    PortraitControlsMode.toggleWithoutPause;

final ValueNotifier<PortraitControlsMode> portraitControlsModeNotifier =
    ValueNotifier<PortraitControlsMode>(kDefaultPortraitControlsMode);

PortraitControlsMode portraitControlsModeFromName(String? name) {
  for (final PortraitControlsMode mode in PortraitControlsMode.values) {
    if (mode.name == name) return mode;
  }
  return kDefaultPortraitControlsMode;
}

/* 横屏上下滑动（issue #175）：同一根竖轴只能做一件事，二选一。
 * - brightnessVolume：左半屏调亮度、右半屏调（播放器）音量。★默认★
 * - swipeEpisode：沿用旧行为，上下滑跟手切集（issue #32）。
 * 只影响手机横屏；竖屏保持上下滑切集不变。仅本地偏好，不进 WebDAV 同步。
 */
enum LandscapeVerticalGesture { brightnessVolume, swipeEpisode }

extension LandscapeVerticalGestureLabel on LandscapeVerticalGesture {
  String get label => switch (this) {
    LandscapeVerticalGesture.brightnessVolume => '亮度/音量',
    LandscapeVerticalGesture.swipeEpisode => '上下切集',
  };
}

const List<LandscapeVerticalGesture> kLandscapeVerticalGestureOptions =
    <LandscapeVerticalGesture>[
      LandscapeVerticalGesture.brightnessVolume,
      LandscapeVerticalGesture.swipeEpisode,
    ];

const LandscapeVerticalGesture kDefaultLandscapeVerticalGesture =
    LandscapeVerticalGesture.brightnessVolume;

final ValueNotifier<LandscapeVerticalGesture> landscapeVerticalGestureNotifier =
    ValueNotifier<LandscapeVerticalGesture>(kDefaultLandscapeVerticalGesture);

LandscapeVerticalGesture landscapeVerticalGestureFromName(String? name) {
  for (final LandscapeVerticalGesture mode
      in LandscapeVerticalGesture.values) {
    if (mode.name == name) return mode;
  }
  return kDefaultLandscapeVerticalGesture;
}

/// 控制栏自动隐藏延时（秒，issue #181）：按输入方式分两份偏好——
/// 手机档（短边 <600 的 Android/iOS，与播放页分支判定一致）默认 2 秒，
/// 桌面档默认 3 秒；桌面小窗是鼠标窗口，并入桌面档（小窗移出区域时
/// 立即渐隐由播放页小窗逻辑处理，不另设档位）。两档共用同一组
/// 1/2/3 秒档位，设置页只展示当前设备分支那一项。
/// 仅本地偏好，不进 WebDAV 同步；档位外脏值回落各自默认。
const int kDefaultMobileControlsHideSeconds = 2;
const int kDefaultDesktopControlsHideSeconds = 3;
const List<int> kControlsHideOptions = <int>[1, 2, 3];

final ValueNotifier<int> mobileControlsHideSecondsNotifier =
    ValueNotifier<int>(kDefaultMobileControlsHideSeconds);
final ValueNotifier<int> desktopControlsHideSecondsNotifier =
    ValueNotifier<int>(kDefaultDesktopControlsHideSeconds);

/// 设置页与播放页内弹层的档位文案。
String controlsHideLabel(int seconds) => '$seconds 秒';

int controlsHideFromValue(int? seconds, int fallback) {
  return seconds != null && kControlsHideOptions.contains(seconds)
      ? seconds
      : fallback;
}

/// 视频兼容输出（issue #150）：开启后播放器视频输出走 SurfaceTexture
/// 分支，绕开部分盒子 HEVC 硬解向 ImageReader Surface 分配缓冲失败
/// 而回退软解的问题。默认关；名单设备首次启动自动开启（见
/// [autoEnableSurfaceTextureCompatIfNeeded]），用户手动选过以手动为准。
final ValueNotifier<bool> surfaceTextureCompatNotifier =
    ValueNotifier<bool>(false);

/// 全屏播放时右上角显示北京时间（issue #202），默认关闭。
/// 仅本地偏好，不进 WebDAV 同步；当前只在 Android 设置页提供入口。
final ValueNotifier<bool> fullscreenClockNotifier = ValueNotifier<bool>(false);

/// 用户是否已经有过明确选择（手动切过开关）：决定探测能否自动开启。
bool _surfaceTextureCompatConfigured = false;

const String _kRateKey = 'playback.rate.v1';
const String _kAutoPlayKey = 'playback.autoPlay.v1';
const String _kDefinitionKey = 'playback.definition.v1';
const String _windowsPreloadKey = 'playback.windowsPreload.v1';
const String _kDesktopVolumeKey = 'playback.desktopVolume.v1';
const String _kDesktopMutedKey = 'playback.desktopMuted.v1';
const String _kDesktopLastNonZeroVolumeKey =
    'playback.desktopLastNonZeroVolume.v1';
// 兼容早期仅 Windows 版本写过的 key：读取时回退，写入统一写新 key。
const String _kLegacyWindowsVolumeKey = 'playback.windowsVolume.v1';
const String _kLegacyWindowsMutedKey = 'playback.windowsMuted.v1';
const String _kSurfaceCompatKey = 'playback.surfaceTextureCompat.v1';
const String _kFullscreenClockKey = 'playback.fullscreenClock.v1';
const String _kPortraitControlsKey = 'playback.portraitControls.v1';
const String _kLandscapeGestureKey = 'playback.landscapeVerticalGesture.v1';
const String _kMobileControlsHideKey = 'playback.controlsHide.mobile.v1';
const String _kDesktopControlsHideKey = 'playback.controlsHide.desktop.v1';
const String _kSrModeKey = 'playback.superResolutionMode.v1';
const String _kSrTierKey = 'playback.superResolutionTier.v1';
bool windowsPreloadEnabled = true;

/// 桌面端（Windows / macOS / Linux）全局播放音量默认值（0.0–1.0，对应播放器 0–100）。
const double kDefaultDesktopVolume = 1.0;

/// 音量不高于该阈值时按静音处理（与播放页滑杆判定一致）。
const double kDesktopVolumeMuteThreshold = 0.01;

/// 无有效历史非零音量时，取消静音的兜底音量。
const double kDesktopUnmuteFallbackVolume = 0.5;

/// 是否为使用应用内全局音量的桌面平台（Windows / macOS / Linux）。
///
/// 使用 [defaultTargetPlatform] 便于 widget 测试通过 override 覆盖各平台。
bool get isDesktopAudioPlatform =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.linux;

/// 桌面端全局音频状态：音量、静音与上次非零音量作为一个原子值对象，
/// 避免同时更新时触发多次通知产生短暂撕裂态。
@immutable
class DesktopAudioState {
  const DesktopAudioState({
    this.volume = kDefaultDesktopVolume,
    this.muted = false,
    this.lastNonZeroVolume = kDefaultDesktopVolume,
  });

  final double volume;
  final bool muted;

  /// 最近一次有效的非零音量（> [kDesktopVolumeMuteThreshold]）：
  /// 拖到 0 或点击静音时保留它，取消静音时恢复到该值；仅无有效历史值时
  /// 回落到 [kDesktopUnmuteFallbackVolume]。
  final double lastNonZeroVolume;

  /// 下发给底层播放器的目标音量（0–100）。
  double get effectivePlayerVolume => muted ? 0.0 : volume * 100;

  /// 取消静音时应恢复到的目标音量（0.0–1.0）。
  double get unmuteTargetVolume {
    if (volume.isFinite && volume > kDesktopVolumeMuteThreshold) {
      return volume.clamp(0.0, 1.0).toDouble();
    }
    if (lastNonZeroVolume.isFinite &&
        lastNonZeroVolume > kDesktopVolumeMuteThreshold) {
      return lastNonZeroVolume.clamp(0.0, 1.0).toDouble();
    }
    return kDesktopUnmuteFallbackVolume;
  }

  @override
  bool operator ==(Object other) =>
      other is DesktopAudioState &&
      other.volume == volume &&
      other.muted == muted &&
      other.lastNonZeroVolume == lastNonZeroVolume;

  @override
  int get hashCode => Object.hash(volume, muted, lastNonZeroVolume);
}

/// 桌面端（Windows / macOS / Linux）全局播放音量与静音态：
/// 跨剧、跨页（含看剧信息流）与重启后沿用；移动端不读写该值。
final ValueNotifier<DesktopAudioState> desktopAudioNotifier =
    ValueNotifier<DesktopAudioState>(const DesktopAudioState());

Future<void>? _desktopAudioSaveInFlight;
bool _desktopAudioSaveDirty = false;

double? _parseStoredDesktopVolume(Object? raw) {
  if (raw is! num) return null;
  final double value = raw.toDouble();
  if (!value.isFinite || value < 0.0 || value > 1.0) return null;
  return value;
}

/// 超分偏好字符串 key（默认关闭、性能档）；枚举解析在 `player/super_resolution.dart`。
final ValueNotifier<String> superResolutionModeNotifier = ValueNotifier<String>(
  'off',
);
final ValueNotifier<String> superResolutionTierNotifier = ValueNotifier<String>(
  'performance',
);

/// 桌面端下一集预加载：只用 desktop 播放链路，设置页按平台展示。
/// 非 Windows（macOS）不读该值，保持播放页原有行为。
Future<void> saveWindowsPreload(bool enabled) async {
  windowsPreloadEnabled = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_windowsPreloadKey, enabled);
  } catch (_) {
    // 落盘失败时仍沿用本次选择。
  }
}

/// 本地默认倍速；1.0 表示原速。
const double kDefaultPlaybackRate = 1.0;

/// 可选倍速档位：播放页倍速面板与设置页「默认倍速」共用，避免两处漂移。
const List<double> kPlaybackRateOptions = <double>[
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  2.0,
  2.5,
  3.0,
  4.0,
  5.0,
  6.0,
];

/// 可选的默认清晰度档位；空串代表「自动」。
const List<String> kPlaybackDefinitionOptions = <String>[
  '',
  '1080p',
  '720p',
  '540p',
];

/// 档位在设置页上的显示文案。
String playbackDefinitionLabel(String definition) {
  return definition.isEmpty ? '自动' : definition;
}

/// 启动时恢复上次的播放偏好（在 runApp 前调用）。
///
/// SharedPreferences 不可用（widget 测试 / 插件未注册）时降级为默认值，
/// 接口行为一致。
Future<void> loadPlaybackPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final double? rate = prefs.getDouble(_kRateKey);
    windowsPreloadEnabled = prefs.getBool(_windowsPreloadKey) ?? true;
    autoPlayNotifier.value = prefs.getBool(_kAutoPlayKey) ?? true;
    fullscreenClockNotifier.value =
        prefs.getBool(_kFullscreenClockKey) ?? false;
    preferredDefinitionNotifier.value =
        prefs.getString(_kDefinitionKey) ?? '';
    portraitControlsModeNotifier.value = portraitControlsModeFromName(
      prefs.getString(_kPortraitControlsKey),
    );
    landscapeVerticalGestureNotifier.value = landscapeVerticalGestureFromName(
      prefs.getString(_kLandscapeGestureKey),
    );
    mobileControlsHideSecondsNotifier.value = controlsHideFromValue(
      prefs.getInt(_kMobileControlsHideKey),
      kDefaultMobileControlsHideSeconds,
    );
    desktopControlsHideSecondsNotifier.value = controlsHideFromValue(
      prefs.getInt(_kDesktopControlsHideKey),
      kDefaultDesktopControlsHideSeconds,
    );
    final Object? surfaceCompat = prefs.get(_kSurfaceCompatKey);
    if (surfaceCompat is bool) {
      _surfaceTextureCompatConfigured = true;
      surfaceTextureCompatNotifier.value = surfaceCompat;
    } else {
      // 没存过（或存的是脏值）：不算用户选过，允许名单探测自动开启。
      _surfaceTextureCompatConfigured = false;
      surfaceTextureCompatNotifier.value = false;
    }
    if (rate != null && rate > 0) {
      playbackRateNotifier.value = rate;
    }
    if (isDesktopAudioPlatform) {
      final Object? rawVolume = prefs.containsKey(_kDesktopVolumeKey)
          ? prefs.get(_kDesktopVolumeKey)
          : prefs.get(_kLegacyWindowsVolumeKey);
      final double normalizedVolume =
          _parseStoredDesktopVolume(rawVolume) ?? kDefaultDesktopVolume;
      final Object? rawMuted = prefs.containsKey(_kDesktopMutedKey)
          ? prefs.get(_kDesktopMutedKey)
          : prefs.get(_kLegacyWindowsMutedKey);
      final bool savedMuted = rawMuted is bool ? rawMuted : false;
      final double? savedLastNonZero = _parseStoredDesktopVolume(
        prefs.get(_kDesktopLastNonZeroVolumeKey),
      );
      final double normalizedLastNonZero;
      if (savedLastNonZero != null &&
          savedLastNonZero > kDesktopVolumeMuteThreshold) {
        normalizedLastNonZero = savedLastNonZero;
      } else if (normalizedVolume > kDesktopVolumeMuteThreshold) {
        normalizedLastNonZero = normalizedVolume;
      } else {
        normalizedLastNonZero = kDesktopUnmuteFallbackVolume;
      }
      desktopAudioNotifier.value = DesktopAudioState(
        volume: normalizedVolume,
        muted: savedMuted || normalizedVolume <= kDesktopVolumeMuteThreshold,
        lastNonZeroVolume: normalizedLastNonZero,
      );
    } else {
      desktopAudioNotifier.value = const DesktopAudioState();
    }
    if (superResolutionSupported) {
      final SuperResolutionMode mode = SuperResolutionMode.fromStorage(
        prefs.getString(_kSrModeKey),
      );
      final bool modeAvailable =
          mode == SuperResolutionMode.off ||
          superResolutionModeSupportedForPlatform(defaultTargetPlatform, mode);
      superResolutionModeNotifier.value = modeAvailable
          ? mode.storageValue
          : SuperResolutionMode.off.storageValue;
      superResolutionTierNotifier.value = SuperResolutionTier.fromStorage(
        prefs.getString(_kSrTierKey),
      ).storageValue;
    } else {
      superResolutionModeNotifier.value = 'off';
      superResolutionTierNotifier.value = 'performance';
    }
  } catch (_) {
    playbackRateNotifier.value = kDefaultPlaybackRate;
    autoPlayNotifier.value = true;
    fullscreenClockNotifier.value = false;
    preferredDefinitionNotifier.value = '';
    portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
    landscapeVerticalGestureNotifier.value = kDefaultLandscapeVerticalGesture;
    mobileControlsHideSecondsNotifier.value =
        kDefaultMobileControlsHideSeconds;
    desktopControlsHideSecondsNotifier.value =
        kDefaultDesktopControlsHideSeconds;
    _surfaceTextureCompatConfigured = false;
    surfaceTextureCompatNotifier.value = false;
    superResolutionModeNotifier.value = 'off';
    superResolutionTierNotifier.value = 'performance';
    desktopAudioNotifier.value = const DesktopAudioState();
  }
}

/// 更新桌面端全局音量与静音态并串行落盘（尾合并，避免滑杆拖动并发写盘）。
///
/// - 当 [volume] 大于静音阈值且 [rememberNonZero] 为 true 时，同步更新
///   `lastNonZeroVolume`；拖到 0 静音或仅切静音态时保留上次非零音量。
/// - 滑杆连续拖动期间可将 [rememberNonZero] 设为 false，待松手若停在非零
///   音量再提交，避免从 30% 拖到 0% 途中被极小中间帧覆盖。
/// - 非桌面平台为空操作，不改动全局状态也不写盘。
Future<void> saveDesktopAudioState({
  double? volume,
  bool? muted,
  double? lastNonZeroVolume,
  bool rememberNonZero = true,
}) {
  if (!isDesktopAudioPlatform) {
    return Future<void>.value();
  }
  final DesktopAudioState current = desktopAudioNotifier.value;
  final double nextVolume = (volume != null && volume.isFinite)
      ? volume.clamp(0.0, 1.0).toDouble()
      : current.volume;
  final bool nextMuted = muted ?? current.muted;
  double nextLastNonZero = current.lastNonZeroVolume;
  if (lastNonZeroVolume != null &&
      lastNonZeroVolume.isFinite &&
      lastNonZeroVolume > kDesktopVolumeMuteThreshold) {
    nextLastNonZero = lastNonZeroVolume.clamp(0.0, 1.0).toDouble();
  } else if (rememberNonZero &&
      !nextMuted &&
      nextVolume > kDesktopVolumeMuteThreshold) {
    nextLastNonZero = nextVolume;
  }
  if (!nextLastNonZero.isFinite ||
      nextLastNonZero <= kDesktopVolumeMuteThreshold) {
    nextLastNonZero = kDesktopUnmuteFallbackVolume;
  }
  desktopAudioNotifier.value = DesktopAudioState(
    volume: nextVolume,
    muted: nextMuted,
    lastNonZeroVolume: nextLastNonZero,
  );
  return _enqueueDesktopAudioPersist();
}

/// 切换桌面端全局静音状态：
/// - 静音时保留当前有效非零音量；
/// - 取消静音时恢复到 `lastNonZeroVolume`（无有效历史值时兜底 50%）。
Future<void> toggleDesktopMute() {
  if (!isDesktopAudioPlatform) {
    return Future<void>.value();
  }
  final DesktopAudioState current = desktopAudioNotifier.value;
  if (current.muted) {
    final double restored = current.unmuteTargetVolume;
    return saveDesktopAudioState(
      volume: restored,
      muted: false,
      lastNonZeroVolume: restored,
    );
  }
  final double remembered = current.volume > kDesktopVolumeMuteThreshold
      ? current.volume
      : current.lastNonZeroVolume;
  return saveDesktopAudioState(
    volume: current.volume,
    muted: true,
    lastNonZeroVolume: remembered,
  );
}

Future<void> _enqueueDesktopAudioPersist() {
  _desktopAudioSaveDirty = true;
  final Future<void>? existing = _desktopAudioSaveInFlight;
  if (existing != null) {
    return existing;
  }
  final Future<void> task = _flushDesktopAudioPersist();
  _desktopAudioSaveInFlight = task;
  return task;
}

Future<void> _flushDesktopAudioPersist() async {
  try {
    while (_desktopAudioSaveDirty) {
      _desktopAudioSaveDirty = false;
      final DesktopAudioState snapshot = desktopAudioNotifier.value;
      try {
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        await prefs.setDouble(_kDesktopVolumeKey, snapshot.volume);
        await prefs.setBool(_kDesktopMutedKey, snapshot.muted);
        await prefs.setDouble(
          _kDesktopLastNonZeroVolumeKey,
          snapshot.lastNonZeroVolume,
        );
      } catch (_) {
        // 落盘失败不影响本次播放，内存态已更新。
      }
    }
  } finally {
    _desktopAudioSaveInFlight = null;
  }
}

/// 记住超分模式选择（仅支持超分的平台消费）。
Future<void> saveSuperResolutionMode(String mode) async {
  final SuperResolutionMode parsed = SuperResolutionMode.fromStorage(mode);
  final bool available =
      superResolutionSupported &&
      (parsed == SuperResolutionMode.off ||
          superResolutionModeSupportedForPlatform(
            defaultTargetPlatform,
            parsed,
          ));
  if (!available) {
    superResolutionModeNotifier.value = 'off';
    return;
  }
  superResolutionModeNotifier.value = parsed.storageValue;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSrModeKey, parsed.storageValue);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住超分档位（performance / quality）。
Future<void> saveSuperResolutionTier(String tier) async {
  if (!superResolutionSupported) {
    superResolutionTierNotifier.value = 'performance';
    return;
  }
  final SuperResolutionTier parsed = SuperResolutionTier.fromStorage(tier);
  superResolutionTierNotifier.value = parsed.storageValue;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSrTierKey, parsed.storageValue);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住用户新选的倍速：更新全局状态并落盘，失败只影响下次启动的恢复。
Future<void> savePlaybackRate(double rate) async {
  if (rate <= 0) {
    return;
  }
  playbackRateNotifier.value = rate;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kRateKey, rate);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住自动连播开关。
Future<void> saveAutoPlay(bool enabled) async {
  autoPlayNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoPlayKey, enabled);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住全屏北京时间开关；落盘失败仍沿用本次选择。
Future<void> saveFullscreenClock(bool enabled) async {
  fullscreenClockNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFullscreenClockKey, enabled);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住竖屏单击行为；落盘失败仍沿用本次选择。
Future<void> savePortraitControlsMode(PortraitControlsMode mode) async {
  portraitControlsModeNotifier.value = mode;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPortraitControlsKey, mode.name);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住横屏上下滑动行为；落盘失败仍沿用本次选择。
Future<void> saveLandscapeVerticalGesture(LandscapeVerticalGesture mode) async {
  landscapeVerticalGestureNotifier.value = mode;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLandscapeGestureKey, mode.name);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住手机档控制栏自动隐藏延时；档位外的值忽略，落盘失败仍沿用本次选择。
Future<void> saveMobileControlsHideSeconds(int seconds) =>
    _saveControlsHideSeconds(
      notifier: mobileControlsHideSecondsNotifier,
      key: _kMobileControlsHideKey,
      seconds: seconds,
    );

/// 记住桌面档控制栏自动隐藏延时（桌面窗口与小窗共用）。
Future<void> saveDesktopControlsHideSeconds(int seconds) =>
    _saveControlsHideSeconds(
      notifier: desktopControlsHideSecondsNotifier,
      key: _kDesktopControlsHideKey,
      seconds: seconds,
    );

Future<void> _saveControlsHideSeconds({
  required ValueNotifier<int> notifier,
  required String key,
  required int seconds,
}) async {
  if (!kControlsHideOptions.contains(seconds)) {
    return;
  }
  notifier.value = seconds;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, seconds);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住默认清晰度；空串表示自动。
Future<void> savePreferredDefinition(String definition) async {
  preferredDefinitionNotifier.value = definition;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDefinitionKey, definition);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住视频兼容输出选择（issue #150）：手动选过即作准，
/// 落盘失败时内存值仍生效，仅下次启动回落默认。
Future<void> saveSurfaceTextureCompat(bool enabled) async {
  surfaceTextureCompatNotifier.value = enabled;
  _surfaceTextureCompatConfigured = true;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSurfaceCompatKey, enabled);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 名单设备首次自动开启视频兼容输出（issue #150）。
///
/// 用户从未手动选过、且原生探测命中名单机型时才自动开启，
/// 与「电视遥控模式」的自动开启同一先例：手动选择永远优先，
/// 普通设备不写任何偏好。探测函数可注入以便单测。
Future<void> autoEnableSurfaceTextureCompatIfNeeded({
  Future<bool> Function()? knownDeviceDetector,
}) async {
  if (_surfaceTextureCompatConfigured) {
    return;
  }
  final Future<bool> Function() detect =
      knownDeviceDetector ?? detectSurfaceCompatDevice;
  if (await detect()) {
    await saveSurfaceTextureCompat(true);
  }
}
