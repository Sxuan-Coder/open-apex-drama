import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:foldable/foldable.dart';

import '../player/player_stage_layout.dart';

/// 播放页弹层 / 对话框的 anchorPoint。
///
/// 立放（Duo 内屏竖向半折）时指向折痕以下：框架默认选折痕以上的半屏，
/// 会盖住画面。其余姿态与平台返回空，沿用框架默认落点。
///
/// 判据与播放页的立放分区同源（[PlayerStageLayout.resolve]），弹层和
/// 控件才会落在同一半屏。
Offset? playerSheetAnchor(BuildContext context) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
    return null;
  }
  final bool folded =
      DuoMediaQuery.statusOf(context) == HingeStatus.partiallyOpen;
  final bool tabletop = PlayerStageLayout.resolve(
    window: MediaQuery.sizeOf(context),
    duo: folded,
    partiallyFolded: folded,
    fullscreen: false,
    panelOpen: false,
  ).tabletop;
  return tabletop ? const Offset(0, double.maxFinite) : null;
}
