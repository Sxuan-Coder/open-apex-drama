import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../download/download_paths.dart';
import '../models/drama.dart';
import '../providers/download_providers.dart';
import '../screens/player_screen.dart';
import '../services/download/download_store.dart';
import '../theme/app_colors.dart';
import '../widgets/duo_layout.dart';
import '../widgets/duo_reflow.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/underline_tabs.dart';
import '../widgets/ambient_glow.dart';

/// 我的下载：已下载的剧按剧分组展示；下载中展示队列与进度。
class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key, required this.onBrowse});

  final VoidCallback onBrowse;

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  int _tabIndex = 0;

  void _goBrowse() {
    widget.onBrowse();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final AsyncValue<DownloadSnapshot> snapshot =
        ref.watch(downloadStoreProvider);
    final ValueNotifier<List<DownloadQueueItem>> queue =
        ref.watch(downloadManagerProvider).queue;

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: AdaptivePage(
          // 两栏列表要知道折痕在哪，须在扣掉安全区的这一层解出。
          child: ContentFoldScope(
            child: Builder(
              builder: (BuildContext context) =>
                  _buildContent(context, snapshot, queue),
            ),
          ),
        ),
      ),
    );
  }

  /// 边距按 [AdaptivePage] 扣除安全区后的宽度算，因此放在它之下构建。
  Widget _buildContent(
    BuildContext context,
    AsyncValue<DownloadSnapshot> snapshot,
    ValueNotifier<List<DownloadQueueItem>> queue,
  ) {
    final double horizontal = horizontalPagePadding(context);
    return Column(
      children: <Widget>[
        const PageHeader(title: '我的下载'),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontal),
          child: UnderlineTabs(
            labels: const <String>['已下载', '下载中'],
            selectedIndex: _tabIndex,
            onChanged: (int index) => setState(() => _tabIndex = index),
          ),
        ),
        Expanded(
          child: SafeArea(
            top: false,
            child: _tabIndex == 0
                ? _DownloadedList(snapshot: snapshot, onBrowse: _goBrowse)
                : _QueueList(
                    queue: queue,
                    manager: ref.read(downloadManagerProvider),
                    onBrowse: _goBrowse,
                  ),
          ),
        ),
      ],
    );
  }
}

class _DownloadedList extends StatefulWidget {
  const _DownloadedList({required this.snapshot, required this.onBrowse});

  final AsyncValue<DownloadSnapshot> snapshot;
  final VoidCallback onBrowse;

  @override
  State<_DownloadedList> createState() => _DownloadedListState();
}

class _DownloadedListState extends State<_DownloadedList> {
  /// 每部剧一个 GlobalKey：单列与两栏之间切换（折叠、展开）时卡片换了
  /// 父节点，靠它把「已展开」「删除中」的状态带过去。
  final Map<String, GlobalKey> _cardKeys = <String, GlobalKey>{};

  @override
  Widget build(BuildContext context) {
    final VoidCallback onBrowse = widget.onBrowse;
    return widget.snapshot.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (Object error, StackTrace _) => Center(
        child: Text('读取下载列表失败：$error',
            style: const TextStyle(fontSize: 13)),
      ),
      data: (DownloadSnapshot data) {
        if (data.dramas.isEmpty) {
          return Center(
            child: SingleChildScrollView(
              child: EmptyState(
                icon: Icons.file_download_outlined,
                accent: const Color(0xFF7E9BE0),
                title: '暂无下载内容',
                message: '在详情页长按集号即可缓存整集，离线也能看',
                actionLabel: '去逛逛',
                onAction: onBrowse,
              ),
            ),
          );
        }
        _cardKeys.removeWhere(
          (String id, GlobalKey _) =>
              !data.dramas.any((DownloadedDrama drama) => drama.id == id),
        );
        return ReflowList(
          // 卡片可展开，两栏各自堆叠，展开一张不在邻栏留空。
          stackColumns: true,
          itemCount: data.dramas.length,
          itemBuilder: (BuildContext context, int index) {
            final DownloadedDrama drama = data.dramas[index];
            return _DramaCard(
              key: _cardKeys.putIfAbsent(drama.id, GlobalKey.new),
              drama: drama,
            );
          },
        );
      },
    );
  }
}

class _DramaCard extends ConsumerStatefulWidget {
  const _DramaCard({super.key, required this.drama});

  final DownloadedDrama drama;

  @override
  ConsumerState<_DramaCard> createState() => _DramaCardState();
}

class _DramaCardState extends ConsumerState<_DramaCard> {
  bool _expanded = false;
  bool _deleting = false;

  DownloadedDrama get drama => widget.drama;

