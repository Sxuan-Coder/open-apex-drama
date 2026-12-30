import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Filter chip. Selected uses the tinted brand surface (soft blue fill +
/// brand-tinted border and text) so selected filters stay calm next to posters.
class SoftChip extends StatelessWidget {
  const SoftChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.dense = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// 长按动作（搜索历史用来删单条）；为空时不注册长按手势。
  final VoidCallback? onLongPress;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double radius = dense ? 8 : 10;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.accentSoft : colors.surface,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 11 : 14,
              vertical: dense ? 5.5 : 8,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: selected
                    ? colors.accentSoftBorder
                    : colors.hairline,
                width: 0.8,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: dense ? 11.5 : 12.5,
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
