import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:foldable/foldable.dart';

import '../theme/app_colors.dart';

/// iPhone Duo 布局公共层，依据 Apple HIG「Designing for iPhone Duo」：
/// 外屏与内屏横向时控件竖排在状态栏所在的一侧，内屏竖向保持横向栏。
///
/// 只看系统实际给出的安全区，不认机型、不写死屏幕尺寸。姿态判据与竖栏
/// 让位算法参考 adaptive_platform_ui（MIT，Copyright (c) 2025 Berkay Catak）。

/// 尚未收到状态区位置时的保守让位高度，覆盖两块屏里较高的那个。
const double _kStatusClusterFallback = 170;

/// 状态区最高能长到的高度：别的应用开着实时活动时灵动岛会被撑到这里。
const double kDuoStatusClusterMax = 250;

/// 竖栏控件与窗口边缘的距离。
const double _kStripEdgeMargin = 24;

/// 竖栏控件与下方状态区之间的间隙。
const double _kStripRegionGap = 11;

/// 竖栏姿态：控件应竖排在 [onLeft] 指示的一侧，栏宽 [stripWidth]。
@immutable
class DuoPose {
  const DuoPose({required this.onLeft, required this.stripWidth});

  final bool onLeft;
  final double stripWidth;

  /// 仅一侧有安全区且顶部没有，是 Duo 竖栏姿态独有的特征：普通 iPhone
  /// 竖屏有顶部安全区、横屏左右对称，iPad 没有侧向安全区。
  static DuoPose? resolve(EdgeInsets viewPadding) {
    if (viewPadding.top != 0) {
      return null;
    }
    if (viewPadding.right > 0 && viewPadding.left == 0) {
      return DuoPose(onLeft: false, stripWidth: viewPadding.right);
    }
    if (viewPadding.left > 0 && viewPadding.right == 0) {
      return DuoPose(onLeft: true, stripWidth: viewPadding.left);
    }
    return null;
  }

  /// 当前窗口的竖栏姿态；安卓打孔屏横屏也只有单侧安全区，故限定 iOS。
  static DuoPose? of(BuildContext context) =>
      defaultTargetPlatform == TargetPlatform.iOS
      ? resolve(MediaQuery.viewPaddingOf(context))
      : null;

  @override
  bool operator ==(Object other) =>
      other is DuoPose &&
      other.onLeft == onLeft &&
      other.stripWidth == stripWidth;

  @override
  int get hashCode => Object.hash(onLeft, stripWidth);

  @override
  String toString() => 'DuoPose(${onLeft ? 'left' : 'right'}, $stripWidth)';
}

/// 是否运行在 iPhone Duo 上。不认机型：系统给出了竖栏姿态，或折痕插件
/// 报告设备有铰链，二者有一即是。
bool isIPhoneDuo(BuildContext context) =>
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.iOS &&
    (DuoPose.of(context) != null ||
        DuoMediaQuery.isFoldableOf(context) ||
        DuoMediaQuery.statusOf(context) != HingeStatus.unknown);

/// 滚动内容末尾要多垫出的底部安全区。iPhone Duo 竖栏姿态没有底部标签栏，
/// 页面一直铺到主屏幕指示条底下，末尾得垫出来；其它设备为 0，末尾留白与
/// 原来一样。
double duoBottomInset(BuildContext context) =>
    isIPhoneDuo(context) ? MediaQuery.paddingOf(context).bottom : 0;

