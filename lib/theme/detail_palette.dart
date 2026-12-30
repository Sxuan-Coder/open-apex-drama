import 'package:flutter/material.dart';

import 'app_colors.dart';

/// 详情页配色：跟随全局明暗切换，不再固定深色。
///
/// 深色保持原来的沉浸式观感（近黑底、半透明白字），浅色改用全局
/// 暖白底 + 深浅文字与品牌色。详情页及其桌面双栏主体统一从这里取色。
@immutable
class DetailPalette {
  const DetailPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceMuted,
    required this.hairline,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.textDisabled,
    required this.icon,
    required this.accent,
    required this.accentBright,
    required this.accentText,
    required this.accentSoft,
    required this.accentSoftBorder,
    required this.chipSelectedBg,
    required this.chipSelectedFg,
    required this.episodeSelectedBg,
    required this.episodeSelectedFg,
    required this.posterBorder,
    required this.posterShadow,
  });

  final bool isDark;

  /// 页面底色。
  final Color background;

  /// 主面板/卡片底（右侧选集面板、简介块等）。
  final Color surface;

  /// 面板内的次级元素底（集号默认格、标签、未选中的季/区间按钮）。
  final Color surfaceMuted;

  final Color hairline;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color textDisabled;
  final Color icon;
  final Color accent;

  /// 评分/收藏等需要更亮的品牌高亮色。
  final Color accentBright;
  final Color accentText;
  final Color accentSoft;
  final Color accentSoftBorder;

  /// 浅底深字选中态（移动端集号、季 chip、桌面季片）。
  final Color chipSelectedBg;
  final Color chipSelectedFg;

  /// 实心品牌色选中态（桌面端选集网格）。
  final Color episodeSelectedBg;
  final Color episodeSelectedFg;

  final Color posterBorder;
  final Color posterShadow;

  static DetailPalette of(BuildContext context) {
    final AppColors colors = context.colors;
    if (context.isDark) {
      return DetailPalette(
        isDark: true,
        background: AppTokens.detailBackground,
        surface: AppTokens.immersiveSurface,
        surfaceMuted: AppTokens.immersiveSurfaceRaised,
        hairline: AppTokens.immersiveHairline,
        textPrimary: Colors.white,
        textSecondary: Colors.white.withValues(alpha: 0.72),
        textTertiary: Colors.white.withValues(alpha: 0.48),
        textDisabled: Colors.white.withValues(alpha: 0.34),
        icon: Colors.white,
        accent: colors.brand,
        accentBright: AppTokens.immersiveAccentBright,
        accentText: colors.accentText,
        accentSoft: colors.accentSoft,
        accentSoftBorder: colors.accentSoftBorder,
        chipSelectedBg: const Color(0xFFE4EAF7),
        chipSelectedFg: AppTokens.immersiveAccentDeep,
        episodeSelectedBg: AppTokens.immersiveAccentDeep,
        episodeSelectedFg: colors.onBrand,
        posterBorder: Colors.white.withValues(alpha: 0.08),
        posterShadow: Colors.black.withValues(alpha: 0.35),
      );
    }
    return DetailPalette(
      isDark: false,
      background: colors.page,
      surface: colors.surface,
      surfaceMuted: colors.surfaceMuted,
      hairline: colors.hairline,
      textPrimary: colors.textPrimary,
      textSecondary: colors.textSecondary,
      textTertiary: colors.textTertiary,
      textDisabled: colors.textTertiary.withValues(alpha: 0.55),
      icon: colors.textPrimary,
      accent: colors.brand,
      accentBright: colors.brand,
      accentText: colors.accentText,
      accentSoft: colors.accentSoft,
      accentSoftBorder: colors.accentSoftBorder,
      chipSelectedBg: colors.accentSoft,
      chipSelectedFg: colors.accentText,
      episodeSelectedBg: colors.brandDeep,
      episodeSelectedFg: colors.onBrand,
      posterBorder: colors.hairline,
      posterShadow: colors.shadow,
    );
  }
}
