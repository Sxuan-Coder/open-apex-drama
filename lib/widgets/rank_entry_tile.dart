import 'package:flutter/material.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import '../theme/app_colors.dart';
import 'poster_artwork.dart';
import 'rank_tile_parts.dart';

/// 短剧榜的一行：名次 + 封面 + 标题/热度/标签，点击进入剧集详情。
class DramaRankTile extends StatelessWidget {
  const DramaRankTile({
    super.key,
    required this.entry,
    required this.drama,
    this.onTap,
  });

  final RankEntry entry;
  final Drama drama;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final String meta = drama.metaLabel;
    return Semantics(
      button: onTap != null,
      label: [
        '第${entry.rank}名',
        drama.title,
        if (entry.score.isNotEmpty) entry.score,
      ].join('，'),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.hairline, width: 0.8),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              RankNumber(rank: entry.rank),
              const SizedBox(width: 10),
              Container(
                width: 62,
                height: 84,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colors.hairline.withValues(alpha: 0.7),
                    width: 0.8,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: PosterArtwork(
                    drama: drama,
                    variant: PosterVariant.thumb,
                  ),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      drama.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    if (entry.score.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      RankScoreLine(score: entry.score),
                    ],
                    if (entry.actor.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 5),
                      Text(
                        entry.actor,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.2,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                    if (meta.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 5),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.2,
                          color: colors.textTertiary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 18,
                  color: colors.brand,
                ),
              ),
            ],
          ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 演员榜的一行：圆头像 + 姓名/人气/作品数/介绍。
///
/// 演员行没有可打开的真实页面，因此刻意不做成可点击控件。
class ActorRankTile extends StatelessWidget {
  const ActorRankTile({super.key, required this.entry});

  final RankEntry entry;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    // 服务端给的 details 原样展示，不附加"代表作"等语义。
    final List<String> details = entry.details
        .map((String line) => line.trim())
        .where((String line) => line.isNotEmpty)
        .toList(growable: false);

    return Semantics(
      label: [
        '第${entry.rank}名',
        if (entry.actor.isNotEmpty) entry.actor,
        if (entry.score.isNotEmpty) entry.score,
        ...details,
        if (entry.intro.isNotEmpty) entry.intro,
      ].join('，'),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.hairline, width: 0.8),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
          child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            RankNumber(rank: entry.rank),
            const SizedBox(width: 10),
            RankActorAvatar(url: entry.avatarUrl),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (entry.actor.isNotEmpty)
                    Text(
                      entry.actor,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                  if (entry.score.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    RankScoreLine(score: entry.score),
                  ],
                  if (details.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    Text(
                      details.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.2,
                        color: colors.textTertiary,
                      ),
                    ),
                  ],
                  if (entry.intro.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    Text(
                      entry.intro,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.35,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
