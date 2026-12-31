import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';

import '../app_state/download_prefs.dart';
import '../data/remote/openhongguo_service.dart';
import '../services/cover_cache.dart';
import '../services/runtime_config.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/duo_layout.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// 打开「存储与缓存」页（设置页入口）。
Future<void> openStorageSettings(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const StorageSettingsScreen(),
    ),
  );
}

/// 存储与缓存：这里只放「可以随时清掉、不影响观看记录」的东西。
///
/// 观看记录、收藏、播放偏好属于用户数据，不放在这一页。
class StorageSettingsScreen extends StatefulWidget {
  const StorageSettingsScreen({super.key});

  @override
  State<StorageSettingsScreen> createState() => _StorageSettingsScreenState();
}

class _StorageSettingsScreenState extends State<StorageSettingsScreen> {
  bool _refreshing = false;
  bool _clearingCovers = false;
  int? _coverBytes;

  @override
  void initState() {
    super.initState();
    _loadCoverSize();
  }

  Future<void> _loadCoverSize() async {
    final int? bytes = await CoverCache.instance.sizeBytes();
    if (!mounted) {
      return;
    }
    setState(() => _coverBytes = bytes);
  }

  Future<void> _refreshRuntimeConfig() async {
    if (_refreshing) {
      return;
    }
    setState(() => _refreshing = true);
    String message;
    try {
      await RuntimeConfig.refreshNow();
      OpenhongguoService.clearSignerFallback();
      await OpenhongguoService.resetClient();
      message = RuntimeConfig.signerUrl.value.isEmpty
          ? '配置已刷新，仍使用内置签名'
          : '配置已刷新，签名服务已启用';
    } catch (error) {
      message = '刷新失败，请检查网络后重试';
    }
    if (!mounted) {
      return;
    }
    setState(() => _refreshing = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _clearCoverCache() async {
    if (_clearingCovers) {
      return;
    }
    setState(() => _clearingCovers = true);
    String message;
    try {
      await CoverCache.instance.clear();
      message = '封面缓存已清理';
    } catch (error) {
      message = '清理失败，请稍后重试';
    }
    if (!mounted) {
      return;
    }
    setState(() => _clearingCovers = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    await _loadCoverSize();
  }

  Future<void> _pickDownloadDir() async {
    final Uri? dirUri = await FilePicker.pickDirectory(
      dialogTitle: '选择下载目录',
    );
    if (dirUri == null || !mounted) {
      return;
    }
    final String dir =
        dirUri.scheme == 'file' ? dirUri.toFilePath() : dirUri.toString();
    await saveCustomDownloadDir(dir);
    if (!mounted) {
      return;
    }
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('下载目录已改为：$_shorten(dir)')),
    );
  }

  Future<void> _resetDownloadDir() async {
    await saveCustomDownloadDir('');
    if (!mounted) {
      return;
    }
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已恢复默认下载目录')),
    );
  }

  static String _shorten(String path) {
    final List<String> parts = path
        .replaceAll('\\', '/')
        .split('/')
        .where((String part) => part.isNotEmpty)
        .toList();
    return parts.length <= 2 ? path : '…/${parts.sublist(parts.length - 2).join('/')}';
  }

  static String _sizeText(int? bytes) {
    if (bytes == null) {
      return '—';
    }
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static String _channelText(PlaybackChannel channel) {
    switch (channel) {
      case PlaybackChannel.auto:
        return '自动';
      case PlaybackChannel.v5:
        return 'V5';
      case PlaybackChannel.videoTab:
        return '备用通道';
      case PlaybackChannel.legacy:
        return '旧接口';
    }
  }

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
    return Column(
      children: <Widget>[
        const PageHeader(title: '存储与缓存'),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
            children: <Widget>[
              const SettingsSectionTitle(text: '播放线路'),
              SettingsGroup(
                children: <Widget>[
                  ValueListenableBuilder<PlaybackChannel>(
                    valueListenable: RuntimeConfig.playbackChannel,
                    builder:
                        (
                          BuildContext context,
                          PlaybackChannel channel,
                          Widget? child,
                        ) =>
                            SettingTile(
                              icon: Icons.alt_route_rounded,
                              title: '当前取址通道',
                              value: _channelText(channel),
                            ),
                  ),
                  ValueListenableBuilder<String>(
                    valueListenable: RuntimeConfig.signerUrl,
                    builder:
                        (
                          BuildContext context,
                          String url,
                          Widget? child,
                        ) =>
                            SettingTile(
                              icon: Icons.verified_user_outlined,
                              title: '签名服务',
                              value: OpenhongguoService.signerFallbackActive
                                  ? '已回退内置'
                                  : (url.isEmpty ? '内置' : '已启用'),
                              showDivider: false,
                            ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const SettingsSectionTitle(text: '刷新配置'),
              SettingsGroup(
                children: <Widget>[
                  SettingTile(
                    icon: Icons.refresh_rounded,
                    title: '刷新运行时配置',
                    value: _refreshing ? '刷新中…' : null,
                    showDivider: false,
                    onTap: _refreshing ? null : _refreshRuntimeConfig,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const SettingsSectionTitle(text: '下载'),
              SettingsGroup(
                children: <Widget>[
                  ValueListenableBuilder<String>(
                    valueListenable: customDownloadDirNotifier,
                    builder: (BuildContext context, String custom, _) {
                      final bool android =
                          defaultTargetPlatform == TargetPlatform.android;
                      final bool ios =
                          defaultTargetPlatform == TargetPlatform.iOS;
                      return SettingTile(
                        icon: Icons.folder_outlined,
                        title: '下载目录',
                        value: android || ios
                            ? '应用私有目录'
                            : (custom.isEmpty
                                ? '默认（视频目录）'
                                : _shorten(custom)),
                        showDivider: !android && !ios,
                        onTap: android || ios ? null : _pickDownloadDir,
                      );
                    },
                  ),
                  ValueListenableBuilder<String>(
                    valueListenable: customDownloadDirNotifier,
                    builder: (BuildContext context, String custom, _) {
                      final bool android =
                          defaultTargetPlatform == TargetPlatform.android;
                      final bool ios =
                          defaultTargetPlatform == TargetPlatform.iOS;
                      if (android || ios || custom.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return SettingTile(
                        icon: Icons.restart_alt_rounded,
                        title: '恢复默认目录',
                        showDivider: false,
                        onTap: _resetDownloadDir,
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const SettingsSectionTitle(text: '磁盘缓存'),
              SettingsGroup(
                children: <Widget>[
                  SettingTile(
                    icon: Icons.image_outlined,
                    title: '清理封面缓存',
                    value: _clearingCovers ? '清理中…' : _sizeText(_coverBytes),
                    showDivider: false,
                    onTap: _clearingCovers ? null : _clearCoverCache,
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                child: Text(
                  '观看记录、收藏、播放偏好不在这里清理；'
                  '播放地址与剧集列表的缓存只在内存里，重启应用即清空。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: context.colors.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
