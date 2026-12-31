import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

enum _BandSlot { bottom, side }

/// 播放页控制层里顶栏以下的那一段：[bottom]（底部控制列）贴底居中，
/// [side]（压在画面上的竖排操作栏）靠右。
///
/// [side] 的中心尽量落在距本段底边 [sideCenter] 处——调用方按画面窗格的
/// 正中算，操作栏于是与画面同心，窗口多高都一样。窗口矮、系统字号大时
/// 居中会压到顶栏或底部控制列，这时改为夹在两者之间；给它的高度上限就是
/// 这段空隙，[side] 据此自己收拢，不裁切也不相叠（HIG：空间不足时控件
/// 收拢）。
///
/// 本段自己不拦点击：空白处的手势照常落到下面的画面手势层。
class PlayerRailBand extends StatelessWidget {
  const PlayerRailBand({
    super.key,
    required this.bottom,
    this.side,
    this.sideCenter = 0,
    this.sideMargin = 10,
    this.sideGap = 4,
  });

  final Widget bottom;
  final Widget? side;

  /// [side] 的中心到本段底边的理想距离。
  final double sideCenter;

  /// [side] 离本段右边的距离。
  final double sideMargin;

  /// [side] 与顶栏、底部控制列之间至少留的空隙。
  final double sideGap;

  @override
  Widget build(BuildContext context) => _RailBand(this);
}

class _RailBand
    extends SlottedMultiChildRenderObjectWidget<_BandSlot, RenderBox> {
  const _RailBand(this.band);

  final PlayerRailBand band;

  @override
  Iterable<_BandSlot> get slots => _BandSlot.values;

  @override
  Widget? childForSlot(_BandSlot slot) => switch (slot) {
    _BandSlot.bottom => band.bottom,
    _BandSlot.side => band.side,
  };

  @override
  _RenderRailBand createRenderObject(BuildContext context) =>
      _RenderRailBand(band.sideCenter, band.sideMargin, band.sideGap);

  @override
  void updateRenderObject(BuildContext context, _RenderRailBand renderObject) {
    renderObject
      ..sideCenter = band.sideCenter
      ..sideMargin = band.sideMargin
      ..sideGap = band.sideGap;
  }
}

class _RenderRailBand extends RenderBox
    with SlottedContainerRenderObjectMixin<_BandSlot, RenderBox> {
  _RenderRailBand(this._sideCenter, this._sideMargin, this._sideGap);

  double _sideCenter;
  set sideCenter(double value) {
    if (value != _sideCenter) {
      _sideCenter = value;
      markNeedsLayout();
    }
  }

  double _sideMargin;
  set sideMargin(double value) {
    if (value != _sideMargin) {
      _sideMargin = value;
      markNeedsLayout();
    }
  }

  double _sideGap;
  set sideGap(double value) {
    if (value != _sideGap) {
      _sideGap = value;
      markNeedsLayout();
    }
  }

  RenderBox? get _bottom => childForSlot(_BandSlot.bottom);
  RenderBox? get _side => childForSlot(_BandSlot.side);

  // 先画底部控制列，操作栏在它上面；点击反过来先问操作栏。
  @override
  Iterable<RenderBox> get children => <RenderBox>[?_bottom, ?_side];

  static BoxParentData _data(RenderBox child) =>
      child.parentData! as BoxParentData;

  @override
  double computeMinIntrinsicWidth(double height) =>
      _bottom?.getMinIntrinsicWidth(height) ?? 0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _bottom?.getMaxIntrinsicWidth(height) ?? 0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      _bottom?.getMinIntrinsicHeight(width) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _bottom?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final Size bottom =
        _bottom?.getDryLayout(constraints.loosen()) ?? Size.zero;
    return _sizeFor(constraints, bottom);
  }

  /// 有界就占满（上面是 Expanded）；无界时退回底部控制列自己的大小。
  Size _sizeFor(BoxConstraints constraints, Size bottom) => Size(
    constraints.hasBoundedWidth
        ? constraints.maxWidth
        : constraints.constrainWidth(bottom.width),
    constraints.hasBoundedHeight
        ? constraints.maxHeight
        : constraints.constrainHeight(bottom.height),
  );

  @override
  void performLayout() {
    final RenderBox? bottom = _bottom;
    Size bottomSize = Size.zero;
    if (bottom != null) {
      bottom.layout(constraints.loosen(), parentUsesSize: true);
      bottomSize = bottom.size;
    }
    size = _sizeFor(constraints, bottomSize);
    if (bottom != null) {
      _data(bottom).offset = Offset(
        (size.width - bottomSize.width) / 2,
        size.height - bottomSize.height,
      );
    }
    final RenderBox? side = _side;
    if (side == null) {
      return;
    }
    // 顶栏的下沿是本段的上边，底部控制列的上沿在 size.height - 它的高度。
    final double top = _sideGap;
    final double room = math.max(
      0,
      size.height - bottomSize.height - _sideGap * 2,
    );
    side.layout(
      BoxConstraints(
        maxWidth: math.max(0, size.width - _sideMargin),
        maxHeight: room,
      ),
      parentUsesSize: true,
    );
    final double centered = size.height - _sideCenter - side.size.height / 2;
    final double lowest = top + math.max(0, room - side.size.height);
    _data(side).offset = Offset(
      size.width - _sideMargin - side.size.width,
      centered.clamp(top, lowest),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final RenderBox? child in <RenderBox?>[_side, _bottom]) {
      if (child == null) {
        continue;
      }
      final Offset offset = _data(child).offset;
      final bool hit = result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (BoxHitTestResult result, Offset transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) {
        return true;
      }
    }
    return false;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final RenderBox child in children) {
      context.paintChild(child, _data(child).offset + offset);
    }
  }
}
