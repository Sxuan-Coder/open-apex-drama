import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'app_bottom_nav.dart';

/// 桌面宽窗（≥720）左侧导航：平实底色 + 分组标签 + 圆角选中块。
///
/// 条目比移动底部导航多「榜单 / 最近更新」两页；[AppNavEntry.tab]
/// 映射到 AppShell 的 IndexedStack 页索引（0 首页 … 6 我的）。
/// 颜色全部走 [AppColors] 令牌，明暗模式共用同一套取色逻辑。
class AppSideNav extends StatelessWidget {
  const AppSideNav({
    super.key,
    required this.index,
    required this.onChanged,
    this.focusNodes,
    this.onNavFocusChange,
    this.collapsed = false,
    this.onToggleCollapse,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final List<FocusNode>? focusNodes;
  final ValueChanged<bool>? onNavFocusChange;

  /// 收起态只显示图标（底部按钮切换，状态由 AppShell 持有）。
  final bool collapsed;
  final VoidCallback? onToggleCollapse;

  static const double width = 196;
  static const double collapsedWidth = 74;

  /// 实际占用宽度：左侧有安全区（横屏刘海）时背景延伸进去，条目区不变窄。
  static double widthOf(BuildContext context, {required bool collapsed}) =>
      (collapsed ? collapsedWidth : width) + MediaQuery.paddingOf(context).left;

  static const List<AppNavEntry> entries = <AppNavEntry>[
    AppNavEntry(
      label: '首页',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      tab: 0,
    ),
    AppNavEntry(
      label: '分类',
      icon: Icons.grid_view_outlined,
      selectedIcon: Icons.grid_view_rounded,
      tab: 1,
    ),
    AppNavEntry(
      label: '看剧',
      icon: Icons.play_circle_outline_rounded,
      selectedIcon: Icons.play_circle_rounded,
      tab: 2,
    ),
    AppNavEntry(
      label: '榜单',
      icon: Icons.emoji_events_outlined,
      selectedIcon: Icons.emoji_events_rounded,
      tab: 3,
    ),
    AppNavEntry(
      label: '最近更新',
      icon: Icons.schedule_outlined,
      selectedIcon: Icons.schedule_rounded,
      tab: 4,
    ),
    AppNavEntry(
      label: '追剧',
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_rounded,
      tab: 5,
    ),
    AppNavEntry(
      label: '我的',
      icon: Icons.person_outline_rounded,
      selectedIcon: Icons.person_rounded,
      tab: 6,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;

    final List<Widget> navItems = <Widget>[];
    for (int i = 0; i < entries.length; i++) {
      final AppNavEntry entry = entries[i];
      if (!collapsed && i == 0) {
        navItems.add(const _NavSectionLabel('发现'));
      }
      if (!collapsed && i == 5) {
        navItems.add(const _NavSectionLabel('个人'));
      }
      navItems.add(
        _SideNavItem(
          entry: entry,
          selected: entry.tab == index,
          collapsed: collapsed,
          onTap: () => onChanged(entry.tab),
          focusNode: focusNodes?[entry.tab],
          onFocusChange: onNavFocusChange,
        ),
      );
    }

    // 收起/展开直接切换宽度：若用 AnimatedContainer 做宽度过渡，文字与
    // 图标会在中间宽度瞬间挤压溢出（桌面侧栏测试会直接报 RenderFlex）。
    return Container(
      width: widthOf(context, collapsed: collapsed),
      decoration: BoxDecoration(
        color: colors.navBar,
        border: Border(right: BorderSide(color: colors.hairline, width: 0.8)),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                collapsed ? 0 : 16,
                18,
                collapsed ? 0 : 14,
                14,
              ),
              child: collapsed
                  ? Center(
                      child: Image.asset(
                        'assets/images/logo-transparent.png',
                        width: 32,
                        height: 32,
                      ),
                    )
                  : Row(
                      children: <Widget>[
                        Image.asset(
                          'assets/images/logo-transparent.png',
                          width: 34,
                          height: 34,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                'ApexDrama',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  height: 1.15,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.2,
                                  color: colors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '短剧放映厅',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  height: 1.2,
                                  color: colors.textTertiary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
            Container(
              height: 0.8,
              margin: EdgeInsets.symmetric(horizontal: collapsed ? 16 : 14),
              color: colors.hairline,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.only(top: collapsed ? 8 : 2, bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: navItems,
                ),
              ),
            ),
            if (onToggleCollapse != null)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  collapsed ? 10 : 12,
                  0,
                  collapsed ? 10 : 12,
                  10,
                ),
                child: Tooltip(
                  message: collapsed ? '展开侧边栏' : '收起侧边栏',
                  child: Material(
                    color: colors.surfaceMuted.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onToggleCollapse,
                      child: SizedBox(
                        height: 38,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(
                            mainAxisAlignment: collapsed
                                ? MainAxisAlignment.center
                                : MainAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                collapsed
                                    ? Icons.keyboard_double_arrow_right_rounded
                                    : Icons.keyboard_double_arrow_left_rounded,
                                size: 18,
                                color: colors.textSecondary,
                              ),
                              if (!collapsed) ...<Widget>[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '收起',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.2,
                                      fontWeight: FontWeight.w500,
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NavSectionLabel extends StatelessWidget {
  const _NavSectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 16, 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.2,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.4,
          color: colors.textTertiary,
        ),
      ),
    );
  }
}

class _SideNavItem extends StatelessWidget {
  const _SideNavItem({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.collapsed = false,
    this.focusNode,
    this.onFocusChange,
  });

  final AppNavEntry entry;
  final bool selected;
  final VoidCallback onTap;

  /// 收起态：只剩图标居中，标签移到 Tooltip 上。
  final bool collapsed;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final Color iconColor = selected ? colors.brand : colors.textSecondary;
    final Color textColor = selected ? colors.accentText : colors.textSecondary;

    final Widget capsule = Material(
      color: selected ? colors.accentSoft : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected ? colors.accentSoftBorder : Colors.transparent,
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        onFocusChange: onFocusChange,
        hoverColor: colors.brand.withValues(alpha: 0.07),
        splashColor: colors.brand.withValues(alpha: 0.10),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? 0 : 10,
            vertical: 11,
          ),
          child: Row(
            mainAxisAlignment: collapsed
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: <Widget>[
              if (!collapsed)
                Container(
                  width: 3,
                  height: 16,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: selected ? colors.brand : Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              Icon(
                selected ? entry.selectedIcon : entry.icon,
                size: 19,
                color: iconColor,
              ),
              if (!collapsed) ...<Widget>[
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.2,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: textColor,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Semantics(
        button: true,
        selected: selected,
        label: entry.label,
        child: collapsed
            ? Tooltip(message: entry.label, child: capsule)
            : capsule,
      ),
    );
  }
}