  Future<void> _deleteEpisode(String episodeId) async {
    if (_deleting) {
      return;
    }
    setState(() => _deleting = true);
    String? error;
    try {
      for (final String root in await DownloadPaths.knownRoots()) {
        await DownloadStore.deleteEpisode(root, drama.id, episodeId);
      }
    } catch (e) {
      // Windows 上文件被占用（正被播放/杀毒扫描）会抛：提示而不是静默。
      error = '$e';
    }
    if (mounted) {
      setState(() => _deleting = false);
    }
    if (error != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('删除失败：$error')),
        );
      }
      return;
    }
    ref.invalidate(downloadStoreProvider);
  }

  void _play(DownloadedEpisode episode) {
    unawaited(openPlayer(
      context,
      _minimalDrama(),
      episodeNumber: episode.number <= 0 ? 1 : episode.number,
      localEpisodeId: episode.episodeId,
    ));
  }

  /// 本地只有剧 id / 剧名 / 封面色，构造最小 Drama 供播放页用；
  /// 离线播放走 localEpisodeId 分支，不依赖这里的集数信息。
  Drama _minimalDrama() => Drama(
        id: drama.id,
        title: drama.title,
        kind: '',
        category: '',
        tags: const <String>[],
        episodes: drama.episodes.length,
        rating: 0,
        viewers: '',
        description: '',
        coverColors: <Color>[
          for (final int value in drama.coverSeed) Color(value),
        ],
        episodeTitles: const <String>[],
      );

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final List<DownloadedEpisode> episodes = drama.episodes.values.toList()
      ..sort((DownloadedEpisode a, DownloadedEpisode b) =>
          a.number.compareTo(b.number));
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        drama.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '已缓存 ${drama.episodes.length} 集 · '
                  '${_totalSize(drama)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (_expanded) ...<Widget>[
            const SizedBox(height: 8),
            for (final DownloadedEpisode episode in episodes)
              _EpisodeRow(
                episode: episode,
                deleting: _deleting,
                onPlay: () => _play(episode),
                onDelete: () => unawaited(_deleteEpisode(episode.episodeId)),
              ),
          ],
        ],
      ),
    );
  }

  static String _totalSize(DownloadedDrama drama) {
    int bytes = 0;
    for (final DownloadedEpisode episode in drama.episodes.values) {
      bytes += episode.sizeBytes;
    }
    return formatDownloadSize(bytes);
  }
}

/// 字节数的可读文案（KB / MB），下载页两处共用。
String formatDownloadSize(int bytes) {
  if (bytes < 1 << 20) {
    return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
  }
  return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.episode,
    required this.deleting,
    required this.onPlay,
    required this.onDelete,
  });

  final DownloadedEpisode episode;
  final bool deleting;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              episode.number > 0 ? '第${episode.number}集' : '未知集',
              style: const TextStyle(fontSize: 13.5),
            ),
          ),
          Text(
            formatDownloadSize(episode.sizeBytes),
            style: TextStyle(fontSize: 11.5, color: colors.textSecondary),
          ),
          IconButton(
            tooltip: '播放',
            icon: const Icon(Icons.play_circle_outline_rounded, size: 22),
            onPressed: onPlay,
          ),
          IconButton(
            tooltip: '删除',
            icon: _DeleteActionIcon(
              deleting: deleting,
              colors: colors,
            ),
            onPressed: deleting ? null : onDelete,
          ),
        ],
      ),
    );
  }

}

/// 删除按钮的小图标：进行中转圈，否则画删除 outline。
class _DeleteActionIcon extends StatelessWidget {
  const _DeleteActionIcon({required this.deleting, required this.colors});

  final bool deleting;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    if (deleting) {
      return SizedBox(
        width: 22,
        height: 22,
        child: const CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(
      Icons.delete_outline_rounded,
      size: 22,
      color: colors.textSecondary,
    );
  }
}

class _QueueList extends ConsumerWidget {
  const _QueueList({
    required this.queue,
    required this.manager,
    required this.onBrowse,
  });

  final ValueNotifier<List<DownloadQueueItem>> queue;
  final DownloadManager manager;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<List<DownloadQueueItem>>(
      valueListenable: queue,
      builder:
          (BuildContext context, List<DownloadQueueItem> items, Widget? _) {
        if (items.isEmpty) {
          return Center(
            child: SingleChildScrollView(
              child: EmptyState(
                icon: Icons.downloading_rounded,
                accent: const Color(0xFF7E9BE0),
                title: '暂无正在下载的任务',
                message: '缓存后即可离线观看，随时随地开看',
                actionLabel: '去逛逛',
                onAction: onBrowse,
              ),
            ),
          );
        }
        return ReflowList(
          itemCount: items.length,
          itemBuilder: (BuildContext context, int index) {
            final DownloadQueueItem item = items[index];
            return _QueueCard(item: item, manager: manager);
          },
        );
      },
    );
  }
}

class _QueueCard extends StatelessWidget {
  const _QueueCard({required this.item, required this.manager});

  final DownloadQueueItem item;
  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final String statusLabel = switch (item.status) {
      DownloadQueueStatus.queued => '排队中',
      DownloadQueueStatus.running => '下载中',
      DownloadQueueStatus.completed => '已完成',
      DownloadQueueStatus.failed => '失败',
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${item.dramaTitle} · 第${item.episodeNumber}集',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                if (item.status == DownloadQueueStatus.running)
                  ValueListenableBuilder<double>(
                    valueListenable: manager.progressOf(item.episodeId),
                    builder: (BuildContext context, double value, _) => Row(
                      children: <Widget>[
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: value <= 0 ? null : value,
                              minHeight: 4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          value <= 0
                              ? statusLabel
                              : '${(value * 100).toStringAsFixed(0)}%',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    item.error ?? statusLabel,
                    style: TextStyle(
                      fontSize: 12,
                      color: item.status == DownloadQueueStatus.failed
                          ? colors.textTertiary
                          : colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          if (item.status == DownloadQueueStatus.queued ||
              item.status == DownloadQueueStatus.running)
            IconButton(
              tooltip: '取消',
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: () => manager.cancel(item.episodeId),
            ),
        ],
      ),
    );
  }
}
