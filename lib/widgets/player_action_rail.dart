import 'package:flutter/material.dart';

/// 播放页操作栏的一项。
@immutable
class PlayerRailItem {
  const PlayerRailItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
    this.iconColor,
    this.gapBefore = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// 可选 tooltip；「播放设置」用它给测试和辅助功能一个稳定入口。
  final String? tooltip;

  /// 覆盖图标颜色（如收藏选中态的金色）；不传用默认白色。
  final Color? iconColor;

  /// 竖排时与上一项的间距。
  final double gapBefore;
}

/// 画面上的操作栏：竖排为常态，Duo 立放时横排（[axis]）。
class PlayerActionRail extends StatelessWidget {
  const PlayerActionRail({
    super.key,
    required this.items,
    this.iconSize = 27,
    this.axis = Axis.vertical,
    this.fitHeight = false,
  });

  final List<PlayerRailItem> items;
  final double iconSize;
  final Axis axis;

  /// 竖排且高度受限时自己收拢：放不下带文字的一列就只留图标（44pt 一格），
  /// 再放不下把末尾几项收进「更多」——与竖栏里的 [PlayerStripRail] 同一套
  /// 退让，功能不减。默认关闭，按内容的自然高度排。
  final bool fitHeight;

  /// 带文字竖排时的自然高度。
  double _labelledHeight(BuildContext context) {
    // 图标 + 间隔 4 + 随系统字号变化的一行文字。
    final double item =
        iconSize + 4 + MediaQuery.textScalerOf(context).scale(10.5) * 1.2 + 1;
    double height = items.length * item;
    for (final PlayerRailItem item in items.skip(1)) {
      height += item.gapBefore;
    }
    return height;
  }

  @override
  Widget build(BuildContext context) {
    if (!fitHeight || axis != Axis.vertical) {
      return _labelled();
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        if (!box.hasBoundedHeight ||
            box.maxHeight >= _labelledHeight(context)) {
          return _labelled();
        }
        final List<Widget> icons = _iconItems(items, box.maxHeight);
        return Column(mainAxisSize: MainAxisSize.min, children: icons);
      },
    );
  }

  Widget _labelled() {
    return Flex(
      direction: axis,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final (int index, PlayerRailItem item) in items.indexed) ...[
          if (index > 0)
            axis == Axis.vertical
                ? SizedBox(height: item.gapBefore)
                : const SizedBox(width: 28),
          _RailAction(item: item, iconSize: iconSize),
        ],
      ],
    );
  }
}

/// Duo 竖栏里的操作栏：按竖栏剩余高度自适应，绝不溢出。
///
/// 依次退让：带文字 → 只留图标 → 末尾几项收进「更多」菜单。
/// [items] 靠前的优先保留（HIG：竖栏空间不足时自下而上溢出）。
class PlayerStripRail extends StatelessWidget {
  const PlayerStripRail({super.key, required this.items, this.reserve = 0});

  final List<PlayerRailItem> items;

  /// 栏顶可能再被状态区占去的高度（见 `DuoStrip.growthOf`）：按扣掉它之后
  /// 的高度决定放几项，状态区长高时不用等数据传到就已经让开了。
  final double reserve;

  static const double _target = _iconTarget;

  /// 外屏横向最紧：竖栏下沿停在主屏幕指示条（34pt）之上，四格紧挨着贴底排
  /// （条目多于四个时末尾一格是「更多」），顶端在 256pt，状态区长到最高
  /// （250pt）也盖不到第一项。44pt 的点按区里图标只有 24pt，不留额外间距
  /// 看起来也不挤。
  static const double _iconGap = 0;
  static const double _labelGap = 16;

  /// 低于此高度（外屏横向）只放图标，留出够大的点按间距。
  static const double _labelMinHeight = 300;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final double height = box.maxHeight - reserve;
        // 图标 27 + 间隔 4 + 随系统字号变化的一行文字。
        final double labelled =
            27 + 4 + MediaQuery.textScalerOf(context).scale(10.5) * 1.2 + 1;
        final double itemHeight = labelled < _target ? _target : labelled;
        final double needed =
            items.length * itemHeight + (items.length - 1) * _labelGap;
        if (height >= _labelMinHeight && height >= needed) {
          return _column(_labelGap, <Widget>[
            for (final PlayerRailItem item in items)
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: _target,
                  minHeight: _target,
                ),
                child: _RailAction(item: item),
              ),
          ]);
        }
        final List<Widget> icons = _iconItems(items, height);
        if (icons.isEmpty) {
          return const SizedBox.shrink();
        }
        return _column(_iconGap, icons);
      },
    );
  }

  /// 贴底排（见播放页 `_buildStripRail`）。
  Widget _column(double gap, List<Widget> children) => Align(
    alignment: Alignment.bottomCenter,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: gap,
      children: children,
    ),
  );
}

/// 只留图标的一列，每项 [_iconTarget] 见方、紧挨着排；[height] 里放不下
/// 全部时末尾几项收进「更多」，一项都放不下返回空。
List<Widget> _iconItems(List<PlayerRailItem> items, double height) {
  final int capacity = (height / _iconTarget).floor();
  if (capacity <= 0) {
    return const <Widget>[];
  }
  final int shown = items.length <= capacity ? items.length : capacity - 1;
  return <Widget>[
    for (final PlayerRailItem item in items.take(shown))
      IconButton(
        tooltip: item.tooltip ?? item.label,
        onPressed: item.onTap,
        icon: Icon(item.icon, size: 24, color: _colorOf(item)),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        constraints: const BoxConstraints.tightFor(
          width: _iconTarget,
          height: _iconTarget,
        ),
      ),
    if (shown < items.length)
      SizedBox.square(
        dimension: _iconTarget,
        child: PopupMenuButton<PlayerRailItem>(
          tooltip: '更多',
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
          onSelected: (PlayerRailItem item) => item.onTap(),
          itemBuilder: (BuildContext context) =>
              <PopupMenuEntry<PlayerRailItem>>[
                for (final PlayerRailItem item in items.skip(shown))
                  PopupMenuItem<PlayerRailItem>(
                    value: item,
                    child: Text(item.tooltip ?? item.label),
                  ),
              ],
        ),
      ),
  ];
}

/// 只留图标时每项的点按区（HIG：不小于 44pt）。
const double _iconTarget = 44;

Color _colorOf(PlayerRailItem item) =>
    item.iconColor ?? Colors.white.withValues(alpha: 0.94);

class _RailAction extends StatelessWidget {
  const _RailAction({required this.item, this.iconSize = 27});

  final PlayerRailItem item;

  /// 图标尺寸（竖屏常显档缩小，见播放页 `_buildActionRail`）。
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final Widget action = Semantics(
      button: true,
      label: item.label,
      child: InkResponse(
        onTap: item.onTap,
        radius: 26,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              item.icon,
              size: iconSize,
              color: _colorOf(item),
              shadows: <Shadow>[
                Shadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 8,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              item.label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.2,
                color: Colors.white.withValues(alpha: 0.86),
                shadows: <Shadow>[
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final String? tooltip = item.tooltip;
    return tooltip == null ? action : Tooltip(message: tooltip, child: action);
  }
}
