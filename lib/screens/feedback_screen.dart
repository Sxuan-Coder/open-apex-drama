import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/project_info.dart';
import '../services/diagnostic_log.dart';
import '../services/external_link.dart';
import '../services/net_diagnostics.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/duo_layout.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// 打开意见反馈页。
///
/// [fallbackReason] 非空（首页回退演示数据时点横幅「反馈」进来）时，
/// 页面顶部给出本次失败的一键反馈入口：诊断日志与网络探针会自动附到
/// 预填的 GitHub Issue 里，不用用户再手动复制粘贴。
void openFeedback(BuildContext context, {String? fallbackReason}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) =>
          FeedbackScreen(fallbackReason: fallbackReason),
    ),
  );
}

/// 意见反馈页：无后端依赖，通过 GitHub Issues 预填模板与脱敏诊断日志收集反馈。
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key, this.fallbackReason});

  /// 本次回退演示数据的原因（来自首页降级横幅）；null 为普通反馈入口。
  final String? fallbackReason;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  String _versionLabel = '未知';
  bool _copyingLog = false;
  bool _submittingFallback = false;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (!mounted) {
        return;
      }
      setState(() => _versionLabel = '${info.version}+${info.buildNumber}');
    } catch (_) {
      // 忽略版本读取异常，沿用默认值。
    }
  }

  String _envBlock() {
    return '应用版本：$_versionLabel\n'
        '运行平台：${Platform.operatingSystem}\n'
        '系统版本：${Platform.operatingSystemVersion}';
  }

  Future<void> _openIssue({
    required String label,
    required String titlePrefix,
    required String promptBody,
  }) async {
    final Uri uri = Uri.parse('$projectRepoUrl/issues/new').replace(
      queryParameters: <String, String>{
        'labels': label,
        'title': titlePrefix,
        'body': '$promptBody\n\n### 运行环境\n```\n${_envBlock()}\n```\n',
      },
    );
    await openInBrowser(context, uri.toString());
  }

  /// 回退演示数据时的一键反馈：诊断日志（脱敏、只取尾部控制 URL 长度）
  /// 与网络探针结果一起预填进 GitHub Issue，用户点开后确认即可发出。
  Future<void> _submitFallbackFeedback() async {
    if (_submittingFallback) return;
    setState(() => _submittingFallback = true);
    try {
      final String report = await DiagnosticLog.instance.buildReport(
        appVersion: _versionLabel,
        platform: Platform.operatingSystem,
        osVersion: Platform.operatingSystemVersion,
      );
      final String network = await summarizeNetwork();
      final String excerpt = report.length > 3000
          ? report.substring(report.length - 3000)
          : report;
      final String reason = widget.fallbackReason ?? '真实数据拉取失败';
      await _openIssue(
        label: 'bug',
        titlePrefix: '[Bug] 真实数据拉取失败回退演示数据 ',
        promptBody:
            '### 问题描述\n'
            '打开首页时真实数据拉取失败，已自动回退到演示数据。\n'
            '失败原因（应用提示）：$reason\n\n'
            '### 复现步骤\n'
            '1. 打开应用首页\n'
            '2. 观察顶部「演示数据」横幅\n\n'
            '### 网络情况\n'
            '```\n$network\n```\n\n'
            '### 诊断日志（脱敏，节选尾部）\n'
            '```\n$excerpt\n```\n',
      );
    } catch (_) {
      _snack('反馈信息生成失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() => _submittingFallback = false);
      }
    }
  }

  Future<void> _copyTemplate() async {
    final String template =
        '【问题 / 建议描述】\n\n【复现步骤（如为问题）】\n1. \n2. \n\n【运行环境】\n${_envBlock()}';
    await Clipboard.setData(ClipboardData(text: template));
    _snack('反馈模板与环境信息已复制');
  }

  Future<void> _copyDiagnostics() async {
    if (_copyingLog) {
      return;
    }
    setState(() => _copyingLog = true);
    try {
      final String report = await DiagnosticLog.instance.buildReport(
        appVersion: _versionLabel,
        platform: Platform.operatingSystem,
        osVersion: Platform.operatingSystemVersion,
      );
      await Clipboard.setData(ClipboardData(text: report));
      _snack('脱敏诊断日志已复制，可粘贴到反馈中');
    } catch (_) {
      _snack('日志导出失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() => _copyingLog = false);
      }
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
        const PageHeader(title: '意见反馈'),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
            children: <Widget>[
              if (widget.fallbackReason != null) ...<Widget>[
                _FallbackFeedbackCard(
                  reason: widget.fallbackReason!,
                  submitting: _submittingFallback,
                  onSubmit: _submitFallbackFeedback,
                ),
                const SizedBox(height: 16),
              ],
              SettingsGroup(
                children: <Widget>[
                  SettingTile(
                    icon: Icons.bug_report_outlined,
                    title: '报告问题 / 播放异常',
                    value: 'GitHub Issue',
                    onTap: () => _openIssue(
                      label: 'bug',
                      titlePrefix: '[Bug] ',
                      promptBody: '### 问题描述\n\n### 复现步骤\n1. \n2. \n',
                    ),
                  ),
                  SettingTile(
                    icon: Icons.lightbulb_outline_rounded,
                    title: '提交功能建议',
                    value: 'GitHub Issue',
                    onTap: () => _openIssue(
                      label: 'enhancement',
                      titlePrefix: '[建议] ',
                      promptBody: '### 期望功能\n\n### 使用场景\n',
                    ),
                  ),
                  SettingTile(
                    icon: Icons.copy_all_rounded,
                    title: '复制环境信息与反馈模板',
                    value: '无账号可用',
                    onTap: _copyTemplate,
                  ),
                  SettingTile(
                    icon: Icons.article_outlined,
                    title: '复制脱敏诊断日志',
                    value: _copyingLog ? '生成中…' : '排查故障用',
                    showDivider: false,
                    onTap: _copyingLog ? null : _copyDiagnostics,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const _FaqCard(),
            ],
          ),
        ),
      ],
    );
  }
}

/// 回退演示数据时从首页横幅进来才看到的卡片：说明发生了什么，
/// 并给出附带诊断日志与网络探针的一键反馈入口。
class _FallbackFeedbackCard extends StatelessWidget {
  const _FallbackFeedbackCard({
    required this.reason,
    required this.submitting,
    required this.onSubmit,
  });

  final String reason;
  final bool submitting;
  final VoidCallback onSubmit;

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
            '真实数据拉取失败，已回退演示数据',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '失败原因：$reason\n当前页面显示的是离线演示数据，不是真实内容。'
            '点下面按钮反馈时会自动附上脱敏诊断日志与网络探针结果（DNS / HTTPS 连通性、'
            '代理环境变量是否存在），有助于定位是网络、代理还是服务端问题。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: submitting ? null : onSubmit,
            child: Text(submitting ? '生成反馈中…' : '反馈此问题（GitHub Issue）'),
          ),
        ],
      ),
    );
  }
}

class _FaqCard extends StatelessWidget {
  const _FaqCard();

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
            '常见排查建议',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          _item(colors, '1. 播放卡顿或加载失败时，建议先切换网络或重启应用，并在反馈时附上诊断日志。'),
          const SizedBox(height: 8),
          _item(colors, '2. 更换设备或重装前，可在「设置 → WebDAV 云同步」中备份收藏与观看进度。'),
          const SizedBox(height: 8),
          _item(colors, '3. 诊断日志已自动去除个人隐私信息，仅保留事件摘要与运行环境。'),
        ],
      ),
    );
  }

  Widget _item(AppColors colors, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.55,
        color: colors.textSecondary,
      ),
    );
  }
}
