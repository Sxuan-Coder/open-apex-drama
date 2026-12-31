import 'package:flutter/widgets.dart';

/// 播放页在窗口里的分区方式。
enum PlayerStageMode {
  /// 画面与控制层铺满窗口（所有平台的常态）。
  single,

  /// Duo 内屏横向、未全屏：一侧画面、一侧信息面板（剧集信息 + 选集）。
  split,

  /// Duo 内屏竖向半折立在桌上：上半画面、下半控件。
  tabletop,
}

/// 播放页分区的几何计算，不碰 widget，便于单测。
///
/// 内屏横向分栏有两种宽度，树形相同、只差约束：
/// - 半折：两栏各让到折痕一边，折痕让位带里不放任何东西；
/// - 展平：默认同样按折痕对半分（看剧流）。播放页给了 [panelFraction]，
///   面板改占窗口宽的这个比例——HIG 里备忘录的做法：展平时次栏窄，
///   半折时两栏等宽。
/// 面板在竖栏那一侧，一直到窗口外沿（盖住竖栏那一条，状态区那个角由面板
/// 自己让开）。另一侧整个是画面窗格：画面用满它，操作栏压在画面上（与
/// 全屏时同一种），窗格里不另留一列。
/// 分不分栏只看窗口与全屏态，不看片源横竖——片源尺寸晚到、切集时归零，
/// 排版都不跟着跳。
///
/// 折痕固定穿过内屏正中，默认按 40pt 宽让位：系统的折痕区域比姿态晚到，
/// 等它会在半折瞬间先按错误位置排一帧。区域到了且确实穿过正中时，只把
/// 让位带加宽到它的范围（与 duo_fold.dart 同一规则），不会收窄。
@immutable
class PlayerStageLayout {
  const PlayerStageLayout({
    required this.window,
    this.mode = PlayerStageMode.single,
    this.canSplit = false,
    this.stripOnLeft = false,
    this.panelFraction,
    this.creaseStart,
    this.creaseEnd,
  });

  /// [flatPanelFraction]：展平时面板占窗口宽度的比例，不给则展平时也按
  /// 折痕对半分。
  factory PlayerStageLayout.resolve({
    required Size window,
    required bool duo,
    required bool partiallyFolded,
    required bool fullscreen,
    required bool panelOpen,
    bool stripOnLeft = false,
    double? flatPanelFraction,
    Iterable<Rect> foldRegions = const <Rect>[],
  }) {
    if (!duo || window.shortestSide < 600) {
      return PlayerStageLayout(window: window);
    }
    final bool landscape = window.width > window.height;
    // 让位带沿折叠方向的起止；只认方向相符且穿过窗口正中的区域，旋转前
    // 残留的旧数据不用。
    final double center = (landscape ? window.width : window.height) / 2;
    double start = center - creaseMargin;
    double end = center + creaseMargin;
    for (final Rect fold in foldRegions) {
      final double from = landscape ? fold.left : fold.top;
      final double to = landscape ? fold.right : fold.bottom;
      if ((landscape ? fold.width < fold.height : fold.height < fold.width) &&
          from <= center &&
          to >= center) {
        start = from < start ? from : start;
        end = to > end ? to : end;
      }
    }
    if (!landscape) {
      return PlayerStageLayout(
        window: window,
        mode: partiallyFolded
            ? PlayerStageMode.tabletop
            : PlayerStageMode.single,
        creaseStart: start,
        creaseEnd: end,
      );
    }
    final bool canSplit = !fullscreen;
    return PlayerStageLayout(
      window: window,
      canSplit: canSplit,
      mode: canSplit && panelOpen
          ? PlayerStageMode.split
          : PlayerStageMode.single,
      stripOnLeft: stripOnLeft,
      panelFraction: partiallyFolded ? null : flatPanelFraction,
      creaseStart: start,
      creaseEnd: end,
    );
  }

  /// 折痕两侧各让开的距离（division 区域默认按 40pt 宽）。
  static const double creaseMargin = 20;

  /// 播放页展平时信息面板占窗口宽度的比例（画面窗格占其余 63%）。
  static const double infoPanelFraction = 0.37;

  final Size window;
  final PlayerStageMode mode;

  /// 当前窗口是否适合左右分栏（用户收起面板时仍为 true）。
  final bool canSplit;

  /// 竖栏在左侧（设备倒过来横放）。分栏随之左右互换：面板始终挨着竖栏，
  /// 画面始终在另一侧，相对硬件的位置不变。
  final bool stripOnLeft;

  /// 分栏时面板占窗口宽度的比例；为空表示按折痕对半分。
  final double? panelFraction;

  /// 折痕让位带的起止，沿折叠方向量（横向窗口是 x，竖向是 y）；为空时
  /// 取正中 ±[creaseMargin]。
  final double? creaseStart;
  final double? creaseEnd;

  bool get split => mode == PlayerStageMode.split;
  bool get tabletop => mode == PlayerStageMode.tabletop;

  double get _extent => tabletop ? window.height : window.width;
  double get _start => creaseStart ?? _extent / 2 - creaseMargin;
  double get _end => creaseEnd ?? _extent / 2 + creaseMargin;

  /// 折痕让位带的宽度。
  double get creaseWidth => _end - _start;

  /// 面板按比例占位时的宽度，取整到整点，窗格的分界落在像素上。
  double? get _panelSide {
    final double? fraction = panelFraction;
    return fraction == null ? null : (window.width * fraction).roundToDouble();
  }

  /// 画面窗格左侧让出的宽度：竖栏在左时画面换到折痕（或面板）右侧。
  double get stageLeft => split && stripOnLeft ? _panelSide ?? _end : 0;

  /// 画面窗格右侧让出的宽度：让到折痕左沿，或让出面板。
  double get stageRight =>
      split && !stripOnLeft ? _panelSide ?? window.width - _start : 0;

  /// 画面窗格（含控制层与手势）的尺寸。
  Size get stage => Size(window.width - stageLeft - stageRight, window.height);

  /// 画面窗格在窗口里的位置。
  Rect get stageRect => Offset(stageLeft, 0) & stage;

  /// 面板与画面窗格之间空出的宽度：按折痕分时是折痕让位带，按比例占位
  /// 时两者紧挨着。
  double get panelGap => split && panelFraction == null ? creaseWidth : 0;

  /// 面板在窗口里的位置：从画面窗格（半折时是折痕让位带）一直到竖栏那
  /// 一侧的窗口外沿；不分栏时为空。
  Rect get panelRect {
    if (!split) {
      return Rect.zero;
    }
    final Rect pane = stageRect;
    return stripOnLeft
        ? Rect.fromLTRB(0, 0, pane.left - panelGap, window.height)
        : Rect.fromLTRB(pane.right + panelGap, 0, window.width, window.height);
  }

  /// 画面底部让出的高度：立放时画面只占折痕以上。
  double get videoBottom => tabletop ? window.height - _start : 0;

  /// 控件的起始高度：立放时整体落在折痕以下。
  double get controlsTop => tabletop ? _end : 0;

  /// 画面实际可用区域，弹幕按它定位。
  Size get videoArea => Size(stage.width, stage.height - videoBottom);
}
