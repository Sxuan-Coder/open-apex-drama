import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state/appearance.dart';
import '../app_state/cast_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../app_state/profile.dart';
import '../app_state/tv_prefs.dart';
import '../app_state/ui_scale.dart';
import '../app_state/update_channel_prefs.dart';
import '../providers/data_providers.dart';
import '../providers/sync_providers.dart';
import '../services/diagnostic_log.dart';
import '../services/update_prompt.dart';
import '../services/update_service.dart';
import '../services/webdav_sync_settings.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/duo_fold.dart';
import '../widgets/duo_layout.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/pill_segmented_control.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';
import 'about_screen.dart';
import 'playback_settings_screen.dart';
import 'storage_settings_screen.dart';
import 'privacy_settings_screen.dart';
import 'sdk_debug_screen.dart';
import 'webdav_sync_screen.dart';

/// 隐藏调试入口：仅当昵称精确等于该值时展示「SDK 调试」。
const String _debugNickname = '上玄';

/// 导出诊断日志对话框的结果。
enum _ExportAction { copy, share }

/// 生成诊断报告文本（生产实现见 [DiagnosticLog.buildReport]）。
typedef DiagnosticReportBuilder = Future<String> Function({
  required String appVersion,
  required String platform,
  required String osVersion,
});

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.buildDiagnosticReport});

  /// 测试可注入；为空时用 [DiagnosticLog.instance]。
  final DiagnosticReportBuilder? buildDiagnosticReport;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// 双栏布局左右留白；折痕定位也要用，两处须一致。
  /// Duo 竖栏姿态下标题靠左，留白与它对齐。
  static double _splitPadding(BuildContext context) =>
      DuoPose.of(context) == null ? 28 : AppTokens.pagePadding;

  /// 分享弹层的锚点（iPad / macOS 需要），取设置行的全局矩形。
  final GlobalKey _exportTileKey = GlobalKey();

  bool _notificationsEnabled = true;
  bool _checkingUpdate = false;
  bool _exporting = false;
  int _desktopCategory = 0;
  String _currentVersion = '';

  /// 「版本+构建号」，导出报告用；平台通道未就绪时为空，报告里标「未知」。
  String? _versionLabel;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  /// 真实版本号；插件未注册或读取失败时保持空值（不展示版本）。
  ///
  /// 结果只用于展示与报告头，导出流程不等它——平台通道异常时不能让
  /// 「复制 / 分享」一直挂着。
  Future<void> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _currentVersion = info.version;
          _versionLabel = info.buildNumber.isEmpty
              ? info.version
              : '${info.version}+${info.buildNumber}';
        });
      }
    } catch (_) {
      // MissingPluginException：测试环境 / 插件异常，保持空值。
    }
  }

  /// 检查更新：GitHub Release latest 对比当前版本，有新版弹窗引导浏览器下载。
  Future<void> _checkUpdate() async {
    if (_checkingUpdate) {
      return;
    }
    setState(() => _checkingUpdate = true);
    await UpdatePrompt.check(context, currentVersion: _currentVersion);
    if (mounted) {
      setState(() => _checkingUpdate = false);
    }
  }

  /// 外观模式行：跟随系统 / 浅色模式 / 深色模式三段胶囊，状态直接绑
  /// [appearanceMode] notifier，不再维护本地双开关状态。
  Widget _appearanceTile({bool showDivider = false}) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearanceMode,
      builder: (BuildContext context, ThemeMode mode, _) => LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          // 三段胶囊固定占 210px；窗口很窄（例如 400px 最小窗口 + UI 150%）
          // 时会把标题挤到 0 宽甚至溢出，空间不足改用下拉选择器。
          final bool compact = constraints.maxWidth < 340;
          return SettingTile(
            icon: Icons.brightness_auto_outlined,
            title: '外观模式',
            showDivider: showDivider,
            trailing: compact
                ? _compactAppearancePicker(context, mode)
                : PillSegmentedControl(
                    labels: const <String>['跟随系统', '浅色模式', '深色模式'],
                    selectedIndex: switch (mode) {
                      ThemeMode.system => 0,
                      ThemeMode.light => 1,
                      ThemeMode.dark => 2,
                    },
                    segmentWidth: 68,
                    onSelected: (int index) => saveAppearance(switch (index) {
                      1 => ThemeMode.light,
                      2 => ThemeMode.dark,
                      _ => ThemeMode.system,
                    }),
                  ),
          );
        },
      ),
    );
  }

  Widget _compactAppearancePicker(BuildContext context, ThemeMode mode) {
    final AppColors colors = context.colors;
    final String label = switch (mode) {
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '浅色模式',
      ThemeMode.dark => '深色模式',
    };
    return PopupMenuButton<ThemeMode>(
      tooltip: '选择外观模式',
      initialValue: mode,
      onSelected: (ThemeMode selected) => saveAppearance(selected),
      itemBuilder: (BuildContext context) => const <PopupMenuEntry<ThemeMode>>[
        PopupMenuItem<ThemeMode>(value: ThemeMode.system, child: Text('跟随系统')),
        PopupMenuItem<ThemeMode>(value: ThemeMode.light, child: Text('浅色模式')),
        PopupMenuItem<ThemeMode>(value: ThemeMode.dark, child: Text('深色模式')),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: colors.surfaceMuted,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.arrow_drop_down_rounded,
              size: 18,
              color: colors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  /// 界面缩放行：桌面端把整套界面（文字、图标、间距、弹层）等比放大，
  /// 供 4K / 带鱼屏在系统缩放 100% 下偏小时使用；点开选择档位。
  Widget _uiScaleTile({bool showDivider = false}) {
    return ValueListenableBuilder<UiScaleOption>(
      valueListenable: uiScaleOptionNotifier,
      builder: (BuildContext context, UiScaleOption option, _) => SettingTile(
        icon: Icons.zoom_in_rounded,
        title: '界面缩放',
        value: option.label,
        showDivider: showDivider,
        onTap: () => _pickUiScale(context),
      ),
    );
  }

  Future<void> _pickUiScale(BuildContext context) async {
    final UiScaleOption current = uiScaleOptionNotifier.value;
    final UiScaleOption? picked = await showModalBottomSheet<UiScaleOption>(
      context: context,
      backgroundColor: context.colors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext sheetContext) {
        final AppColors colors = sheetContext.colors;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 4),
                  child: Text(
                    '界面缩放',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 12),
                  child: Text(
                    '文字、图标与间距整体等比放大，立即生效并记住选择',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                for (final UiScaleOption option in UiScaleOption.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: option == current
                          ? colors.accentSoft
                          : colors.surfaceMuted,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(sheetContext).pop(option),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      option.label,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: option == current
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: option == current
                                            ? colors.accentText
                                            : colors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      option.description,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        height: 1.3,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (option == current) ...<Widget>[
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: colors.accentText,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) {
      await saveUiScale(picked);
    }
  }

  /// 播放设置右侧摘要：当前倍速 + 默认清晰度，方便一眼看出播放偏好。
  String _playbackSummary(double rate, String definition) {
    final String speed = rate == rate.roundToDouble()
        ? rate.toStringAsFixed(0)
        : '$rate';
    return '倍速 ${speed}x · ${playbackDefinitionLabel(definition)}';
  }

  /// 设置页右侧状态：未配置 / 当前同步方式简称。
  Widget _webDavTile(BuildContext context, WebDavSyncState? syncState) {
    final bool supported = WebDavSyncController.isSupported;
    return SettingTile(
      icon: Icons.cloud_sync_outlined,
      title: 'WebDAV 云同步',
      value: _syncSummary(syncState),
      trailing: supported
          ? null
          : Text(
              WebDavSyncController.unavailableMessage,
              style: TextStyle(
                color: context.colors.textSecondary,
                fontSize: 12,
              ),
            ),
      showDivider: false,
      onTap: supported ? () => openWebDavSync(context) : null,
    );
  }

  /// 实验性投屏开关，仅 iOS 展示；单列与双栏布局共用。
  Widget _iosCastTile() {
    return ValueListenableBuilder<bool>(
      valueListenable: iosCastEnabledNotifier,
      builder: (BuildContext context, bool enabled, _) {
        return SettingTile(
          icon: Icons.cast_rounded,
          title: '投屏到电视（实验性）',
          trailing: Switch(
            value: enabled,
            onChanged: (bool value) => _toggleIosCast(context, value),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        );
      },
    );
  }

  Widget _updateTile() {
    return SettingTile(
      icon: Icons.system_update_rounded,
      title: '检查更新',
      value: _checkingUpdate
          ? '检查中…'
          : (_currentVersion.isEmpty ? null : 'v$_currentVersion'),
      onTap: _checkingUpdate ? null : _checkUpdate,
    );
  }

  /// 更新通道入口：行内胶囊分段，稳定 / 预发布都在上面，左右滑动切换。
  Widget _updateChannelTile() {
    return ValueListenableBuilder<UpdateChannel>(
      valueListenable: updateChannelNotifier,
      builder: (BuildContext context, UpdateChannel channel, _) => SettingTile(
        icon: Icons.alt_route_rounded,
        title: '更新通道',
        trailing: PillSegmentedControl(
          labels: const <String>['稳定', '预发布'],
          selectedIndex: channel == UpdateChannel.prerelease ? 1 : 0,
          onSelected: (int index) => _selectUpdateChannel(
            index == 1 ? UpdateChannel.prerelease : UpdateChannel.stable,
          ),
        ),
      ),
    );
  }

  /// 切换通道后清除两个通道的检查缓存并静默重查一次，
  /// 避免 10 分钟缓存窗口里沿用旧通道的结果。
  Future<void> _selectUpdateChannel(UpdateChannel picked) async {
    if (picked == updateChannelNotifier.value) {
      return;
    }
    await saveUpdateChannel(picked);
    await UpdateService.clearCache();
    if (mounted && _currentVersion.isNotEmpty) {
      await UpdatePrompt.check(
        context,
        currentVersion: _currentVersion,
        silent: true,
      );
    }
  }

  String? _syncSummary(WebDavSyncState? state) {
    if (state == null) {
      return null;
    }
    if (!state.isConfigured) {
      return '未配置';
    }
    return switch (state.settings.mode) {
      SyncMode.manual => '手动',
      SyncMode.daily => '每天',
      SyncMode.onChange => '自动',
    };
  }

  /// 导出诊断日志：先说明本地记录与分享范围，再按用户选择复制或分享。
  Future<void> _exportDiagnostics() async {
    if (_exporting) {
      return;
    }
    final _ExportAction? action = await showDialog<_ExportAction>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('导出诊断日志'),
        content: const Text(
          '最近 48 小时、最多 300 条应用和播放事件只记录在本机，'
          '重启后仍可导出，不会自动上传。\n\n'
          '报告含应用与系统版本、固定事件名，不含原始错误文本、'
          '播放链接、账号或 WebDAV 凭据。分享与否由你决定，'
          '可以先复制文本自行检查。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_ExportAction.copy),
            child: const Text('复制文本'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_ExportAction.share),
            child: const Text('分享文件'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) {
      return;
    }
    _exporting = true;
    try {
      final String text =
          await (widget.buildDiagnosticReport ??
              DiagnosticLog.instance.buildReport)(
            appVersion: _versionLabel ?? '未知',
            platform: Platform.operatingSystem,
            osVersion: Platform.operatingSystemVersion,
          );
      if (!mounted) {
        return;
      }
      if (action == _ExportAction.copy) {
        await Clipboard.setData(ClipboardData(text: text));
        _snack('诊断日志已复制，可直接粘贴发送');
      } else {
        final bool? shared = await _shareDiagnosticText(text);
        if (!mounted) {
          return;
        }
        if (shared == false) {
          _snack('无法调起系统分享，可以复制文本后手动发送');
        } else if (shared == true) {
          _snack('已交给系统分享');
        }
        // null：用户取消，或插件回报「不可用」——结果无法确认，
        // 既不当失败也不声称成功，不提示。
      }
    } catch (_) {
      // 报告读取 / 剪贴板 / 分享失败都不抛到界面，提示稍后重试。
      _snack('导出失败，可以稍后重试');
    } finally {
      _exporting = false;
    }
  }

  /// 以 UTF-8 .txt 调起系统分享。true = 已交出，false = 插件抛错（调起失败），
  /// null = 用户取消或结果无法确认（插件回报 unavailable）。
  Future<bool?> _shareDiagnosticText(String text) async {
    // iPad / macOS 的分享弹层需要锚点；对话框已关闭，用设置行的位置。
    final RenderBox? anchor =
        _exportTileKey.currentContext?.findRenderObject() as RenderBox?;
    final Offset center = anchor == null
        ? MediaQuery.sizeOf(context).center(Offset.zero)
        : anchor.localToGlobal(anchor.size.center(Offset.zero));
    final String stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(RegExp(r'[-:.]'), '')
        .replaceFirst('T', '-');
    final String name = 'apexdrama-diagnostics-${stamp.substring(0, 15)}.txt';
    try {
      final ShareResult result = await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[
            XFile.fromData(
              utf8.encode(text),
              mimeType: 'text/plain',
              name: name,
            ),
          ],
          fileNameOverrides: <String>[name],
          subject: 'ApexDrama 诊断日志',
          sharePositionOrigin: Rect.fromCenter(
            center: center,
            width: 1,
            height: 1,
          ),
        ),
      );
      return switch (result.status) {
        ShareResultStatus.success => true,
        // dismissed / unavailable 都拿不到确定的分享结果：用户可能已取消，
        // 也可能插件没实现到能报告结果（如 Windows），一律不提示。
        ShareResultStatus.dismissed || ShareResultStatus.unavailable => null,
      };
    } catch (_) {
      return false;
    }
  }

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleIosCast(BuildContext context, bool enable) async {
    if (!enable) {
      await saveIosCastEnabled(false);
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('开启实验性投屏'),
        content: const Text(
          'iOS 自签包不支持自动搜索局域网电视，开启后需在投屏面板手动输入电视 IP。\n\n'
          '投屏期间请保持应用在前台且勿锁屏：视频由本机实时解密后传给电视，切到后台会断流。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('开启'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await saveIosCastEnabled(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final WebDavSyncState? syncState = WebDavSyncController.isSupported
        ? ref.watch(webDavSyncProvider).value
        : null;
    final DuoFoldSplit? fold = duoFoldSplit(
      context,
      contentLeft: MediaQuery.paddingOf(context).left + _splitPadding(context),
    );

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: AdaptivePage(
          child: Builder(
            builder: (BuildContext context) =>
                _buildContent(context, syncState, fold),
          ),
        ),
      ),
    );
  }

  /// 边距按 [AdaptivePage] 扣除安全区后的宽度算，因此放在它之下构建。
  Widget _buildContent(
    BuildContext context,
    WebDavSyncState? syncState,
    DuoFoldSplit? fold,
  ) {
    final AppColors colors = context.colors;
    final bool isWide = MediaQuery.sizeOf(context).width >= 840;
    final double horizontal = horizontalFormPadding(context);
    return Column(
      children: <Widget>[
        const PageHeader(title: '设置'),
        Expanded(
          child: isWide
              ? _buildDesktopSplitBody(context, colors, syncState, fold)
              : ListView(
                  padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                  children: <Widget>[
                    SettingsGroup(
                      children: <Widget>[
                        _appearanceTile(showDivider: uiScaleSupported),
                        if (uiScaleSupported) _uiScaleTile(),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SettingsGroup(
                      children: <Widget>[_webDavTile(context, syncState)],
                    ),
                    const SizedBox(height: 16),
                    SettingsGroup(
                      children: <Widget>[
                        ValueListenableBuilder<double>(
                          valueListenable: playbackRateNotifier,
                          builder: (BuildContext context, double rate, _) {
                            return ValueListenableBuilder<String>(
                              valueListenable: preferredDefinitionNotifier,
                              builder:
                                  (
                                    BuildContext context,
                                    String definition,
                                    Widget? child,
                                  ) {
                                    return SettingTile(
                                      icon: Icons.play_circle_outline_rounded,
                                      title: '播放设置',
                                      value: _playbackSummary(rate, definition),
                                      onTap: () =>
                                          openPlaybackSettings(context),
                                    );
                                  },
                            );
                          },
                        ),
                        SettingTile(
                          icon: Icons.notifications_none_rounded,
                          title: '消息通知',
                          trailing: Switch(
                            value: _notificationsEnabled,
                            onChanged: (bool value) =>
                                setState(() => _notificationsEnabled = value),
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                        if (defaultTargetPlatform == TargetPlatform.iOS)
                          _iosCastTile(),
                        // 「电视遥控模式」：安卓与桌面端可切，iOS 是触屏无遥控
                        // 场景不展示。默认值由启动时的电视环境探测决定（issue #88）。
                        if (!kIsWeb &&
                            defaultTargetPlatform != TargetPlatform.iOS)
                          ValueListenableBuilder<bool>(
                            valueListenable: tvControlModeNotifier,
                            builder: (BuildContext context, bool enabled, _) {
                              return SettingTile(
                                icon: Icons.tv_rounded,
                                title: '电视遥控模式',
                                trailing: Switch(
                                  value: enabled,
                                  onChanged: (bool value) =>
                                      unawaited(saveTvControlMode(value)),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              );
                            },
                          ),
                        if (UpdateService.isSupported) ...[
                          _updateTile(),
                          _updateChannelTile(),
                        ],
                        SettingTile(
                          icon: Icons.lock_outline_rounded,
                          title: '隐私设置',
                          onTap: () => openPrivacySettings(context),
                        ),
                        ValueListenableBuilder<UserProfile>(
                          valueListenable: profileNotifier,
                          builder:
                              (BuildContext context, UserProfile profile, _) {
                                // 默认隐藏调试入口，仅「上玄」可见；且只在该构建
                                // 带 SDK 桥时展示（Linux 无桥的裁剪构建不提供）。
                                final bool sdkReady = ref
                                    .read(dataModeProvider.notifier)
                                    .sdkAvailable;
                                if (!sdkReady ||
                                    profile.nickname.trim() != _debugNickname) {
                                  return const SizedBox.shrink();
                                }
                                return SettingTile(
                                  icon: Icons.bug_report_outlined,
                                  title: 'SDK 调试',
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (BuildContext context) =>
                                          const SdkDebugScreen(),
                                    ),
                                  ),
                                );
                              },
                        ),
                        SettingTile(
                          key: _exportTileKey,
                          icon: Icons.file_download_outlined,
                          title: '导出诊断日志',
                          onTap: _exporting ? null : _exportDiagnostics,
                        ),
                        SettingTile(
                          icon: Icons.cleaning_services_outlined,
                          title: '存储与缓存',
                          onTap: () => openStorageSettings(context),
                        ),
                        SettingTile(
                          icon: Icons.info_outline_rounded,
                          title: '关于我们',
                          value: _currentVersion.isEmpty
                              ? null
                              : 'v$_currentVersion',
                          showDivider: false,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (BuildContext context) =>
                                  const AboutScreen(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Center(
                      child: Text(
                        'ApexDrama · 让好剧触手可及',
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.3,
                          color: colors.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  /// 桌面端双栏设置中心（宽度 >= 840px）：左侧分类菜单 + 右侧对应设置面板。
  /// 半折时按 [fold] 把两栏分到折痕两侧。
  Widget _buildDesktopSplitBody(
    BuildContext context,
    AppColors colors,
    WebDavSyncState? syncState,
    DuoFoldSplit? fold,
  ) {
    const List<(IconData, String)> categories = <(IconData, String)>[
      (Icons.dark_mode_outlined, '外观与通用'),
      (Icons.play_circle_outline_rounded, '播放与同步'),
      (Icons.lock_outline_rounded, '隐私与存储'),
      (Icons.info_outline_rounded, '关于与更新'),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            _splitPadding(context),
            12,
            _splitPadding(context),
            28,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: fold?.leading ?? 220,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colors.hairline, width: 0.8),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (int i = 0; i < categories.length; i++)
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: i == categories.length - 1 ? 0 : 4,
                          ),
                          child: Material(
                            color: _desktopCategory == i
                                ? colors.accentSoft
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => setState(() => _desktopCategory = i),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      categories[i].$1,
                                      size: 18,
                                      color: _desktopCategory == i
                                          ? colors.accentText
                                          : colors.textSecondary,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        categories[i].$2,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: _desktopCategory == i
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: _desktopCategory == i
                                              ? colors.accentText
                                              : colors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: fold?.gap ?? 24),
              Expanded(
                child: ListView(
                  children: <Widget>[
                    Text(
                      categories[_desktopCategory].$2,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    ..._desktopCategoryPanels(context, syncState),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _desktopCategoryPanels(
    BuildContext context,
    WebDavSyncState? syncState,
  ) {
    return switch (_desktopCategory) {
      0 => <Widget>[
        SettingsGroup(
          children: <Widget>[
            _appearanceTile(showDivider: true),
            if (uiScaleSupported) _uiScaleTile(showDivider: true),
            SettingTile(
              icon: Icons.notifications_none_rounded,
              title: '消息通知',
              showDivider: false,
              trailing: Switch(
                value: _notificationsEnabled,
                onChanged: (bool value) =>
                    setState(() => _notificationsEnabled = value),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            // 与窄屏列表同一开关：桌面宽屏面板也放一份（issue #88）。
            // iPhone Duo 是触屏无遥控场景，各姿态都不展示。
            if (!isIPhoneDuo(context))
              ValueListenableBuilder<bool>(
                valueListenable: tvControlModeNotifier,
                builder: (BuildContext context, bool enabled, _) {
                  return SettingTile(
                    icon: Icons.tv_rounded,
                    title: '电视遥控模式',
                    showDivider: false,
                    trailing: Switch(
                      value: enabled,
                      onChanged: (bool value) =>
                          unawaited(saveTvControlMode(value)),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  );
                },
              ),
          ],
        ),
      ],
      1 => <Widget>[
        SettingsGroup(
          children: <Widget>[
            ValueListenableBuilder<double>(
              valueListenable: playbackRateNotifier,
              builder: (BuildContext context, double rate, _) {
                return ValueListenableBuilder<String>(
                  valueListenable: preferredDefinitionNotifier,
                  builder: (BuildContext context, String definition, _) {
                    return SettingTile(
                      icon: Icons.play_circle_outline_rounded,
                      title: '播放设置',
                      value: _playbackSummary(rate, definition),
                      onTap: () => openPlaybackSettings(context),
                    );
                  },
                );
              },
            ),
            if (defaultTargetPlatform == TargetPlatform.iOS) _iosCastTile(),
            _webDavTile(context, syncState),
          ],
        ),
      ],
      2 => <Widget>[
        SettingsGroup(
          children: <Widget>[
            SettingTile(
              icon: Icons.lock_outline_rounded,
              title: '隐私设置',
              onTap: () => openPrivacySettings(context),
            ),
            SettingTile(
              icon: Icons.cleaning_services_outlined,
              title: '存储与缓存',
              onTap: () => openStorageSettings(context),
            ),
            SettingTile(
              key: _exportTileKey,
              icon: Icons.file_download_outlined,
              title: '导出诊断日志',
              showDivider: false,
              onTap: _exporting ? null : _exportDiagnostics,
            ),
          ],
        ),
        const SizedBox(height: 16),
        ValueListenableBuilder<UserProfile>(
          valueListenable: profileNotifier,
          builder: (BuildContext context, UserProfile profile, _) {
            final bool sdkReady = ref
                .read(dataModeProvider.notifier)
                .sdkAvailable;
            if (!sdkReady || profile.nickname.trim() != _debugNickname) {
              return const SizedBox.shrink();
            }
            return SettingsGroup(
              children: <Widget>[
                SettingTile(
                  icon: Icons.bug_report_outlined,
                  title: 'SDK 调试',
                  showDivider: false,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (BuildContext context) => const SdkDebugScreen(),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
      _ => <Widget>[
        SettingsGroup(
          children: <Widget>[
            if (UpdateService.isSupported) ...[
              _updateTile(),
              _updateChannelTile(),
            ],
            SettingTile(
              icon: Icons.info_outline_rounded,
              title: '关于我们',
              value: _currentVersion.isEmpty ? null : 'v$_currentVersion',
              showDivider: false,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) => const AboutScreen(),
                ),
              ),
            ),
          ],
        ),
      ],
    };
  }
}
