import 'package:flutter/material.dart';

/// Semantic color tokens for the app.
///
/// "Frost & Ink" palette: light mode is a cool porcelain fog with cobalt-blue
/// accents; dark mode is a deep navy-ink canvas with glacier-blue accents.
/// Every surface, text and brand color is provided here so no screen needs to
/// hard code a theme-specific color.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.page,
    required this.surface,
    required this.surfaceMuted,
    required this.navBar,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.hairline,
    required this.brand,
    required this.brandBright,
    required this.brandStrong,
    required this.brandDeep,
    required this.onBrand,
    required this.accentText,
    required this.accentSoft,
    required this.accentSoftBorder,
    required this.goldText,
    required this.goldSoft,
    required this.rankGold,
    required this.shadow,
    required this.glowPrimary,
    required this.glowSecondary,
  });

  final Color page;
  final Color surface;
  final Color surfaceMuted;
  final Color navBar;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color hairline;

  /// Primary action / selection color. Cobalt blue in light mode, glacier
  /// blue in dark mode.
  final Color brand;
  final Color brandBright;

  /// Filled brand surface that always carries white text (chips, badges,
  /// CTAs). Kept dark enough for a 4.5:1 contrast ratio.
  final Color brandStrong;

  /// Darker end of the brand gradient.
  final Color brandDeep;
  final Color onBrand;

  /// Brand tinted text on soft surfaces. Always darker/lighter than [brand]
  /// so small labels keep enough contrast.
  final Color accentText;
  final Color accentSoft;
  final Color accentSoftBorder;

  final Color goldText;
  final Color goldSoft;

  /// Color for the second / third place numbers on the ranking screen.
  final Color rankGold;

  final Color shadow;
  final Color glowPrimary;
  final Color glowSecondary;

  /// Diagonal CTA gradient: bright corner to the solid brand color.
  LinearGradient get brandGradient => LinearGradient(
    colors: <Color>[brandStrong, brandDeep],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const AppColors light = AppColors(
    page: Color(0xFFF3F5F9),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFEAEEF5),
    navBar: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF4B5565),
    textTertiary: Color(0xFF6B7689),
    hairline: Color(0xFFE2E7F0),
    brand: Color(0xFF2F5BF6),
    brandBright: Color(0xFF5B80FF),
    brandStrong: Color(0xFF2346D8),
    brandDeep: Color(0xFF1B39B8),
    onBrand: Color(0xFFFFFFFF),
    accentText: Color(0xFF2346D8),
    accentSoft: Color(0xFFE8EEFF),
    accentSoftBorder: Color(0xFFC9D7FF),
    goldText: Color(0xFF8A6414),
    goldSoft: Color(0xFFFFF4DC),
    rankGold: Color(0xFFC28A33),
    shadow: Color(0x140B1B3A),
    glowPrimary: Color(0x1A2F5BF6),
    glowSecondary: Color(0x1400A3C7),
  );

  static const AppColors dark = AppColors(
    page: Color(0xFF0A0D14),
    surface: Color(0xFF121824),
    surfaceMuted: Color(0xFF1A2233),
    navBar: Color(0xFF0D1119),
    textPrimary: Color(0xFFF2F6FC),
    textSecondary: Color(0xFF9DA9BE),
    textTertiary: Color(0xFF7C889E),
    hairline: Color(0xFF232D42),
    brand: Color(0xFF5C8AFF),
    brandBright: Color(0xFF8AAEFF),
    brandStrong: Color(0xFF3563EB),
    brandDeep: Color(0xFF2A4FC4),
    onBrand: Color(0xFFFFFFFF),
    accentText: Color(0xFF9DB8FF),
    accentSoft: Color(0xFF16223E),
    accentSoftBorder: Color(0xFF2A3D68),
    goldText: Color(0xFFF0C680),
    goldSoft: Color(0xFF2B2214),
    rankGold: Color(0xFFF2B45E),
    shadow: Color(0x40000000),
    glowPrimary: Color(0x2E5C8AFF),
    glowSecondary: Color(0x1F2FB8E0),
  );

  @override
  AppColors copyWith({
    Color? page,
    Color? surface,
    Color? surfaceMuted,
    Color? navBar,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? hairline,
    Color? brand,
    Color? brandBright,
    Color? brandStrong,
    Color? brandDeep,
    Color? onBrand,
    Color? accentText,
    Color? accentSoft,
    Color? accentSoftBorder,
    Color? goldText,
    Color? goldSoft,
    Color? rankGold,
    Color? shadow,
    Color? glowPrimary,
    Color? glowSecondary,
  }) {
    return AppColors(
      page: page ?? this.page,
      surface: surface ?? this.surface,
      surfaceMuted: surfaceMuted ?? this.surfaceMuted,
      navBar: navBar ?? this.navBar,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      hairline: hairline ?? this.hairline,
      brand: brand ?? this.brand,
      brandBright: brandBright ?? this.brandBright,
      brandStrong: brandStrong ?? this.brandStrong,
      brandDeep: brandDeep ?? this.brandDeep,
      onBrand: onBrand ?? this.onBrand,
      accentText: accentText ?? this.accentText,
      accentSoft: accentSoft ?? this.accentSoft,
      accentSoftBorder: accentSoftBorder ?? this.accentSoftBorder,
      goldText: goldText ?? this.goldText,
      goldSoft: goldSoft ?? this.goldSoft,
      rankGold: rankGold ?? this.rankGold,
      shadow: shadow ?? this.shadow,
      glowPrimary: glowPrimary ?? this.glowPrimary,
      glowSecondary: glowSecondary ?? this.glowSecondary,
    );
  }

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) {
      return this;
    }
    return AppColors(
      page: Color.lerp(page, other.page, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      navBar: Color.lerp(navBar, other.navBar, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      brandBright: Color.lerp(brandBright, other.brandBright, t)!,
      brandStrong: Color.lerp(brandStrong, other.brandStrong, t)!,
      brandDeep: Color.lerp(brandDeep, other.brandDeep, t)!,
      onBrand: Color.lerp(onBrand, other.onBrand, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentSoftBorder: Color.lerp(
        accentSoftBorder,
        other.accentSoftBorder,
        t,
      )!,
      goldText: Color.lerp(goldText, other.goldText, t)!,
      goldSoft: Color.lerp(goldSoft, other.goldSoft, t)!,
      rankGold: Color.lerp(rankGold, other.rankGold, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      glowPrimary: Color.lerp(glowPrimary, other.glowPrimary, t)!,
      glowSecondary: Color.lerp(glowSecondary, other.glowSecondary, t)!,
    );
  }
}

/// Fixed brand tokens shared by both themes: membership gold, the always-dark
/// immersive surfaces used by the detail and player screens, and layout units.
abstract final class AppTokens {
  static const Color gold = Color(0xFFE9AE5B);
  static const Color goldDeep = Color(0xFFC98A35);
  static const Color goldLight = Color(0xFFF8D79C);

  /// Champagne gradient used by the membership banner and crown badges.
  static const LinearGradient gradientGold = LinearGradient(
    colors: <Color>[Color(0xFFF9D99F), Color(0xFFEAB15C)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient gradientCrown = LinearGradient(
    colors: <Color>[Color(0xFFFFE9BE), Color(0xFFF2C172)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Membership strip: warm ivory to muted champagne.
  static const LinearGradient gradientChampagne = LinearGradient(
    colors: <Color>[Color(0xFFF7E3BF), Color(0xFFDFC08A)],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  /// Detail and player deliberately stay dark in both themes.
  static const Color playerBackground = Color(0xFF07090D);
  static const Color detailBackground = Color(0xFF0A0D14);
  static const Color immersiveSurface = Color(0xFF121824);
  static const Color immersiveSurfaceRaised = Color(0xFF1A2233);
  static const Color immersiveHairline = Color(0xFF242F45);
  static const Color immersiveTextSecondary = Color(0xB3FFFFFF);
  static const Color immersiveTextTertiary = Color(0x8AFFFFFF);
  static const Color immersiveAccent = Color(0xFF5C8AFF);
  static const Color immersiveAccentBright = Color(0xFF8FB0FF);

  /// Deep cobalt used for small text on a light chip inside the dark detail
  /// page, and for the solid selected episode tile.
  static const Color immersiveAccentDeep = Color(0xFF2B4FC9);

  static const double pagePadding = 16;
  static const double maxContentWidth = 720;
  static const double cardRadius = 16;
  static const double smallRadius = 10;
}

extension AppColorsContext on BuildContext {
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;

  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

extension AppColorsShadow on AppColors {
  List<BoxShadow> get softShadow => <BoxShadow>[
    BoxShadow(color: shadow, blurRadius: 20, offset: const Offset(0, 8)),
  ];
}
