import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'duo_fold.dart';
import 'duo_layout.dart';

/// 宽内容区的「重排成两栏」公共层，依据 Apple HIG「Designing for iPhone
/// Duo」：按可用宽度排版而不是按机型；内屏是一栏手机界面加多出来的一栏，
/// 不把单列拉宽；半折时两栏各占折痕一侧，平放与半折之间尽量少动。

/// 内容区至少这么宽才分两栏：两栏各自要有一台小屏手机的内容宽度（约 328）。
const double kTwoPaneMinWidth = 680;

/// 宽 [width] 的内容区是否重排成两栏。只在 iPhone Duo 上做：平板和桌面的
/// 宽窗各有既定的版面，不跟着改。
bool reflowsToTwoPanes(BuildContext context, double width) =>
    width >= kTwoPaneMinWidth && isIPhoneDuo(context);

/// 平放时两栏之间的间距。
const double kPaneGap = 24;

/// 没拿到折痕区域前按 Apple 给的宽度预留，与 duo_fold.dart 一致。
const double _kFoldAllowance = 40;

/// 折痕带预留宽度太离谱（如分屏窗口不居中）时退回等分的下限。
const double _kMinPaneWidth = 280;

/// 折痕在页面内容区（已扣水平安全区）坐标里的位置。
@immutable
class ContentFold {
  const ContentFold({required this.center, this.start, this.end});

  /// 窗口正中，即折痕中线。
  final double center;

  /// 半折时折痕带的左右边界；平放为空。
  final double? start;
  final double? end;

  /// 页面须包在 [ContentFoldScope] 里；竖栏姿态横向窗口之外返回空。
  static ContentFold? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_ContentFoldData>()
      ?.fold;

  @override
  bool operator ==(Object other) =>
      other is ContentFold &&
      other.center == center &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(center, start, end);
}

/// 给外壳标签页用：页面在 [HorizontalInsetPane] 之下，拿到的宽度已扣掉竖栏，
/// 而折痕以整个窗口定位。这里还原窗口宽度交给 [duoFoldSplit]，再把结果换算
/// 回内容区坐标。
///
/// 须放在页面自己的 SafeArea 之外。树形固定不随姿态变化，换姿态不丢 State。
class ContentFoldScope extends StatelessWidget {
  const ContentFoldScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData data = MediaQuery.of(context);
    // 外壳扣掉的那部分：padding 已归零而 viewPadding 保留，差值即是。
    final double insetLeft = data.viewPadding.left;
    final double consumed =
        math.max(0, insetLeft - data.padding.left) +
        math.max(0, data.viewPadding.right - data.padding.right);
    final Size window = Size(data.size.width + consumed, data.size.height);
    final bool sideStrip =
        DuoPose.of(context) != null && window.width > window.height;
    return MediaQuery(
      data: data.copyWith(size: window),
      child: Builder(
        builder: (BuildContext windowContext) {
          final DuoFoldSplit? split = duoFoldSplit(
            windowContext,
            contentLeft: insetLeft,
          );
          return MediaQuery(
            data: data,
            child: _ContentFoldData(
              fold: sideStrip
                  ? ContentFold(
                      center: window.width / 2 - insetLeft,
                      start: split?.leading,
                      end: split == null ? null : split.leading + split.gap,
                    )
                  : null,
              child: child,
            ),
          );
        },
      ),
    );
  }
}

class _ContentFoldData extends InheritedWidget {
  const _ContentFoldData({required this.fold, required super.child});

  final ContentFold? fold;

  @override
  bool updateShouldNotify(_ContentFoldData oldWidget) => fold != oldWidget.fold;
}

/// 两栏分法：左栏宽 [leading]、中缝 [gap]，右栏取余下宽度。
///
/// [foldedLeading] 是半折时左栏会收到的宽度；按它定高度，折叠时下方内容
/// 不会跟着跳。
typedef PaneSplit = ({double leading, double gap, double foldedLeading});

/// 把宽 [width]、左边缘距内容区 [margin] 的一块分成两栏。
///
/// Duo 内屏横向：中缝对准屏幕正中，两栏各在一半屏上，半折时只需各让出半条
/// 折痕。其余宽窗没有折痕，两栏等分。
PaneSplit paneSplit(
  BuildContext context, {
  required double width,
  required double margin,
}) {
  final double half = (width - kPaneGap) / 2;
  final ContentFold? fold = ContentFold.maybeOf(context);
  if (fold == null) {
    return (leading: half, gap: kPaneGap, foldedLeading: half);
  }
  final double start = fold.start ?? fold.center - kPaneGap / 2;
  final double end = fold.end ?? fold.center + kPaneGap / 2;
  final double leading = start - margin;
  if (leading < _kMinPaneWidth || width - (end - margin) < _kMinPaneWidth) {
    return (leading: half, gap: kPaneGap, foldedLeading: half);
  }
  return (
    leading: leading,
    gap: end - start,
    foldedLeading: math.min(
      leading,
      fold.center - _kFoldAllowance / 2 - margin,
    ),
  );
}

