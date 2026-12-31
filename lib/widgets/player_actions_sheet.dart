import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state/playback_prefs.dart';
import '../app_state/tv_prefs.dart';
import '../theme/app_colors.dart';
import 'player_sheet_anchor.dart';

/// 移动端播放页的「播放设置」弹层。
///
/// 承接右栏和长按中间两个入口：清晰度、弹幕设置、自动播放、控制栏隐藏、音量。
/// 不常用但需要在播放中快速调整的项集中在这里，避免底部控制行拥挤。
Future<void> showPlayerActionsSheet(
  BuildContext context, {
  required bool autoPlay,
  required ValueChanged<bool> onAutoPlayChanged,
  required double volume,
  required bool muted,
  required ValueChanged<double> onVolumeChanged,
  required String qualityLabel,
  required VoidCallback onQuality,
  required VoidCallback onDanmakuSettings,
  required String downloadLabel,
  required bool downloadDone,
  VoidCallback? onDownload,
  bool showPortraitControls = false,
  bool showLandscapeGesture = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    anchorPoint: playerSheetAnchor(context),
    builder: (BuildContext context) => PlayerActionsSheet(
      autoPlay: autoPlay,
      onAutoPlayChanged: onAutoPlayChanged,
      volume: volume,
      muted: muted,
      onVolumeChanged: onVolumeChanged,
      qualityLabel: qualityLabel,
      onQuality: onQuality,
      onDanmakuSettings: onDanmakuSettings,
      downloadLabel: downloadLabel,
      downloadDone: downloadDone,
      onDownload: onDownload,
      showPortraitControls: showPortraitControls,
      showLandscapeGesture: showLandscapeGesture,
    ),
  );
}

class PlayerActionsSheet extends StatefulWidget {
  const PlayerActionsSheet({
    super.key,
    required this.autoPlay,
    required this.onAutoPlayChanged,
    required this.volume,
    required this.muted,
    required this.onVolumeChanged,
    required this.qualityLabel,
    required this.onQuality,
    required this.onDanmakuSettings,
    required this.downloadLabel,
    required this.downloadDone,
    this.onDownload,
    this.showPortraitControls = false,
    this.showLandscapeGesture = false,
  });

  final bool autoPlay;
  final ValueChanged<bool> onAutoPlayChanged;
  final double volume;
  final bool muted;
  final ValueChanged<double> onVolumeChanged;
  final String qualityLabel;
  final VoidCallback onQuality;
  final VoidCallback onDanmakuSettings;

  /// 下载行的状态文案（下载本集 / 下载中… / 已下载）；[downloadDone] 为
  /// true 时行不可点。
  final String downloadLabel;
  final bool downloadDone;
  final VoidCallback? onDownload;

  /// 手机竖屏时展示「竖屏控制栏」三档（issue #161），与设置页共用同一份偏好。
  final bool showPortraitControls;

  /// 手机横屏时展示「横屏上下滑动」两档（issue #175），与设置页同一偏好。
  final bool showLandscapeGesture;

  @override
  State<PlayerActionsSheet> createState() => _PlayerActionsSheetState();
}

class _PlayerActionsSheetState extends State<PlayerActionsSheet> {
  late bool _autoPlay = widget.autoPlay;
  late double _volume = widget.volume;
  late bool _muted = widget.muted;

