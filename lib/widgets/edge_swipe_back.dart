import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// 一次进行中的边缘右滑返回：页面跟着手指走，松手时决定返回还是弹回。
abstract interface class SwipeBackDrag {
  /// 手指又横向移动了多少，按页面宽度的比例计，向右为正。
  void update(double fraction);

  /// 松手。[velocity] 是松手时的横向速度，按每秒多少个页面宽度计，向右为正。
  void end(double velocity);
}

/// 从屏幕左边缘向右滑返回（iOS 的系统习惯），页面跟手。
///
/// 给不是 Cupertino 路由、页面内又有自己的横滑手势的页面用：播放页用淡入
/// 路由，没有系统的边缘返回，整个画面的横滑都是拖动调进度，从边缘右滑也
/// 被当成调进度。
///
/// 做法与 Flutter 的 Cupertino 路由相同：在左边缘叠一条只认横向拖动的
/// 区域。它在子树之上，先进手势竞技场，所以边缘起手的横滑归它；点按和
/// 竖滑照常落到底下。页面怎么跟手、松手后去哪，交给 [onStart] 返回的
/// [SwipeBackDrag]（见 `PlayerPageRoute`）。
class EdgeSwipeBack extends StatefulWidget {
  const EdgeSwipeBack({
    super.key,
    required this.canStart,
    required this.onStart,
    required this.child,
  });

  /// 手指按下时问一次：此刻不能返回就不占手势，边缘横滑归子树。
  final ValueGetter<bool> canStart;

  /// 认定是横向拖动时调用，开始一次跟手返回。
  final ValueGetter<SwipeBackDrag> onStart;

  final Widget child;

  /// 边缘区域的宽度；左侧有安全区时取安全区的宽度（与系统一致）。
  static const double edgeWidth = 20;

  @override
  State<EdgeSwipeBack> createState() => _EdgeSwipeBackState();
}

class _EdgeSwipeBackState extends State<EdgeSwipeBack> {
  late final HorizontalDragGestureRecognizer _recognizer;
  SwipeBackDrag? _drag;

  @override
  void initState() {
    super.initState();
    _recognizer = HorizontalDragGestureRecognizer(debugOwner: this)
      ..onStart = _handleDragStart
      ..onUpdate = _handleDragUpdate
      ..onEnd = _handleDragEnd
      ..onCancel = _handleDragCancel;
  }

  @override
  void dispose() {
    _recognizer.dispose();
    // 拖到一半页面被拿掉：按「没甩、原地松手」收尾，别把导航器留在手势中。
    final SwipeBackDrag? drag = _drag;
    _drag = null;
    if (drag != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => drag.end(0));
    }
    super.dispose();
  }

  double get _width => math.max(context.size?.width ?? 0, 1);

  void _handleDragStart(DragStartDetails details) {
    _drag = widget.onStart();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    _drag?.update((details.primaryDelta ?? 0) / _width);
  }

  void _handleDragEnd(DragEndDetails details) {
    final SwipeBackDrag? drag = _drag;
    _drag = null;
    drag?.end(details.velocity.pixelsPerSecond.dx / _width);
  }

  void _handleDragCancel() {
    final SwipeBackDrag? drag = _drag;
    _drag = null;
    drag?.end(0);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_drag == null && widget.canStart()) {
      _recognizer.addPointer(event);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: math.max(
            MediaQuery.paddingOf(context).left,
            EdgeSwipeBack.edgeWidth,
          ),
          child: Listener(
            onPointerDown: _handlePointerDown,
            behavior: HitTestBehavior.translucent,
          ),
        ),
      ],
    );
  }
}