/// 竖栏里控件上下要让出的空间。状态区与摄像头通常在上方，反向横屏时在
/// 下方；区域数据比姿态晚到，没有可用数据时按最大高度让位。
///
/// [bottomInset] 是窗口底部的安全区（主屏幕指示条）：系统自己的竖栏下沿停在
/// 它上面，这里保持一致。
({double top, double bottom}) duoStripInsets(
  Size window,
  DuoPose pose,
  List<ReservedRegion> regions, {
  double bottomInset = 0,
}) {
  final double start = pose.onLeft ? 0 : window.width - pose.stripWidth;
  final double end = pose.onLeft ? pose.stripWidth : window.width;
  double? top;
  double? bottom;
  for (final ReservedRegion region in regions) {
    final Rect bounds = region.bounds;
    if (region.kind != ReservedRegionKind.occlusion ||
        !region.isActive ||
        bounds.right <= start ||
        bounds.left >= end ||
        bounds.right > window.width + 1 ||
        bounds.bottom > window.height + 1) {
      continue;
    }
    if (bounds.center.dy < window.height / 2) {
      top = top == null || bounds.bottom > top ? bounds.bottom : top;
    } else {
      final double room = window.height - bounds.top + _kStripRegionGap;
      bottom = bottom == null || room > bottom ? room : bottom;
    }
  }
  final bool unknown = top == null && bottom == null;
  return (
    top: top ?? (unknown ? _kStatusClusterFallback : _kStripEdgeMargin),
    bottom: bottom ?? math.max(_kStripEdgeMargin, bottomInset),
  );
}

/// 铺到竖栏底下的内容（播放页的信息面板）要让开的那个角：竖栏顶部归
/// 系统的高度 [top]（状态栏 / 灵动岛，数据没到时按最大高度），以及底部
/// 要垫出的高度 [bottom]（主屏幕指示条；反向横屏时状态区在竖栏底部，垫到
/// 它之上）。判定沿用 [duoStripInsets]，只是不含它给竖栏控件留的边距。
({double top, double bottom}) duoStripCorner(
  Size window,
  DuoPose pose,
  List<ReservedRegion> regions, {
  double bottomInset = 0,
}) {
  final ({double top, double bottom}) insets = duoStripInsets(
    window,
    pose,
    regions,
    bottomInset: bottomInset,
  );
  return (
    top: insets.top > _kStripEdgeMargin ? insets.top : 0,
    bottom: insets.bottom > math.max(_kStripEdgeMargin, bottomInset)
        ? insets.bottom
        : bottomInset,
  );
}

/// 竖栏容器：放进铺满窗口的 [Stack]，自动贴到正确的一侧并避开状态区。
class DuoStrip extends StatelessWidget {
  const DuoStrip({
    super.key,
    required this.pose,
    required this.child,
    this.alignment = Alignment.topCenter,
  });

  final DuoPose pose;
  final Widget child;

  /// HIG：返回等导航控件在竖栏顶部，标签栏贴底。
  final Alignment alignment;

  /// 竖栏里控件上下要让出的空间（窗口坐标）。[context] 须在内容区的
  /// [HorizontalInsetPane] 之外。
  static ({double top, double bottom}) insetsOf(
    BuildContext context,
    DuoPose pose,
  ) => duoStripInsets(
    MediaQuery.sizeOf(context),
    pose,
    DuoMediaQuery.regionsOf(context),
    bottomInset: MediaQuery.paddingOf(context).bottom,
  );

  /// 竖栏里还能放控件的高度。别的应用的实时活动会把灵动岛往下撑，键盘和
  /// 画中画会把窗口压矮，这个高度随时可能不够用：调用方据此压缩控件，或退回
  /// 横向栏（HIG：空间不足时控件收拢，而不是被裁掉）。
  ///
  /// [height] 是竖栏所在容器的高度；缺省按整窗减去键盘算，适用于
  /// Scaffold 之上的 context。
  static double extentOf(BuildContext context, DuoPose pose, {double? height}) {
    final ({double top, double bottom}) insets = insetsOf(context, pose);
    final double total =
        height ??
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom;
    return total - insets.top - insets.bottom;
  }

  /// 状态区还可能往下多占的高度。它在竖栏顶部时会从现在的高度长到
  /// [kDuoStatusClusterMax]，这个变化不一定传得到这边；贴底排的控件按扣掉
  /// 它之后的高度决定放几项，状态区长高了也盖不到。状态区不在顶部时为 0。
  static double growthOf(BuildContext context, DuoPose pose) {
    final double top = insetsOf(context, pose).top;
    return top > _kStripEdgeMargin && top < kDuoStatusClusterMax
        ? kDuoStatusClusterMax - top
        : 0;
  }

