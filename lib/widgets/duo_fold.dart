import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:foldable/foldable.dart';

/// Apple 给出的折痕宽度：内屏正中 40pt。
const double _kFoldWidth = 40;

/// 区域数据未到时，窗口至少这么宽才假定正中有折痕：两侧各排得下一个手机
/// 宽的窗格。外屏立放时铰链同样是半开，但那块屏上没有折痕。
const double _kAssumedFoldMinWidth = 800;

/// 半折时双栏的分法：左栏宽 [leading]，中间空出 [gap] 给折痕。
typedef DuoFoldSplit = ({double leading, double gap});

/// 设备半折且窗口横向时，让两栏各占折痕一侧（HIG：内屏左右两半对称）；
/// 平放、竖向或非折叠设备返回空，双栏沿用各页自己的比例。
///
/// [context] 须在 HorizontalInsetPane 之外：折痕以整个窗口定位，扣掉安全区后
/// 的宽度算不出正中。[contentLeft] 是双栏左边缘的窗口横坐标。
DuoFoldSplit? duoFoldSplit(BuildContext context, {required double contentLeft}) =>
    _foldSplit(context, MediaQuery.sizeOf(context), contentLeft);

/// [duoFoldSplit] 的窗格内版本，给两侧页边距同为 [margin] 的双列列表用：
/// 标签页拿不到 HorizontalInsetPane 之外的 context。
///
/// 窗格把扣掉的水平安全区从 padding 里清零、viewPadding 原样保留，两者之差
/// 就是窗格在窗口里的位置，据此还原整窗宽度；在窗格之外差为零，同样可用。
/// 只清 padding、不缩宽度的 SafeArea 不是窗格，其内不能这样还原。
/// 折痕数据异常、有一列排不下时返回空。
DuoFoldSplit? duoFoldSplitInPane(
  BuildContext context, {
  required double margin,
}) {
  final Size pane = MediaQuery.sizeOf(context);
  final EdgeInsets view = MediaQuery.viewPaddingOf(context);
  final EdgeInsets padding = MediaQuery.paddingOf(context);
  final double left = math.max(0, view.left - padding.left);
  final double right = math.max(0, view.right - padding.right);
  final DuoFoldSplit? split = _foldSplit(
    context,
    Size(left + pane.width + right, pane.height),
    left + margin,
  );
  if (split == null ||
      split.leading <= 0 ||
      pane.width - margin * 2 - split.leading - split.gap <= 0) {
    return null;
  }
  return split;
}

/// [window] 是整窗尺寸，[contentLeft] 是双栏左边缘的窗口横坐标。
DuoFoldSplit? _foldSplit(BuildContext context, Size window, double contentLeft) {
  if (DuoMediaQuery.statusOf(context) != HingeStatus.partiallyOpen ||
      window.width <= window.height) {
    return null;
  }
  final double center = window.width / 2;
  double start = center - _kFoldWidth / 2;
  double end = center + _kFoldWidth / 2;
  bool reported = false;
  for (final ReservedRegion region in DuoMediaQuery.regionsOf(context)) {
    final Rect bounds = region.bounds;
    // 区域数据比姿态晚到：只认竖直且穿过窗口正中的折痕，旧方向的残留不用。
    // isActive 同样滞后，以姿态为准。
    if (region.kind == ReservedRegionKind.division &&
        bounds.width < bounds.height &&
        bounds.left <= center &&
        bounds.right >= center) {
      reported = true;
      start = bounds.left < start ? bounds.left : start;
      end = bounds.right > end ? bounds.right : end;
    }
  }
  if (!reported && window.width < _kAssumedFoldMinWidth) {
    return null;
  }
  return (leading: start - contentLeft, gap: end - start);
}

/// 多列列表的一行：各列等宽，相隔 [gap]。恰好两列且给了 [fold] 时，首列止于
/// 折痕、次列起于折痕另一侧，外侧边距不动，卡片不压折痕（HIG：网格保持
/// 边距，只加宽铰链处的间距）。
///
/// 两种排法是同一棵组件树，只有尺寸不同：开合不会重建卡片。
class DuoFoldRow extends StatelessWidget {
  const DuoFoldRow({
    super.key,
    required this.fold,
    required this.gap,
    required this.children,
  });

  final DuoFoldSplit? fold;
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final DuoFoldSplit? fold = children.length == 2 ? this.fold : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < children.length; i++) ...<Widget>[
          if (i > 0) SizedBox(width: fold?.gap ?? gap),
          // flex 为 0 的 Expanded 不参与均分，按子组件自身宽度排；首列半折时
          // 借此定宽，组件类型不变。
          Expanded(
            flex: i == 0 && fold != null ? 0 : 1,
            child: i == 0
                ? SizedBox(width: fold?.leading, child: children[i])
                : children[i],
          ),
        ],
      ],
    );
  }
}
