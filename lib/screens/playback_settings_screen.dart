import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state/boss_key_prefs.dart';
import '../app_state/danmaku_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../player/super_resolution.dart';
import '../services/device_profile.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/boss_key_capture_dialog.dart';
import '../widgets/danmaku_settings_common.dart';
import '../widgets/duo_layout.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// 打开「播放设置」页（设置页入口）。
Future<void> openPlaybackSettings(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const PlaybackSettingsScreen(),
    ),
  );
}

/// 播放设置：把播放页里分散的手势 / 弹层开关集中到设置页。
///
/// 全部走 `app_state` 的全局 notifier（与播放页同一份），改动即时生效
/// 并在下次启动沿用；不在这里复制播放页的运行时状态。
class PlaybackSettingsScreen extends StatefulWidget {
  const PlaybackSettingsScreen({super.key});

  @override
  State<PlaybackSettingsScreen> createState() => _PlaybackSettingsScreenState();
}

class _PlaybackSettingsScreenState extends State<PlaybackSettingsScreen> {
  /// 桌面预加载开关是普通全局布尔（播放页直接读），本地留一份用于重绘。
  bool _preloadEnabled = windowsPreloadEnabled;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.page,
      body: AmbientGlow(child: AdaptivePage(child: Builder(builder: _buildContent))),
    );
  }

  /// 边距按 [AdaptivePage] 扣除安全区后的宽度算，因此放在它之下构建。
  Widget _buildContent(BuildContext context) {
    final double horizontal = horizontalFormPadding(context);
    // 控制栏隐藏的分支判定与播放页的手机判定镜像（issue #181）：
    // 手机（Android/iOS 且短边 <600）看手机档，其余（含平板、电视、
    // 桌面与小窗）看桌面档；两行永远不同框，标题统一不带范围词。
    // iPhone Duo 的内屏短边 669pt，但播放页把它算作手机，这里跟着算。
    final bool isMobileBranch =
        ((defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS) &&
            MediaQuery.sizeOf(context).shortestSide < 600) ||
        isIPhoneDuo(context);
    return Column(
      children: <Widget>[
        const PageHeader(title: '播放设置'),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
            children: <Widget>[
              const SettingsSectionTitle(text: '播放习惯'),
              SettingsGroup(
                children: <Widget>[
                  ValueListenableBuilder<double>(
                    valueListenable: playbackRateNotifier,
                    builder:
                        (
                          BuildContext context,
                          double rate,
                          Widget? child,
                        ) {
                          return SettingTile(
                            icon: Icons.speed_rounded,
                            title: '默认倍速',
                            value: _rateText(rate),
                            onTap: () => _pickRate(context, rate),
                          );
                        },
                  ),
                  ValueListenableBuilder<String>(
                    valueListenable: preferredDefinitionNotifier,
                    builder:
                        (
                          BuildContext context,
                          String definition,
                          Widget? child,
                        ) {
                          return SettingTile(
                            icon: Icons.hd_outlined,
                            title: '默认清晰度',
                            value: playbackDefinitionLabel(definition),
                            onTap: () =>
                                _pickDefinition(context, definition),
                          );
                        },
                  ),
                  // 竖屏单击行为只在手机端生效，桌面展示会误导
                  // （与下一集预加载的 Windows-only 同一约定）。
                  if (Platform.isAndroid || Platform.isIOS)
                    ValueListenableBuilder<PortraitControlsMode>(
                      valueListenable: portraitControlsModeNotifier,
                      builder:
                          (
                            BuildContext context,
                            PortraitControlsMode mode,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.touch_app_rounded,
                              title: '竖屏控制栏',
                              value: mode.label,
                              onTap: () =>
                                  _pickPortraitControls(context, mode),
                            );
                          },
                    ),
                  // 横屏上下滑动只在手机端生效（issue #175）；竖屏
                  // 控制栏与本项同为移动端专属，桌面不展示。
                  if (Platform.isAndroid || Platform.isIOS)
                    ValueListenableBuilder<LandscapeVerticalGesture>(
                      valueListenable: landscapeVerticalGestureNotifier,
                      builder:
                          (
                            BuildContext context,
                            LandscapeVerticalGesture mode,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.swap_vert_rounded,
                              title: '横屏上下滑动',
                              value: mode.label,
                              onTap: () =>
                                  _pickLandscapeGesture(context, mode),
                            );
                          },
                    ),
                  // 控制栏自动隐藏：按设备分支只展示一项（issue #181）。
                  if (isMobileBranch)
                    ValueListenableBuilder<int>(
                      valueListenable: mobileControlsHideSecondsNotifier,
                      builder:
                          (
                            BuildContext context,
                            int seconds,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.timer_outlined,
                              title: '控制栏自动隐藏',
                              value: controlsHideLabel(seconds),
                              onTap: () =>
                                  _pickMobileControlsHide(context, seconds),
                            );
                          },
                    ),
                  if (!isMobileBranch)
                    ValueListenableBuilder<int>(
                      valueListenable: desktopControlsHideSecondsNotifier,
                      builder:
                          (
                            BuildContext context,
                            int seconds,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.timer_outlined,
                              title: '控制栏自动隐藏',
                              value: controlsHideLabel(seconds),
                              onTap: () => _pickDesktopControlsHide(
                                context,
                                seconds,
                              ),
                            );
                          },
                    ),
                  // 全屏北京时间（issue #202）：issue 只提 Android，其它平台
                  // 顶栏/系统栏形态不同，先只在 Android 提供开关。
                  // 用 defaultTargetPlatform 与视频兼容输出一致，测试可覆盖。
                  if (defaultTargetPlatform == TargetPlatform.android)
                    ValueListenableBuilder<bool>(
                      valueListenable: fullscreenClockNotifier,
                      builder:
                          (
                            BuildContext context,
                            bool enabled,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.schedule_rounded,
                              title: '全屏显示北京时间',
                              trailing: Switch(
                                value: enabled,
                                onChanged: (bool value) => unawaited(
                                  saveFullscreenClock(value),
                                ),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            );
                          },
                    ),
                  ValueListenableBuilder<bool>(
                    valueListenable: autoPlayNotifier,
                    builder:
                        (
                          BuildContext context,
                          bool enabled,
                          Widget? child,
                        ) {
                          return SettingTile(
                            icon: Icons.playlist_play_rounded,
                            title: '自动连播下一集',
                            showDivider: false,
                            trailing: Switch(
                              value: enabled,
                              onChanged: (bool value) =>
                                  saveAutoPlay(value),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          );
                        },
                  ),
                ],
              ),
              // 控制栏隐藏的条件脚注（issue #181）：手机竖屏常显档时
              // 手机档不生效（横屏仍生效，不置灰该行）；桌面端说明
              // 小窗共用桌面档且移出小窗时立即隐藏。
              if (isMobileBranch)
                ValueListenableBuilder<PortraitControlsMode>(
                  valueListenable: portraitControlsModeNotifier,
                  builder:
                      (
                        BuildContext context,
                        PortraitControlsMode mode,
                        Widget? child,
                      ) {
                        if (mode != PortraitControlsMode.alwaysVisible) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text(
                            '竖屏控制栏为「常显」时，此设置不生效（横屏时仍生效）。',
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.5,
                              color: context.colors.textTertiary,
                            ),
                          ),
                        );
                      },
                ),
              if (!isMobileBranch &&
                  (Platform.isWindows || Platform.isMacOS))
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text(
                    '桌面窗口与小窗共用此设置；鼠标移出小窗窗口时，控制层会立即隐藏。',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: context.colors.textTertiary,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              // 下一集预加载只在桌面播放链路生效，移动端展示会误导。
              if (Platform.isWindows) ...<Widget>[
                const SizedBox(height: 16),
                const SettingsSectionTitle(text: '画面与性能'),
                SettingsGroup(
                  children: <Widget>[
                    SettingTile(
                      icon: Icons.bolt_rounded,
                      title: '提前准备下一集',
                      showDivider: false,
                      trailing: Switch(
                        value: _preloadEnabled,
                        onChanged: (bool value) {
                          setState(() => _preloadEnabled = value);
                          saveWindowsPreload(value);
                        },
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ],
              // 超分辨率设置只在 superResolutionSupported 支持的平台成立（issue #141）
              if (superResolutionSupported) ...<Widget>[
                if (Platform.isWindows)
                  const SizedBox(height: 12)
                else ...<Widget>[
                  const SizedBox(height: 16),
                  const SettingsSectionTitle(text: '画面与性能'),
                ],
                const _SuperResolutionPrefsGroup(),
                const SizedBox(height: 12),
                Text(
                  '播放页里的超分入口与这里共用同一份设置，改任意一处都会同步。',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: context.colors.textTertiary,
                  ),
                ),
              ],
              // 老板键只在桌面窗口体系成立（全局热键 + 隐藏窗口），
              // 移动端没有窗口可藏，展示会误导。用 defaultTargetPlatform
              // 与播放页判定一致，widget 测试可覆盖为桌面。
              if (defaultTargetPlatform == TargetPlatform.windows ||
                  defaultTargetPlatform == TargetPlatform.macOS ||
                  defaultTargetPlatform == TargetPlatform.linux) ...<Widget>[
                const SizedBox(height: 16),
                const SettingsSectionTitle(text: '老板键'),
                SettingsGroup(
                  children: <Widget>[
                    ValueListenableBuilder<bool>(
                      valueListenable: bossKeyEnabledNotifier,
                      builder:
                          (
                            BuildContext context,
                            bool enabled,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.visibility_off_rounded,
                              title: '老板键',
                              trailing: Switch(
                                value: enabled,
                                onChanged: (bool value) =>
                                    saveBossKeyEnabled(value),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            );
                          },
                    ),
                    ValueListenableBuilder<BossKeyCombo>(
                      valueListenable: bossKeyComboNotifier,
                      builder:
                          (
                            BuildContext context,
                            BossKeyCombo combo,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.keyboard_rounded,
                              title: '组合键',
                              value: combo.label,
                              onTap: () async {
                                final BossKeyCombo? picked =
                                    await showBossKeyCaptureDialog(context);
                                if (picked != null) {
                                  await saveBossKeyCombo(picked);
                                }
                              },
                            );
                          },
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: bossAutoStopNotifier,
                      builder:
                          (
                            BuildContext context,
                            bool enabled,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.pause_circle_outline_rounded,
                              title: '隐藏时自动暂停',
                              showDivider: false,
                              trailing: Switch(
                                value: enabled,
                                onChanged: (bool value) =>
                                    saveBossAutoStop(value),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            );
                          },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '播放时按上面设置的组合键立即隐藏窗口，再按一次恢复并继续播放；小窗模式下同样有效。',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: context.colors.textTertiary,
                  ),
                ),
              ],
              // 视频兼容输出只在 Android 上有意义（issue #150）：
              // 桌面与 iOS 没有该引擎分支的适用场景，展示只会误导。
              // 用 defaultTargetPlatform 与视频输出层口径一致；
              // widget 测试默认报 Android，开关交互可测。
              if (defaultTargetPlatform == TargetPlatform.android) ...<
                Widget
              >[
                const SizedBox(height: 16),
                const SettingsSectionTitle(text: '画面与性能'),
                SettingsGroup(
                  children: <Widget>[
                    ValueListenableBuilder<bool>(
                      valueListenable: surfaceTextureCompatNotifier,
                      builder:
                          (
                            BuildContext context,
                            bool enabled,
                            Widget? child,
                          ) {
                            return SettingTile(
                              icon: Icons.video_settings_rounded,
                              title: '视频兼容输出',
                              showDivider: false,
                              trailing: Switch(
                                value: enabled,
                                onChanged: (bool value) {
                                  unawaited(
                                    saveSurfaceTextureCompat(value),
                                  );
                                  unawaited(applySurfaceCompat(value));
                                },
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            );
                          },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '部分电视盒子播放高清视频卡顿时可开启；已确认的问题机型会自动开启。修改后下次打开播放器生效。',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.5,
                    color: context.colors.textTertiary,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const SettingsSectionTitle(text: '弹幕'),
              const _DanmakuPrefsGroup(),
              const SizedBox(height: 12),
              Text(
                '播放页里的同名开关与这里共用同一份设置，改任意一处都会同步。',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: context.colors.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickRate(BuildContext context, double current) {
    return _pickOption<double>(
      context,
      title: '默认倍速',
      options: kPlaybackRateOptions,
      selected: current,
      labelOf: _rateText,
      onPick: (double rate) => savePlaybackRate(rate),
    );
  }

  Future<void> _pickPortraitControls(
    BuildContext context,
    PortraitControlsMode current,
  ) {
    return _pickOption<PortraitControlsMode>(
      context,
      title: '竖屏控制栏',
      options: kPortraitControlsModeOptions,
      selected: current,
      labelOf: (PortraitControlsMode mode) => mode.label,
      onPick: (PortraitControlsMode mode) =>
          savePortraitControlsMode(mode),
    );
  }

  Future<void> _pickLandscapeGesture(
    BuildContext context,
    LandscapeVerticalGesture current,
  ) {
    return _pickOption<LandscapeVerticalGesture>(
      context,
      title: '横屏上下滑动',
      options: kLandscapeVerticalGestureOptions,
      selected: current,
      labelOf: (LandscapeVerticalGesture mode) => mode.label,
      onPick: (LandscapeVerticalGesture mode) =>
          saveLandscapeVerticalGesture(mode),
    );
  }

  Future<void> _pickMobileControlsHide(BuildContext context, int current) {
    return _pickOption<int>(
      context,
      title: '控制栏自动隐藏',
      options: kControlsHideOptions,
      selected: current,
      labelOf: controlsHideLabel,
      onPick: (int seconds) => saveMobileControlsHideSeconds(seconds),
    );
  }

  Future<void> _pickDesktopControlsHide(BuildContext context, int current) {
    return _pickOption<int>(
      context,
      title: '控制栏自动隐藏',
      options: kControlsHideOptions,
      selected: current,
      labelOf: controlsHideLabel,
      onPick: (int seconds) => saveDesktopControlsHideSeconds(seconds),
    );
  }

  Future<void> _pickDefinition(BuildContext context, String current) {
    return _pickOption<String>(
      context,
      title: '默认清晰度',
      options: kPlaybackDefinitionOptions,
      selected: current,
      labelOf: playbackDefinitionLabel,
      onPick: (String definition) =>
          savePreferredDefinition(definition),
    );
  }
}

/// 倍速文案：整数档显示 `1x`，半档显示 `0.75x`。
String _rateText(double rate) {
  final String text = rate == rate.roundToDouble()
      ? rate.toStringAsFixed(0)
      : '$rate';
  return '${text}x';
}

/// 弹幕偏好：开关 + 字号 / 速度 / 位置（与播放页面板同一份数据）。
class _DanmakuPrefsGroup extends StatelessWidget {
  const _DanmakuPrefsGroup();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SettingsGroup(
      children: <Widget>[
        ValueListenableBuilder<bool>(
          valueListenable: danmakuEnabledNotifier,
          builder: (BuildContext context, bool enabled, Widget? child) {
            return SettingTile(
              icon: Icons.subtitles_outlined,
              title: '显示弹幕',
              showDivider: false,
              trailing: Switch(
                value: enabled,
                onChanged: (bool value) => saveDanmakuEnabled(value),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            );
          },
        ),
        ValueListenableBuilder<DanmakuSettings>(
          valueListenable: danmakuSettingsNotifier,
          builder: (BuildContext context, DanmakuSettings settings, _) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _PrefLabel(text: '字号', colors: colors),
                  _ChoiceRow<double>(
                    choices: kMobileDanmakuSizes,
                    selected: settings.fontSize,
                    onSelected: (double value) => applyDanmakuSettings(
                      settings.copyWith(fontSize: value),
                    ),
                  ),
                  _PrefLabel(text: '滚动速度', colors: colors),
                  _ChoiceRow<int>(
                    choices: kMobileDanmakuSpeeds,
                    selected: settings.travel.inMilliseconds,
                    onSelected: (int value) => applyDanmakuSettings(
                      settings.copyWith(travel: Duration(milliseconds: value)),
                    ),
                  ),
                  _PrefLabel(text: '出现位置', colors: colors),
                  _ChoiceRow<DanmakuArea>(
                    choices: kDanmakuAreas,
                    selected: settings.area,
                    onSelected: (DanmakuArea value) => applyDanmakuSettings(
                      settings.copyWith(area: value),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// 超分偏好：模式 / 档位（与播放页超分弹窗同一份数据）。
class _SuperResolutionPrefsGroup extends StatelessWidget {
  const _SuperResolutionPrefsGroup();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return ValueListenableBuilder<String>(
      valueListenable: superResolutionModeNotifier,
      builder: (BuildContext context, String modeValue, _) {
        final SuperResolutionMode storedMode = SuperResolutionMode.fromStorage(
          modeValue,
        );
        return ValueListenableBuilder<String>(
          valueListenable: superResolutionTierNotifier,
          builder: (BuildContext context, String tierValue, _) {
            final SuperResolutionTier selectedTier =
                SuperResolutionTier.fromStorage(tierValue);
            final List<SuperResolutionMode> modes = <SuperResolutionMode>[
              SuperResolutionMode.off,
              for (final SuperResolutionMode mode in SuperResolutionMode.values)
                if (mode != SuperResolutionMode.off &&
                    superResolutionModeSupportedForPlatform(
                      defaultTargetPlatform,
                      mode,
                    ))
                  mode,
            ];
            final SuperResolutionMode selectedMode = modes.contains(storedMode)
                ? storedMode
                : SuperResolutionMode.off;
            return SettingsGroup(
              children: <Widget>[
                SettingTile(
                  icon: Icons.auto_awesome_rounded,
                  title: '超分辨率',
                  showDivider: false,
                  trailing: Text(
                    selectedMode.label,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _PrefLabel(text: '模式', colors: colors),
                      _ChoiceGrid<SuperResolutionMode>(
                        choices: <({String label, SuperResolutionMode value})>[
                          for (final SuperResolutionMode mode in modes)
                            (label: mode.label, value: mode),
                        ],
                        selected: selectedMode,
                        onSelected: (SuperResolutionMode mode) => unawaited(
                          saveSuperResolutionMode(mode.storageValue),
                        ),
                      ),
                      _PrefLabel(text: '档位', colors: colors),
                      _ChoiceGrid<SuperResolutionTier>(
                        choices: <({String label, SuperResolutionTier value})>[
                          for (final SuperResolutionTier tier
                              in SuperResolutionTier.values)
                            (label: tier.label, value: tier),
                        ],
                        selected: selectedTier,
                        onSelected: (SuperResolutionTier tier) => unawaited(
                          saveSuperResolutionTier(tier.storageValue),
                        ),
                        columns: 2,
                      ),
                      Text(
                        selectedMode.description,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.5,
                          color: colors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PrefLabel extends StatelessWidget {
  const _PrefLabel({required this.text, required this.colors});

  final String text;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.2,
          color: colors.textSecondary,
        ),
      ),
    );
  }
}

/// 等宽档位行：设置页用主题色，不复用播放页的深色档位样式。
class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.choices,
    required this.selected,
    required this.onSelected,
  });

  final List<DanmakuChoice<T>> choices;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < choices.length; i++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                child: _ChoiceButton(
                  label: choices[i].label,
                  selected: choices[i].value == selected,
                  onTap: () => onSelected(choices[i].value),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 多行等宽档位网格：超分模式较多时按固定列数换行，避免窄屏挤压。
class _ChoiceGrid<T> extends StatelessWidget {
  const _ChoiceGrid({
    required this.choices,
    required this.selected,
    required this.onSelected,
    this.columns = 3,
  });

  final List<({String label, T value})> choices;
  final T selected;
  final ValueChanged<T> onSelected;
  final int columns;

  @override
  Widget build(BuildContext context) {
    if (choices.isEmpty) return const SizedBox.shrink();
    final int columnCount = columns < 1 ? 1 : columns;
    final List<Widget> rows = <Widget>[];
    for (int start = 0; start < choices.length; start += columnCount) {
      final int end = start + columnCount > choices.length
          ? choices.length
          : start + columnCount;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: <Widget>[
              for (int i = 0; i < columnCount; i++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                    child: i < end - start
                        ? _ChoiceButton(
                            label: choices[start + i].label,
                            selected: choices[start + i].value == selected,
                            onTap: () => onSelected(choices[start + i].value),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.accentSoft : colors.surfaceMuted,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected ? colors.accentSoftBorder : Colors.transparent,
                width: 0.8,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? colors.accentText : colors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 单选弹层：点选即回调并关闭。
Future<void> _pickOption<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required T selected,
  required String Function(T) labelOf,
  required ValueChanged<T> onPick,
}) async {
  final T? picked = await showModalBottomSheet<T>(
    context: context,
    backgroundColor: context.colors.surface,
    isScrollControlled: true,
    // iPhone Duo 上面板整体让开竖栏一侧的安全区；只在内部留白会让选项在
    // 面板里偏向一侧。其它设备照旧。
    useSafeArea: isIPhoneDuo(context),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext context) => _OptionSheet<T>(
      title: title,
      options: options,
      selected: selected,
      labelOf: labelOf,
    ),
  );
  if (picked != null) {
    onPick(picked);
  }
}

class _OptionSheet<T> extends StatelessWidget {
  const _OptionSheet({
    required this.title,
    required this.options,
    required this.selected,
    required this.labelOf,
  });

  final String title;
  final List<T> options;
  final T selected;
  final String Function(T) labelOf;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 12),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
            ),
            for (final T option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ChoiceButton(
                  label: labelOf(option),
                  selected: option == selected,
                  onTap: () => Navigator.of(context).pop(option),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