  @override
  Widget build(BuildContext context) {
    final ({double top, double bottom}) insets = insetsOf(context, pose);
    return Positioned(
      left: pose.onLeft ? 0 : null,
      right: pose.onLeft ? null : 0,
      top: insets.top,
      bottom: insets.bottom,
      width: pose.stripWidth,
      child: Align(alignment: alignment, child: child),
    );
  }
}

/// 把水平安全区从内容区里扣掉，并让子树的 [MediaQuery] 宽度等于真实可用
/// 宽度。各页按 `MediaQuery.sizeOf` 算列数与边距，不扣会按整窗排版。
///
/// 在 iPhone Duo 上，以及同一行里有侧边栏（[leadingWidth] 大于 0）时生效；
/// 其余情况原样透传，版面与没有这一层时一样。树形不随它变（始终是
/// Padding + MediaQuery），折痕数据晚到、判定从「不是」变成「是」的那一帧，
/// 子树的状态不丢。
///
/// 刻意保留 viewPadding：子树仍要靠它识别竖栏姿态。
class HorizontalInsetPane extends StatelessWidget {
  const HorizontalInsetPane({
    super.key,
    required this.child,
    this.leadingWidth = 0,
  });

  final Widget child;

  /// 同一行里左侧已被占用的宽度（侧边栏，含其左安全区）。大于 0 时左安全区
  /// 由占用者负责，这里只扣右侧。
  final double leadingWidth;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData data = MediaQuery.of(context);
    final bool active = leadingWidth > 0 || isIPhoneDuo(context);
    final double left = active && leadingWidth == 0 ? data.padding.left : 0;
    final double right = active ? data.padding.right : 0;
    final double width = data.size.width - leadingWidth - left - right;
    return Padding(
      padding: EdgeInsets.only(left: left, right: right),
      child: MediaQuery(
        data: active
            ? data.copyWith(
                size: Size(width < 0 ? 0 : width, data.size.height),
                padding: data.padding.copyWith(left: 0, right: 0),
              )
            : data,
        child: child,
      ),
    );
  }
}

/// 独立页面的外框：扣除水平安全区；竖栏姿态下把返回键移进竖栏顶部。
///
/// 包在 Scaffold 的 body 内、[PageHeader] 之外。
class AdaptivePage extends StatelessWidget {
  const AdaptivePage({
    super.key,
    required this.child,
    this.showBack = true,
    this.onBack,
  });

  final Widget child;
  final bool showBack;
  final VoidCallback? onBack;

  /// 返回键是否已由外层竖栏承担（[PageHeader] 据此不再重复绘制）。
  static bool backInStripOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_AdaptivePageScope>()
          ?.backInStrip ??
      false;

  /// 竖栏里返回键的边长。
  static const double _backExtent = 48;

  @override
  Widget build(BuildContext context) {
    final DuoPose? duo = showBack ? DuoPose.of(context) : null;
    // 始终套 LayoutBuilder，各姿态下树形一致，折叠展开不丢子树状态。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 键盘弹起（外屏横向尤甚）或灵动岛撑高后竖栏可能放不下返回键：
        // 这时交还给标题栏，不留一个被压扁、点不到的按钮。
        final DuoPose? pose =
            duo != null &&
                DuoStrip.extentOf(
                      context,
                      duo,
                      height: constraints.maxHeight,
                    ) >=
                    _backExtent
            ? duo
            : null;
        return _AdaptivePageScope(
          backInStrip: pose != null,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              HorizontalInsetPane(child: child),
              if (pose != null)
                DuoStrip(
                  pose: pose,
                  child: IconButton(
                    tooltip: '返回',
                    onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                    icon: Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 20,
                      color: context.colors.textPrimary,
                    ),
                    constraints: const BoxConstraints.tightFor(
                      width: _backExtent,
                      height: _backExtent,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _AdaptivePageScope extends InheritedWidget {
  const _AdaptivePageScope({required this.backInStrip, required super.child});

  final bool backInStrip;

  @override
  bool updateShouldNotify(_AdaptivePageScope oldWidget) =>
      backInStrip != oldWidget.backInStrip;
}
