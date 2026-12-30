import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Page background: a calm flat canvas with two very quiet corner washes.
///
/// The redesign drops the heavy "liquid glass" glow in favour of a clean
/// porcelain/navy canvas so posters and typography carry the page.
class AmbientGlow extends StatelessWidget {
  const AmbientGlow({super.key, required this.child, this.bottomGlow = false});

  final Widget child;
  final bool bottomGlow;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        AmbientGlowBackdrop(bottomGlow: bottomGlow),
        child,
      ],
    );
  }
}

/// 供宽窗外壳铺底：整窗统一底色 + 右上角一抹冷色柔光。
/// 内容页自身的 AmbientGlow 会再画一遍（其不透明 page 底色会盖住
/// 内容区这层），所以内容区视觉不变。
class AmbientGlowBackdrop extends StatelessWidget {
  const AmbientGlowBackdrop({super.key, this.bottomGlow = false});

  final bool bottomGlow;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final bool isDark = context.isDark;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: colors.page),
        Positioned(
          top: -300,
          right: -180,
          child: _Glow(
            size: 620,
            color: colors.glowPrimary.withValues(alpha: isDark ? 0.9 : 1),
          ),
        ),
        Positioned(
          bottom: -320,
          left: -220,
          child: _Glow(
            size: 560,
            color: colors.glowSecondary.withValues(alpha: isDark ? 0.75 : 0.8),
          ),
        ),
      ],
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}
