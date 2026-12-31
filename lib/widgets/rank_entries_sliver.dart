import 'package:flutter/material.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import 'duo_fold.dart';
import 'rank_entry_tile.dart';

/// 榜单列数：手机单列，≥720 双列，≥1160 三列。
int rankColumns(double width) {
  if (width >= 1160) {
    return 3;
  }
  return width >= 720 ? 2 : 1;
}

/// 榜单条目列表：按列宽把条目横向排成多列。
///
/// 每行按自身类型渲染：演员行是圆头像列表且不可点击，短剧行打开剧集详情。
class RankEntriesSliver extends StatelessWidget {
  const RankEntriesSliver({
    super.key,
    required this.entries,
    required this.horizontalPadding,
    this.onOpen,
  });

  final List<RankEntry> entries;
  final double horizontalPadding;

  /// 短剧行的点击回调；演员行始终不可点击。
  final void Function(RankEntry entry)? onOpen;

  @override
  Widget build(BuildContext context) {
    final int columns = rankColumns(MediaQuery.sizeOf(context).width);
    // 半折时两列分居折痕两侧；单列与三列照常。
    final DuoFoldSplit? fold = columns == 2
        ? duoFoldSplitInPane(context, margin: horizontalPadding)
        : null;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 6, horizontalPadding, 0),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((BuildContext context, int index) {
          final int start = index * columns;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: DuoFoldRow(
              fold: fold,
              gap: 18,
              children: <Widget>[
                for (int j = start; j < start + columns; j++)
                  j < entries.length
                      ? _tile(entries[j])
                      : const SizedBox.shrink(),
              ],
            ),
          );
        }, childCount: (entries.length + columns - 1) ~/ columns),
      ),
    );
  }

  Widget _tile(RankEntry entry) {
    if (entry.isActor) {
      return ActorRankTile(entry: entry);
    }
    // 缺剧集数据的行无法打开详情，调用方已过滤，这里兜底不渲染空行。
    final Drama? drama = entry.drama;
    if (drama == null) {
      return const SizedBox.shrink();
    }
    return DramaRankTile(
      entry: entry,
      drama: drama,
      onTap: onOpen == null ? null : () => onOpen!(entry),
    );
  }
}
