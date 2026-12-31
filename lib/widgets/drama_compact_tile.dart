import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/drama.dart';
import '../theme/app_colors.dart';
import 'poster_artwork.dart';

/// 紧凑的剧集行：小封面 + 标题 + 一行信息，用在分栏里的竖排列表。
///
/// 行高由外层给定（列表按可用高度均分），封面保持 3:4 随行高缩放；
/// 外层用 [minExtent] 决定放得下几行。
class DramaCompactTile extends StatelessWidget {
  const DramaCompactTile({super.key, required this.drama, required this.onTap});

  final Drama drama;
  final VoidCallback onTap;

  static const double _titleSize = 14.5;
  static const double _titleHeight = 1.3;
  static const double _metaSize = 11.5;
  static const double _metaHeight = 1.25;
  static const double _textGap = 4;

  /// 一行至少要的高度：两行文字放得下，且封面不至于小到看不清。
  static double minExtent(TextScaler scaler) => math.max(
    64,
    scaler.scale(_titleSize) * _titleHeight +
        scaler.scale(_metaSize) * _metaHeight +
        _textGap +
        8,
  );

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final String meta = <String>[
      drama.category,
      if (drama.rating > 0) '${drama.ratingLabel}分',
      // 上游集数缺失（0）时不显示，避免「全0集」。
      if (drama.episodes > 0) '全${drama.episodes}集',
    ].where((String part) => part.isNotEmpty).join(' · ');
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Row(
        children: <Widget>[
          AspectRatio(
            aspectRatio: 3 / 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: PosterArtwork(drama: drama),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  drama.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _titleSize,
                    height: _titleHeight,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: _textGap),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _metaSize,
                    height: _metaHeight,
                    color: colors.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: colors.textTertiary,
          ),
        ],
      ),
    );
  }
}