  void _dismissThen(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  /// 竖屏控制栏三档选择：叠在当前弹层上，选完只关选择层，
  /// 本层行值由 [portraitControlsModeNotifier] 监听自动刷新。
  void _pickPortraitControls(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      anchorPoint: playerSheetAnchor(context),
      builder: (BuildContext context) {
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: AppTokens.immersiveSurface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const _SheetHandle(),
                for (final PortraitControlsMode mode
                    in kPortraitControlsModeOptions)
                  ValueListenableBuilder<PortraitControlsMode>(
                    valueListenable: portraitControlsModeNotifier,
                    builder:
                        (
                          BuildContext context,
                          PortraitControlsMode selected,
                          Widget? child,
                        ) => _SheetRow(
                          icon: Icons.touch_app_rounded,
                          label: mode.label,
                          trailing: mode == selected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 20,
                                  color: Colors.white,
                                )
                              : null,
                          onTap: () {
                            unawaited(savePortraitControlsMode(mode));
                            Navigator.of(context).pop();
                          },
                        ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 横屏上下滑动两档选择（issue #175）：与竖屏控制栏同一叠层选择模式，
  /// 选完只关选择层，本层行值由 [landscapeVerticalGestureNotifier] 刷新。
  void _pickLandscapeGesture(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      anchorPoint: playerSheetAnchor(context),
      builder: (BuildContext context) {
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: AppTokens.immersiveSurface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const _SheetHandle(),
                for (final LandscapeVerticalGesture mode
                    in kLandscapeVerticalGestureOptions)
                  ValueListenableBuilder<LandscapeVerticalGesture>(
                    valueListenable: landscapeVerticalGestureNotifier,
                    builder:
                        (
                          BuildContext context,
                          LandscapeVerticalGesture selected,
                          Widget? child,
                        ) => _SheetRow(
                          icon: Icons.swap_vert_rounded,
                          label: mode.label,
                          trailing: mode == selected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 20,
                                  color: Colors.white,
                                )
                              : null,
                          onTap: () {
                            unawaited(saveLandscapeVerticalGesture(mode));
                            Navigator.of(context).pop();
                          },
                        ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 控制栏自动隐藏三档选择（issue #181）：与竖屏控制栏同一叠层选择模式，
  /// 选完只关选择层，本层行值由 [mobileControlsHideSecondsNotifier] 刷新；
  /// 只写手机档，桌面档在播放设置页改。
  void _pickControlsHide(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      anchorPoint: playerSheetAnchor(context),
      builder: (BuildContext context) {
        return SafeArea(
          top: false,
          child: Container(
            decoration: const BoxDecoration(
              color: AppTokens.immersiveSurface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const _SheetHandle(),
                for (final int seconds in kControlsHideOptions)
                  ValueListenableBuilder<int>(
                    valueListenable: mobileControlsHideSecondsNotifier,
                    builder:
                        (
                          BuildContext context,
                          int selected,
                          Widget? child,
                        ) => _SheetRow(
                          icon: Icons.timer_outlined,
                          label: controlsHideLabel(seconds),
                          trailing: seconds == selected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 20,
                                  color: Colors.white,
                                )
                              : null,
                          onTap: () {
                            unawaited(saveMobileControlsHideSeconds(seconds));
                            Navigator.of(context).pop();
                          },
                        ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final String quality = widget.qualityLabel.isEmpty
        ? '自动'
        : widget.qualityLabel;
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppTokens.immersiveSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 8, 4),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      '播放设置',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 40,
                    ),
                  ),
                ],
              ),
            ),
            // 标题留在原位，各行放不下时在下面滚动：外屏横向只有 466pt 高，
            // 立放时弹层只能用折痕以下的半屏。
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _SheetRow(
                      icon: Icons.high_quality_rounded,
                      label: '清晰度',
                      value: quality,
                      onTap: () => _dismissThen(widget.onQuality),
                    ),
                    _SheetRow(
                      icon: Icons.subtitles_rounded,
                      label: '弹幕设置',
                      onTap: () => _dismissThen(widget.onDanmakuSettings),
                    ),
                    _SheetRow(
                      icon: widget.downloadDone
                          ? Icons.download_done_rounded
                          : Icons.download_rounded,
                      label: '下载本集',
                      value: widget.downloadLabel,
                      onTap: widget.downloadDone || widget.onDownload == null
                          ? null
                          : () => _dismissThen(widget.onDownload!),
                    ),
                    _SheetRow(
                      icon: Icons.play_circle_outline_rounded,
                      label: '自动播放',
                      trailing: _SheetSwitch(
                        value: _autoPlay,
                        onChanged: (bool value) {
                          setState(() => _autoPlay = value);
                          widget.onAutoPlayChanged(value);
                        },
                      ),
                    ),
                    // 「竖屏控制栏」：与设置页同一偏好，播放中直接切换当前生效。
                    if (widget.showPortraitControls)
                      ValueListenableBuilder<PortraitControlsMode>(
                        valueListenable: portraitControlsModeNotifier,
                        builder: (BuildContext context, PortraitControlsMode mode, _) =>
                            _SheetRow(
                              icon: Icons.touch_app_rounded,
                              label: '竖屏控制栏',
                              value: mode.label,
                              onTap: () => _pickPortraitControls(context),
                            ),
                      ),
                    // 「横屏上下滑动」：与设置页同一偏好，播放中直接切换当前生效
                    // （issue #175）；只在手机横屏展示。
                    if (widget.showLandscapeGesture)
                      ValueListenableBuilder<LandscapeVerticalGesture>(
                        valueListenable: landscapeVerticalGestureNotifier,
                        builder:
                            (
                              BuildContext context,
                              LandscapeVerticalGesture mode,
                              _,
                            ) => _SheetRow(
                              icon: Icons.swap_vert_rounded,
                              label: '横屏上下滑动',
                              value: mode.label,
                              onTap: () => _pickLandscapeGesture(context),
                            ),
                      ),
                    // 「电视遥控模式」：与设置页同一开关，播放中也能快速切换
                    // （issue #88）。iOS 是触屏无遥控场景，不展示。
                    if (!kIsWeb && defaultTargetPlatform != TargetPlatform.iOS)
                      ValueListenableBuilder<bool>(
                        valueListenable: tvControlModeNotifier,
                        builder: (BuildContext context, bool enabled, _) => _SheetRow(
                          icon: Icons.tv_rounded,
                          label: '电视遥控模式',
                          trailing: _SheetSwitch(
                            value: enabled,
                            onChanged: (bool value) =>
                                unawaited(saveTvControlMode(value)),
                          ),
                        ),
                      ),
                    // 「控制栏自动隐藏」：与设置页同一份手机档偏好（issue #181），
                    // 播放中直接切换，选完由 notifier 刷新本行值。
                    ValueListenableBuilder<int>(
                      valueListenable: mobileControlsHideSecondsNotifier,
                      builder: (BuildContext context, int seconds, _) =>
                          _SheetRow(
                            icon: Icons.timer_outlined,
                            label: '控制栏自动隐藏',
                            value: controlsHideLabel(seconds),
                            onTap: () => _pickControlsHide(context),
                          ),
                    ),
                    _VolumeRow(
                      volume: _muted ? 0 : _volume,
                      muted: _muted,
                      onChanged: (double value) {
                        setState(() {
                          _volume = value;
                          _muted = value <= 0.01;
                        });
                        widget.onVolumeChanged(value);
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Container(
        width: 34,
        height: 4,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.icon,
    required this.label,
    this.value,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Widget row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: Colors.white.withValues(alpha: 0.78)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.90),
              ),
            ),
          ),
          if (value != null)
            Text(
              value!,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.52),
              ),
            ),
          ?trailing,
          if (onTap != null)
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: Colors.white.withValues(alpha: 0.34),
            ),
        ],
      ),
    );
    if (onTap == null) {
      return row;
    }
    return InkWell(onTap: onTap, child: row);
  }
}

class _VolumeRow extends StatelessWidget {
  const _VolumeRow({
    required this.volume,
    required this.muted,
    required this.onChanged,
  });

  final double volume;
  final bool muted;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
      child: Row(
        children: <Widget>[
          Icon(
            muted || volume <= 0.01
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            size: 20,
            color: Colors.white.withValues(alpha: 0.78),
          ),
          const SizedBox(width: 12),
          Text(
            '音量',
            style: TextStyle(
              fontSize: 14,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.90),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                activeTrackColor: AppTokens.immersiveAccent,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                thumbColor: Colors.white,
              ),
              child: Slider(
                value: volume.clamp(0.0, 1.0),
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetSwitch extends StatelessWidget {
  const _SheetSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: value,
      label: '自动播放',
      child: GestureDetector(
        onTap: () => onChanged(!value),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 38,
          height: 22,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value
                ? AppTokens.immersiveAccent
                : Colors.white.withValues(alpha: 0.20),
            borderRadius: BorderRadius.circular(11),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 18,
              height: 18,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