/// 两栏并排：左栏按 [split] 定宽，右栏取余下宽度。[split] 为空时只有
/// [leading]，占满整行。
///
/// 两种排法共用同一个 Row，[leading] 始终是第一个孩子：折叠、展开时它的
/// Element 不换，里面的滚动位置、页码都留着。
class TwoPaneRow extends StatelessWidget {
  const TwoPaneRow({
    super.key,
    required this.split,
    required this.leading,
    this.trailing,
    this.matchHeights = false,
  });

  final PaneSplit? split;
  final Widget leading;
  final Widget? trailing;

  /// 两栏拉到同高（取高的那栏），栏内可以把一组内容贴到底，与另一栏的
  /// 底边对齐。两栏都得能报固有高度，里面不能有裸的 LayoutBuilder。
  final bool matchHeights;

  @override
  Widget build(BuildContext context) {
    final PaneSplit? split = this.split;
    final Widget? trailing = this.trailing;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        if (split == null || trailing == null) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[SizedBox(width: width, child: leading)],
          );
        }
        // 分法按 MediaQuery 算，而页面被别的路由盖住时不参与布局：折叠、
        // 展开那一帧它会按新尺寸重建、却还拿着旧的约束。这时给右栏留够
        // 一栏的宽度，别让它被挤成一条。
        final double gap = math.min(split.gap, width);
        final double room = width - gap;
        final double lead = math.min(
          split.leading,
          room - math.min(_kMinPaneWidth, room / 2),
        );
        final Widget row = Row(
          crossAxisAlignment: matchHeights
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(width: math.max(0, lead), child: leading),
            SizedBox(width: gap),
            Expanded(child: trailing),
          ],
        );
        return matchHeights ? IntrinsicHeight(child: row) : row;
      },
    );
  }
}

/// 竖向卡片列表：内容区够宽时排成两栏，栏位按 [paneSplit]。
///
/// 列表须横向铺满内容区，[margin] 是它左右的留白。条目带状态时由调用方给
/// GlobalKey，换列数时 State 才跟着条目走。单列与两栏共用同一个滚动视图，
/// 滚动位置不丢。
class ReflowList extends StatelessWidget {
  const ReflowList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.margin = 16,
    this.stackColumns = false,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double margin;

  /// 两栏各自往下堆（奇数项在左、偶数项在右），而不是一行一对。条目高度
  /// 会变（可展开）时用：展开一张只推开本栏下面的，不在邻栏留出空洞。
  /// 两栏各是一条懒加载的列表，只建视口里的条目。
  final bool stackColumns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth - margin * 2;
        final PaneSplit? split = reflowsToTwoPanes(context, width)
            ? paneSplit(context, width: width, margin: margin)
            : null;
        final Widget sliver;
        if (split == null) {
          sliver = SliverList.builder(
            itemCount: itemCount,
            itemBuilder: itemBuilder,
          );
        } else if (stackColumns) {
          // 从第 [first] 项起隔一项取一项。
          Widget column(int first) => SliverList.builder(
            itemCount: (itemCount - first + 1) ~/ 2,
            itemBuilder: (BuildContext context, int index) =>
                itemBuilder(context, first + index * 2),
          );
          // 栏宽的兜底与 [TwoPaneRow] 一致：分法按 MediaQuery 算，页面被
          // 盖住时可能还拿着旧的约束，右栏至少留够一栏。
          final double gap = math.min(split.gap, width);
          final double room = width - gap;
          final double lead = math.max(
            0,
            math.min(split.leading, room - math.min(_kMinPaneWidth, room / 2)),
          );
          sliver = SliverCrossAxisGroup(
            slivers: <Widget>[
              SliverConstrainedCrossAxis(maxExtent: lead, sliver: column(0)),
              SliverConstrainedCrossAxis(
                maxExtent: gap,
                sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
              ),
              SliverCrossAxisExpanded(flex: 1, sliver: column(1)),
            ],
          );
        } else {
          sliver = SliverList.builder(
            itemCount: (itemCount + 1) ~/ 2,
            itemBuilder: (BuildContext context, int row) => TwoPaneRow(
              split: split,
              leading: itemBuilder(context, row * 2),
              trailing: row * 2 + 1 < itemCount
                  ? itemBuilder(context, row * 2 + 1)
                  : const SizedBox.shrink(),
            ),
          );
        }
        return CustomScrollView(
          slivers: <Widget>[
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: margin, vertical: 12),
              sliver: sliver,
            ),
          ],
        );
      },
    );
  }
}
