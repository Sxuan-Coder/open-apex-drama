import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 导航条目数据：[tab] 是在 AppShell 的 IndexedStack 中的页索引。
/// 桌面侧边栏有 7 页（含榜单 / 最近更新），移动底部导航只有 5 页，
/// 两边条目表各自维护、各自映射到同一套页索引，互不影响。
class AppNavEntry {
  const AppNavEntry({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.tab,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final int tab;
}

class AppBottomNav extends StatelessWidget {
  const AppBottomNav({
    super.key,
    required this.index,
    required this.onChanged,
    this.focusNodes,
    this.onNavFocusChange,
  });

  final int index;
  final ValueChanged<int> onChanged;

  /// 外部持有的焦点节点（TV 端「返回」要把焦点收回导航时用）。
  final List<FocusNode>? focusNodes;

  /// 导航条目获得/失去焦点时回调，供外层判断「焦点是否已在导航上」。
  final ValueChanged<bool>? onNavFocusChange;

  /// 页索引须与 AppShell 的 IndexedStack 子顺序一致：
  /// 0 首页 / 1 分类 / 2 看剧 / 3 榜单 / 4 最近更新 / 5 追剧 / 6 我的。
  /// 移动端不展示 3、4（仍可从首页入口 push 进入）。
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
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.navBar,
        border: Border(top: BorderSide(color: colors.hairline, width: 0.8)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Row(
            children: <Widget>[
              for (final AppNavEntry entry in entries)
                Expanded(
                  child: _NavItem(
                    entry: entry,
                    selected: entry.tab == index,
                    onTap: () => onChanged(entry.tab),
                    focusNode: focusNodes?[entry.tab],
                    onFocusChange: onNavFocusChange,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.focusNode,
    this.onFocusChange,
  });

  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  final AppNavEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final Color color = selected
        ? (context.isDark ? colors.brand : colors.brandDeep)
        : colors.textTertiary;

    return Semantics(
      button: true,
      selected: selected,
      label: entry.label,
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        onFocusChange: onFocusChange,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 48,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: 40,
                height: 25,
                decoration: BoxDecoration(
                  color: selected ? colors.accentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Icon(
                  selected ? entry.selectedIcon : entry.icon,
                  size: 21,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 180),
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? colors.accentText : color,
                ),
                child: Text(entry.label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
