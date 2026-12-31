import 'package:flutter/material.dart';

import '../app_state/privacy_prefs.dart';
import '../app_state/search_history.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/duo_layout.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';
import 'privacy_policy_screen.dart';

/// 打开隐私设置页。
void openPrivacySettings(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const PrivacySettingsScreen(),
    ),
  );
}

/// 隐私设置页：控制匿名遥测开关、查看隐私承诺、清理本地搜索记录。
class PrivacySettingsScreen extends StatelessWidget {
  const PrivacySettingsScreen({super.key});

  Future<void> _confirmClearSearchHistory(BuildContext context) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('清空搜索历史'),
          content: const Text('将删除本机保存的所有搜索关键词，此操作不可撤销。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('清空'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    await clearSearchHistory();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('搜索历史已清空')));
  }

  Future<void> _resetInstallId(BuildContext context) async {
    await resetAnonymousInstallId();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('匿名标识已重置')));
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(child: AdaptivePage(child: Builder(builder: _buildContent))),
    );
  }

  /// 边距按 [AdaptivePage] 扣除安全区后的宽度算，因此放在它之下构建。
  Widget _buildContent(BuildContext context) {
    // 整段文字的阅读页：Duo 内屏横向限宽，其余沿用页面边距。
    final double horizontal = DuoPose.of(context) == null
        ? horizontalPagePadding(context)
        : horizontalFormPadding(context);
    return Column(
      children: <Widget>[
        const PageHeader(title: '隐私设置'),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
            children: <Widget>[
              _TelemetryCard(onResetId: () => _resetInstallId(context)),
              const SizedBox(height: 16),
              SettingsGroup(
                children: <Widget>[
                  SettingTile(
                    icon: Icons.description_outlined,
                    title: '隐私政策',
                    value: '查看全文',
                    showDivider: false,
                    onTap: () => openPrivacyPolicy(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const _PrivacyNoticeCard(),
              const SizedBox(height: 16),
              ValueListenableBuilder<List<String>>(
                valueListenable: searchHistory,
                builder:
                    (BuildContext context, List<String> history, _) {
                      return SettingsGroup(
                        children: <Widget>[
                          SettingTile(
                            icon: Icons.history_rounded,
                            title: '清空搜索历史',
                            value: history.isEmpty
                                ? '暂无记录'
                                : '${history.length} 条',
                            showDivider: false,
                            onTap: history.isEmpty
                                ? null
                                : () => _confirmClearSearchHistory(context),
                          ),
                        ],
                      );
                    },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TelemetryCard extends StatelessWidget {
  const _TelemetryCard({required this.onResetId});

  final VoidCallback onResetId;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: telemetryEnabledNotifier,
      builder: (BuildContext context, bool enabled, _) {
        return SettingsGroup(
          children: <Widget>[
            SettingTile(
              icon: Icons.bar_chart_rounded,
              title: '匿名使用统计',
              trailing: Switch(
                value: enabled,
                onChanged: (bool value) => saveTelemetryEnabled(value),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            SettingTile(
              icon: Icons.refresh_rounded,
              title: '重置匿名标识',
              value: '仅用于去重',
              showDivider: false,
              onTap: onResetId,
            ),
          ],
        );
      },
    );
  }
}

class _PrivacyNoticeCard extends StatelessWidget {
  const _PrivacyNoticeCard();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '数据与隐私说明',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          _bullet(
            colors,
            '开启「匿名使用统计」后，仅上报匿名随机安装 ID、应用版本号、操作系统平台与基础启动事件，用于了解版本分布与排查问题。',
          ),
          const SizedBox(height: 8),
          _bullet(
            colors,
            '绝不收集：观看记录、收藏列表、搜索关键词、WebDAV 账号密码、设备序列号或任何个人身份信息。',
          ),
          const SizedBox(height: 8),
          _bullet(
            colors,
            '所有追剧记录与偏好均仅保存在本机（或您自行配置的 WebDAV 网盘中）；关闭上方开关后将立即停止一切统计上报。',
          ),
        ],
      ),
    );
  }

  Widget _bullet(AppColors colors, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 6, right: 8),
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.accentText,
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
