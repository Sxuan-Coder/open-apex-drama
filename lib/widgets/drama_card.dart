import 'package:flutter/material.dart';

import '../models/drama.dart';
import '../theme/app_colors.dart';
import '../utils/season_badge.dart';
import 'poster_artwork.dart';

class DramaCard extends StatelessWidget {
  const DramaCard({
    super.key,
    required this.drama,
    required this.onTap,
    this.showBadge = true,
    this.showSeasonBadge = false,
  });

  final Drama drama;
  final VoidCallback onTap;
  final bool showBadge;

  /// 从剧名正则识别「第N季」并显示在左上角；只在搜索结果开启，
  /// 避免首页等处误标。
  final bool showSeasonBadge;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    // 真实数据可能没有评分（rating<=0）与在追数（viewers 为空），此时隐藏。
    final String metaLine = drama.rating > 0
        ? '${drama.ratingLabel}分 · ${drama.category}'
        : drama.category;
    // 季号角标只在开启且确属多季合集时识别：单季剧没有季号可言，
    // 不跑正则，也避免把「全3季」这类总季数误当季号。多季判定优先用
    // 精确季数；只有详情标记（isMultiSeason）时也能识别季号——
    // 「猜你喜欢」条目不花额度探测季数，靠标记兜底。识别到后
    // 替代服务端 badge，避免左上角挤两个标。
    final bool multiSeason = drama.seasonCount > 1;
    final bool seasonMarked =
        multiSeason || drama.isMultiSeason;
    final String? seasonBadge =
        showSeasonBadge && seasonMarked ? seasonBadgeFromTitle(drama.title) : null;
    final String? topLeftBadge = seasonBadge ?? drama.badge;
    // 左下角要拿到真实总季数才合并成「共X季N集」；只有多季标记、
    // 未知季数时维持「全N集」，不显示含糊的季数。
    final String episodeBadge = multiSeason
        ? '共${drama.seasonCount}季${drama.episodes}集'
        : '全${drama.episodes}集';
    return Semantics(
      button: true,
      label: '${drama.title}，${drama.metaLabel}'
          '${drama.seasonCount > 1 ? '，共${drama.seasonCount}季' : ''}'
          '${drama.rating > 0 ? '，评分${drama.ratingLabel}' : ''}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: colors.shadow,
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.hairline, width: 0.8),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      PosterArtwork(drama: drama),
                      if (showBadge && topLeftBadge != null)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: _Tag(
                            label: topLeftBadge,
                            background: colors.brandStrong,
                            foreground: colors.onBrand,
                          ),
                        ),
                      // 上游 episodeCount 缺失（0）时隐藏角标，避免「全0集」。
                      if (showBadge && drama.episodes > 0)
                        Positioned(
                          left: 8,
                          bottom: 8,
                          child: _Tag(
                            label: episodeBadge,
                            background: Colors.black.withValues(alpha: 0.56),
                            foreground: Colors.white.withValues(alpha: 0.94),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              drama.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.32,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              metaLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.25,
                color: colors.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          height: 1.1,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
          color: foreground,
        ),
      ),
    );
  }
}
