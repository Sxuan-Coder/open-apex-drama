import 'package:flutter/widgets.dart';

import '../widgets/edge_swipe_back.dart';

/// 播放页的路由：进出仍是原来的淡入淡出，另外支持边缘右滑时页面跟手。
///
/// 没有直接换成 Cupertino 路由：那样进场也会变成从右侧滑入，所有平台的
/// 观感都跟着变。这里只在手指拖着的那一段把转场换成平移——页面随手指
/// 右移，露出底下那一页；松手后滑出去（返回）或弹回原位。其余时候与之前
/// 的 [PageRouteBuilder] 完全一样。
class PlayerPageRoute extends PageRoute<bool> {
  PlayerPageRoute({required this.builder, super.settings});

  final WidgetBuilder builder;

  /// 松手后滑出或弹回的时长，与系统的边缘返回一致。
  static const Duration settleDuration = Duration(milliseconds: 350);

  /// 松手时快过这个速度（每秒多少个页面宽度）就按甩的方向走，不看位置。
  static const double minFlingVelocity = 1.0;

  /// 正被手指拖着、或松手后还在滑出 / 弹回的途中。
  bool _swiping = false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  /// 每一帧都会重新调用，树形恒定：平时只有淡入淡出在起作用，跟手时只有
  /// 平移在起作用。
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final bool swiping = _swiping;
    return FadeTransition(
      opacity: swiping ? kAlwaysCompleteAnimation : animation,
      child: FractionalTranslation(
        translation: Offset(swiping ? 1 - animation.value : 0, 0),
        child: DecoratedBox(
          // 滑开时左缘压一道阴影，和底下那一页分出前后。
          decoration: BoxDecoration(
            boxShadow: swiping
                ? const <BoxShadow>[
                    BoxShadow(color: Color(0x59000000), blurRadius: 24),
                  ]
                : null,
          ),
          child: child,
        ),
      ),
    );
  }

  /// 开始一次跟手返回。调用前须 [popGestureEnabled] 为 true（底下有页面可回、
  /// 没有被 PopScope 拦住、进场动画已结束）。
  SwipeBackDrag startSwipeBack() {
    assert(popGestureEnabled);
    return _PlayerSwipeBack(this, navigator!, controller!);
  }
}

/// 逻辑与 Flutter 的 Cupertino 边缘返回一致：拖动时直接改转场进度，松手时
/// 按速度或位置决定去向。
class _PlayerSwipeBack implements SwipeBackDrag {
  _PlayerSwipeBack(this._route, this._navigator, this._controller) {
    _route._swiping = true;
    _navigator.didStartUserGesture();
  }

  final PlayerPageRoute _route;
  final NavigatorState _navigator;
  final AnimationController _controller;
  bool _ended = false;

  @override
  void update(double fraction) {
    if (_ended || !_route.isActive) {
      return;
    }
    _controller.value -= fraction;
  }

  @override
  void end(double velocity) {
    if (_ended) {
      return;
    }
    _ended = true;
    if (!_route.isActive) {
      // 拖动途中页面已被别的途径拿掉，转场控制器不再可用。
      _finish();
      return;
    }
    const Curve curve = Curves.fastEaseInToSlowEaseOut;
    final bool isCurrent = _route.isCurrent;
    final bool stay;
    if (!isCurrent) {
      stay = true;
    } else if (velocity.abs() >= PlayerPageRoute.minFlingVelocity) {
      stay = velocity <= 0;
    } else {
      stay = _controller.value > 0.5;
    }
    if (stay) {
      _controller.animateTo(
        1,
        duration: PlayerPageRoute.settleDuration,
        curve: curve,
      );
    } else {
      // 走正常的出栈：PopScope 的回调、返回值都与点返回键一致；随后把它
      // 自带的淡出换成从当前位置继续滑出去。
      _navigator.pop();
      if (_controller.isAnimating) {
        _controller.animateBack(
          0,
          duration: PlayerPageRoute.settleDuration,
          curve: curve,
        );
      }
    }
    if (_controller.isAnimating) {
      late final AnimationStatusListener listener;
      listener = (AnimationStatus status) {
        _controller.removeStatusListener(listener);
        _finish();
      };
      _controller.addStatusListener(listener);
    } else {
      _finish();
    }
  }

  void _finish() {
    if (_navigator.mounted) {
      _navigator.didStopUserGesture();
    }
    // 弹回原位后恢复成平时的淡入淡出；滑出去的那次不恢复，免得最后一帧
    // 闪回原位。
    if (_route.isActive) {
      _route._swiping = false;
    }
  }
}
