import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'duo_layout.dart';

/// Horizontal page padding that keeps content centered and capped at 720dp on
/// tablets while staying at 16dp on phones.
/// 桌面（Windows / macOS / Linux）放宽到 1200dp：宽窗下内容铺满（对标桌面短剧
/// 客户端），移动端（含平板）维持原 720dp 封顶不变。
/// iPhone Duo 竖栏姿态同样放宽：内屏横向按 720 封顶会在两侧各空出一条。
double horizontalPagePadding(BuildContext context) {
  final double width = MediaQuery.sizeOf(context).width;
  final double maxContentWidth =
      Platform.isWindows ||
          Platform.isMacOS ||
          Platform.isLinux ||
          DuoPose.of(context) != null
      ? 1200
      : AppTokens.maxContentWidth;
  if (width > maxContentWidth + AppTokens.pagePadding * 2) {
    return (width - maxContentWidth) / 2;
  }
  return AppTokens.pagePadding;
}

/// 表单、设置列表等单列阅读页的水平边距：宽屏下限制最大内容宽度（默认 720dp）
/// 并居中，避免左侧标题与右侧开关相距过远。
double horizontalFormPadding(
  BuildContext context, {
  double maxWidth = AppTokens.maxContentWidth,
}) {
  final double width = MediaQuery.sizeOf(context).width;
  if (width > maxWidth + AppTokens.pagePadding * 2) {
    return (width - maxWidth) / 2;
  }
  return AppTokens.pagePadding;
}

/// Page content width after [horizontalPagePadding], floored at zero so the
/// first frame (viewport metrics still empty) cannot yield negative grid
/// extents.
double pageContentWidth(BuildContext context) {
  return math.max(
    0,
    MediaQuery.sizeOf(context).width - horizontalPagePadding(context) * 2,
  );
}

/// Responsive column count for the poster grid.
/// 宽窗（桌面）阶梯放宽到 6 列，海报尺寸保持接近移动端的观感。
int dramaGridColumns(double contentWidth) {
  if (contentWidth < 300) {
    return 2;
  }
  if (contentWidth >= 1160) {
    return 6;
  }
  if (contentWidth >= 880) {
    return 5;
  }
  if (contentWidth >= 600) {
    return 4;
  }
  return 3;
}
