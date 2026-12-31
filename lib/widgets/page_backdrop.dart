import 'package:flutter/material.dart';

import 'ambient_glow.dart';

/// 一级页面的底衬。
///
/// 外壳已把水平安全区扣掉时（见 HorizontalInsetPane），整窗光晕由外壳铺好，
/// 页面再画一份会在竖栏 / 刘海边界露出一条竖直接缝，这时保持透明。
class PageBackdrop extends StatelessWidget {
  const PageBackdrop({super.key, required this.child, this.bottomGlow = false});

  final Widget child;

  /// 同 [AmbientGlow.bottomGlow]：页面底部再补一团光晕。
  final bool bottomGlow;

  /// viewPadding 仍有水平安全区而 padding 已归零 = 有外层让过位。
  static bool drawnOutside(BuildContext context) =>
      MediaQuery.viewPaddingOf(context).horizontal > 0 &&
      MediaQuery.paddingOf(context).horizontal == 0;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // 用占位而不是去掉：折叠 / 旋转切换时 child 的槽位不变，状态不丢。
        if (drawnOutside(context))
          const SizedBox.shrink()
        else
          AmbientGlowBackdrop(bottomGlow: bottomGlow),
        child,
      ],
    );
  }
}
