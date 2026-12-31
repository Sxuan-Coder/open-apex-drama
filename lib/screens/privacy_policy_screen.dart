import 'package:flutter/material.dart';

import '../app_state/project_info.dart';
import '../services/external_link.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';

/// 在线隐私政策地址（与仓库 docs/privacy.md 同步维护）。
final String privacyPolicyOnlineUrl =
    '$projectRepoUrl/blob/master/docs/privacy.md';

const String _kEffectiveDateText = '生效日期：2026年12月31日';

const String _kIntroText =
    'ApexDrama 是一款免费的开源客户端，无需注册账号，不含广告或第三方统计 SDK，'
    '也绝不出售个人数据。';

/// 与 docs/privacy.md 中文版内容保持一致，内置离线可读，修改时两处同步。
const List<_PolicySection> _kSections = <_PolicySection>[
  _PolicySection('1. 匿名使用统计（遥测）', <String>[
    '为了解版本分布和运行状况，应用仅收集极简的匿名启动事件，'
        '包括随机生成的匿名安装标识、应用版本号、操作系统平台和事件发生时间，'
        '不包含观看记录、收藏、搜索词或任何账号信息。',
    '该功能默认开启，你可以随时在「设置 → 隐私设置 → 匿名使用统计」中关闭。'
        '关闭后不再发送任何遥测数据，也不影响应用的任何功能。',
    '我们绝不收集设备序列号、IMEI、MAC 地址、通讯录、位置信息或其他个人身份标识。',
  ]),
  _PolicySection('2. 本地数据与 WebDAV 同步', <String>[
    '你的观看历史、收藏、搜索记录和应用偏好仅保存在本机。'
        '你可以在应用内清理记录，或通过清除应用数据、卸载应用彻底移除。',
    'WebDAV 同步完全可选，只有你自行配置服务器后才会启用。'
        '观看历史、收藏及相关设置会在你的设备与你自己的 WebDAV 服务商之间直接同步，'
        '不经过我们的服务器。WebDAV 用户名和密码仅保存在本机，只用于登录你的网盘。',
    '请注意：WebDAV 传输是否加密取决于你的服务器是否使用 HTTPS；'
        '本地数据存放在操作系统标准的应用数据目录中。',
  ]),
  _PolicySection('3. 第三方服务', <String>[
    '为实现内容播放与软件更新，应用会直接向第三方服务发起网络请求，'
        '对方会按其各自的隐私政策处理你的 IP 地址及常规网络请求头，'
        '包括：内容平台与视频 CDN（获取目录、搜索结果、弹幕和视频流）、'
        '请求签名服务（解析播放地址），以及 GitHub 和下载镜像/CDN（检查更新和下载安装包）。',
  ]),
  _PolicySection('4. 数据保留与删除', <String>[
    '本机数据完全由你掌控，直到你主动删除或重置。',
    '服务器上的匿名遥测记录及相关日志最多保留 90 天，'
        '到期后删除或汇总为不可识别个体的统计数据。'
        '你也可以随时在隐私设置中点击「重置匿名标识」，'
        '使后续统计与之前的记录断开关联。',
  ]),
  _PolicySection('5. 联系我们与政策更新', <String>[
    '如对本政策有任何疑问，或希望删除与你匿名安装标识关联的服务器端遥测记录，'
        '欢迎前往 GitHub Issues（点击底部按钮可在线查看并反馈）提交反馈。',
    '政策如有更新，会在在线版本页面公布并更新生效日期。',
  ]),
];

/// 打开隐私政策阅读页。
void openPrivacyPolicy(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const PrivacyPolicyScreen(),
    ),
  );
}

/// 内置隐私政策阅读页：离线可看，无需跳外部浏览器；底部提供在线版本入口。
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalFormPadding(context);

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: '隐私政策'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  Text(
                    _kEffectiveDateText,
                    style: TextStyle(fontSize: 12.5, color: colors.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _kIntroText,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.65,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  for (final _PolicySection section in _kSections) ...<Widget>[
                    _SectionCard(section: section),
                    const SizedBox(height: 12),
                  ],
                  const SizedBox(height: 4),
                  AppPillButton(
                    label: '在 GitHub 查看在线版本',
                    icon: Icons.open_in_new_rounded,
                    tone: AppButtonTone.tonal,
                    expand: true,
                    onPressed: () =>
                        openInBrowser(context, privacyPolicyOnlineUrl),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.section});

  final _PolicySection section;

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
            section.title,
            style: TextStyle(
              fontSize: 15,
              height: 1.3,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          for (final String paragraph in section.paragraphs) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              paragraph,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.65,
                color: colors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PolicySection {
  const _PolicySection(this.title, this.paragraphs);

  final String title;
  final List<String> paragraphs;
}
