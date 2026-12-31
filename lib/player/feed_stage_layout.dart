import 'package:flutter/widgets.dart';

import '../widgets/duo_layout.dart' show DuoPose;
import 'player_stage_layout.dart';

/// 看剧流在窗口里的分区几何，不碰 widget，便于单测。
///
/// 判定与折痕让位沿用 [PlayerStageLayout]，只是把两半换成本页的两个窗格：
/// 画面一格、信息与操作一格。内屏每一半都是一块手机屏的形状，竖屏剧放
/// 一半正合适，另一半才是多出来的空间——不是把手机页拉宽。
///
/// 看剧页铺满窗口（内屏竖向时底部让给标签栏），所以窗口正中就是折痕；
/// 距离一律从页面左上角量起，不依赖页面自身的高度。
@immutable
class FeedStageLayout {
  const FeedStageLayout({required this.stage, this.pose});

  /// 分栏不看片源方向：整条流按竖屏剧设计，封面阶段就得定下版面，
  /// 等片源尺寸到了再改会整页跳一下。横屏片源留在画面窗格里等比缩小，
  /// 大小与外屏竖向所见相同，要看大画面走「看全集」。
  factory FeedStageLayout.resolve({
    required Size window,
    required bool duo,
    required bool partiallyFolded,
    required DuoPose? pose,
  }) => FeedStageLayout(
    stage: PlayerStageLayout.resolve(
      window: window,
      duo: duo,
      partiallyFolded: partiallyFolded,
      fullscreen: false,
      panelOpen: true,
    ),
    pose: pose,
  );

  /// 单页叠层：所有平台的常态，画面与信息都铺满页面。
  FeedStageLayout.single(Size window)
    : this(stage: PlayerStageLayout(window: window));

  /// 信息窗格的版心边距（Apple 的标准布局边距）。
  static const double margin = 20;

  /// 标题栏（推荐 / 静音 / 换一批）的高度。
  static const double headerExtent = 44;

  /// 分窗格后大字号的上限：立放的下半只有三百多 pt 高，再大连标题和
  /// 按钮都排不下。
  static const double maxPaneTextScale = 2;

  final PlayerStageLayout stage;

  /// 竖栏姿态（状态区与标签栏所在的一侧），没有竖栏时为 null。
  final DuoPose? pose;

  Size get window => stage.window;
  bool get split => stage.split;
  bool get tabletop => stage.tabletop;

  /// 是否分成了两个窗格；否则信息叠在画面上（所有平台的常态）。
  bool get paned => split || tabletop;

  double get _stripLeft => pose != null && pose!.onLeft ? pose!.stripWidth : 0;
  double get _stripRight =>
      pose != null && !pose!.onLeft ? pose!.stripWidth : 0;

  /// 画面左侧让出的宽度：竖栏在左时让开它。
  ///
  /// HIG：铺满全宽的前提是不与灵动岛、状态栏冲突，所以画面只用竖栏以外
  /// 的宽度，深色底仍然铺到竖栏底下。
  double get pictureLeft => _stripLeft;

  /// 画面右侧让出的宽度：分栏时止于折痕前，否则让开竖栏。
  double get pictureRight => split ? stage.stageRight : _stripRight;

  /// 画面高度；null 表示一直到页面底。立放时只占折痕以上。
  double? get pictureHeight =>
      tabletop ? window.height - stage.videoBottom : null;

  /// 画面是否占满整页（普通手机、平板、桌面的常态）。
  bool get pictureFillsPage =>
      pictureLeft == 0 && pictureRight == 0 && pictureHeight == null;

  /// 信息窗格的左边缘：分栏时从折痕另一侧开始。
  double get infoLeft =>
      split ? stage.stage.width + PlayerStageLayout.creaseMargin * 2 : 0;

  /// 信息窗格的上边缘：立放时整体落在折痕以下。
  double get infoTop => stage.controlsTop;

  /// 分窗格时标题栏的上边缘，与窗格边缘留一点呼吸。
  double get headerTop => infoTop + 8;

  /// 分窗格时剧集信息的上边缘：排在标题栏之下。
  double get contentTop => headerTop + headerExtent + 12;
}
