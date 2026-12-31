import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'app_bottom_nav.dart';

/// iPhone Duo 竖栏姿态的标签栏：放进 [DuoStrip]，竖排在状态区下方、贴底。
///
/// 目的地与顺序直接取 [AppBottomNav.entries]（Apple HIG：各姿态下控件相对
/// 位置保持一致）。高度够时图标下带文字，不够时只留图标。
class DuoTabBar extends StatelessWidget {
  const DuoTabBar({
    super.key,
    required this.index,
    required this.onChanged,
    this.focusNodes,
    this.onNavFocusChange,
    this.immersive = false,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final List<FocusNode>? focusNodes;
  final ValueChanged<bool>? onNavFocusChange;

  /// 身后是铺满的视频 / 海报：固定用深色玻璃与浅色图标，不随主题变。
  final bool immersive;

  static const double _maxWidth = 64;
  static const double _labeledExtent = 56;

  /// 只有图标时的高度，iOS 默认的点按尺寸。
  static const double _iconExtent = 44;

  /// 竖栏被挤压时每项最矮压到这里（HIG 的下限是 28），再不够才滚动。
  static const double _minExtent = 32;
  static const double _padding = 4;

  /// 栏宽固定，文字再放大会挤出胶囊，故封顶。
  static const double _maxTextScale = 1.3;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = immersive ? AppColors.dark : context.colors;
    final Color background = immersive
        ? Colors.black.withValues(alpha: 0.46)
        : colors.navBar.withValues(alpha: 0.78);
    final Color border = immersive
        ? Colors.white.withValues(alpha: 0.16)
        : colors.hairline;
    final Color selectedColor = immersive || context.isDark
        ? colors.brand
        : colors.brandDeep;
    final Color normalColor = immersive
        ? Colors.white.withValues(alpha: 0.84)
        : colors.textTertiary;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _maxTextScale,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final int count = AppBottomNav.entries.length;
          final double room = constraints.maxHeight - _padding * 2;
          final bool showLabels = room >= count * _labeledExtent;
          // 外屏横向本就只够放图标；别的应用的实时活动再把灵动岛撑高，
          // 或画中画把窗口压矮时，五项按 44 也排不下：等比压缩，保证每一项
          // 都完整露出、都点得到。
          final double extent = showLabels
              ? _labeledExtent
              : (room / count).clamp(_minExtent, _iconExtent);
          final double width = math.min(_maxWidth, constraints.maxWidth);
          return SizedBox(
            width: width,
            child: Material(
              color: background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(width / 2),
                side: BorderSide(color: border, width: 0.8),
              ),
              clipBehavior: Clip.antiAlias,
              // 压到下限仍装不下（键盘弹起等）时才滚动，不溢出。
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: _padding),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final AppNavEntry entry in AppBottomNav.entries)
                      _DuoTabItem(
                        entry: entry,
                        selected: entry.tab == index,
                        color: entry.tab == index ? selectedColor : normalColor,
                        extent: extent,
                        showLabel: showLabels,
                        onTap: () => onChanged(entry.tab),
                        focusNode: focusNodes?[entry.tab],
                        onFocusChange: onNavFocusChange,
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DuoTabItem extends StatelessWidget {
  const _DuoTabItem({
    required this.entry,
    required this.selected,
    required this.color,
    required this.extent,
    required this.showLabel,
    required this.onTap,
    this.focusNode,
    this.onFocusChange,
  });

  final AppNavEntry entry;
  final bool selected;
  final Color color;
  final double extent;
  final bool showLabel;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final Widget item = InkWell(
      onTap: onTap,
      focusNode: focusNode,
      onFocusChange: onFocusChange,
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        height: extent,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            AnimatedScale(
              scale: selected ? 1.05 : 1,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: Icon(
                selected ? entry.selectedIcon : entry.icon,
                size: 24,
                color: color,
              ),
            ),
            if (showLabel) ...<Widget>[
              const SizedBox(height: 3),
              ExcludeSemantics(
                child: Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: entry.label,
      child: showLabel
          ? item
          : Tooltip(
              message: entry.label,
              excludeFromSemantics: true,
              child: item,
            ),
    );
  }
}
