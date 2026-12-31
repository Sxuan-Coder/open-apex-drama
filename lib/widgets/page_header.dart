import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'duo_layout.dart';

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.trailing,
    this.showBack = true,
    this.onBack,
  });

  final String title;
  final Widget? trailing;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    // iPhone Duo 竖栏姿态：返回键在侧边竖栏里，标题改为靠左（Apple HIG）。
    final bool backInStrip = AdaptivePage.backInStripOf(context);
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 58,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            if (showBack && !backInStrip)
              Positioned(
                left: 10,
                child: IconButton(
                  tooltip: '返回',
                  onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                  icon: Icon(
                    Icons.arrow_back_ios_new_rounded,
                    size: 18,
                    color: colors.textPrimary,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                ),
              ),
            Container(
              alignment: backInStrip ? Alignment.centerLeft : Alignment.center,
              padding: backInStrip
                  ? const EdgeInsets.only(left: AppTokens.pagePadding, right: 58)
                  : const EdgeInsets.symmetric(horizontal: 58),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: backInStrip ? TextAlign.start : TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                  color: colors.textPrimary,
                ),
              ),
            ),
            if (trailing != null) Positioned(right: 12, child: trailing!),
          ],
        ),
      ),
    );
  }
}
