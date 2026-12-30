import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state/tv_prefs.dart';
import '../theme/app_colors.dart';

/// 全局焦点指示层。
///
/// 这套界面是按触屏做的：[InkWell] 确实能被方向键 / 遥控器聚焦，但它的焦点
/// 高亮画在 Material 的 ink 层上，会被不透明的封面图、渐变背景盖住，所以
/// 界面上看不到"当前在哪"。
///
/// 与其给每个可聚焦组件单独包一层描边（漏一个就少一处提示），这里在
/// [Navigator] 之上统一绘制：监听 [FocusManager] 的焦点变化，取当前焦点
/// 节点的 RenderBox 矩形，在其上画一圈品牌色描边。所有路由、所有组件一次覆盖。
///
/// 是否绘制由「电视遥控模式」开关（[tvControlModeNotifier]）决定：桌面
/// 键鼠有悬停与光标，默认不画；电视 / 手动开启后才需要（issue #88）。
class FocusRingOverlay extends StatefulWidget {
  const FocusRingOverlay({
    super.key,
    required this.child,
    this.tvControlEnabled,
  });

  final Widget child;

  /// 覆盖开关来源（测试注入用）。缺省读全局 [tvControlModeNotifier]。
  final ValueListenable<bool>? tvControlEnabled;

  @override
  State<FocusRingOverlay> createState() => _FocusRingOverlayState();
}

class _FocusRingOverlayState extends State<FocusRingOverlay> {
  /// 当前焦点矩形（全局坐标）。为空表示不显示。
  final ValueNotifier<Rect?> _rect = ValueNotifier<Rect?>(null);

  /// 帧回调已排队标记：滚动通知一帧能来很多次，只算一次。
  bool _syncScheduled = false;

  ValueListenable<bool> get _tvControlEnabled =>
      widget.tvControlEnabled ?? tvControlModeNotifier;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_sync);
    // 触屏与键鼠的切换同样要重算：触屏不画描边。
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
    // 开关切换要立即生效，不用等下一次焦点变化。
    _tvControlEnabled.addListener(_sync);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_sync);
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    _tvControlEnabled.removeListener(_sync);
    _rect.dispose();
    super.dispose();
  }

  void _onHighlightModeChanged(FocusHighlightMode mode) => _sync();

  /// 滚动时焦点节点没变，但它的位置变了：旧坐标会一直停在原位。
  ///
  /// 滚动通知最多排队一次坐标检查；描边可见时也观察实际渲染的帧，
  /// 但绝不主动请求帧或启用常驻 ticker，空闲时不会额外刷新。
  bool _onScrollNotification(ScrollNotification notification) {
    _scheduleSync();
    return false;
  }

  void _scheduleSync() {
    if (_syncScheduled) {
      return;
    }
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) {
        return;
      }
      _sync();
    });
  }

  /// 焦点控件是不是文本输入：它自己会画光标，不需要额外描边。
  ///
  /// 只看 `ctx.widget` 不够——输入框的焦点节点挂在 EditableText 内部的
  /// Focus 上，所以还要往上看祖先。
  bool _isTextInput(BuildContext ctx) {
    if (ctx.widget is EditableText) {
      return true;
    }
    bool inside = false;
    ctx.visitAncestorElements((Element element) {
      if (element.widget is EditableText) {
        inside = true;
        return false;
      }
      return true;
    });
    return inside;
  }

  void _sync() {
    final FocusNode? node = FocusManager.instance.primaryFocus;
    Rect? next;

    // 三重门控：开关打开 + 传统键鼠/遥控交互（触屏不画）+ 非文本输入。
    final bool showRing =
        _tvControlEnabled.value &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

    final BuildContext? ctx = node?.context;
    if (ctx != null && showRing && !_isTextInput(ctx)) {
      final RenderObject? ro = ctx.findRenderObject();
      if (ro is RenderBox && ro.attached && ro.hasSize && ro.size.isFinite) {
        // 描边画在本层（Navigator 外、UiScaleScope 外）的坐标系里。界面缩放
        // 由内层 FittedBox 放大，只取 origin 用未缩放的 ro.size 会得到缩小
        // 的框；把 origin 与右下角都映射到本层坐标系保留完整的放大后边界。
        final RenderObject? paintSpace = context.findRenderObject();
        final Offset topLeft;
        final Offset bottomRight;
        if (paintSpace is RenderBox &&
            paintSpace.attached &&
            paintSpace.hasSize) {
          topLeft = ro.localToGlobal(Offset.zero, ancestor: paintSpace);
          bottomRight = ro.localToGlobal(
            ro.size.bottomRight(Offset.zero),
            ancestor: paintSpace,
          );
        } else {
          topLeft = ro.localToGlobal(Offset.zero);
          bottomRight = ro.localToGlobal(ro.size.bottomRight(Offset.zero));
        }
        final Rect rect = Rect.fromPoints(topLeft, bottomRight);
        // 整屏大小的焦点（比如铺满的容器）画出来只会是一圈贴边的框，反而干扰。
        final Size screen = MediaQueryData.fromView(
          WidgetsBinding.instance.platformDispatcher.views.first,
        ).size;
        final bool looksLikeFullScreen =
            rect.width >= screen.width - 2 && rect.height >= screen.height - 2;
        if (!looksLikeFullScreen) {
          next = rect;
        }
      }
    }

    if (next != _rect.value) {
      _rect.value = next;
    }
    if (next != null) {
      // 只观察下一次实际渲染的帧，不请求新帧。这样窗口缩放、路由动画、
      // Transform 等非滚动位移也能跟随，空闲时不会启动持续刷新的 ticker。
      // 描边隐藏或销毁后停止续订；坐标不变时不触发重建。
      _scheduleSync();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: widget.child,
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder<Rect?>(
              valueListenable: _rect,
              builder: (BuildContext context, Rect? rect, _) {
                if (rect == null) {
                  return const SizedBox.shrink();
                }
                return CustomPaint(
                  painter: _FocusRingPainter(
                    rect: rect,
                    color: context.colors.brand,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _FocusRingPainter extends CustomPainter {
  _FocusRingPainter({required this.rect, required this.color});

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // 宽高比悬殊的短条（如桌面侧边栏的胶囊条目）按胶囊半径画，
    // 否则固定小圆角矩形会跟条目本身的胶囊形打架。
    final bool pillLike = rect.height > 0 && rect.width >= rect.height * 3;
    final double radius = pillLike ? rect.height / 2 : 10;
    final RRect rr = RRect.fromRectAndRadius(
      rect.inflate(2),
      Radius.circular(radius),
    );
    // 先画一圈深色打底，浅色封面上也能看清。
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_FocusRingPainter old) =>
      old.rect != rect || old.color != color;
}
