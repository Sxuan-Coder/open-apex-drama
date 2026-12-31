import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/watch_store.dart';
import '../data/mock_data.dart';
import '../data/recommend_rotation.dart';
import '../data/remote/openhongguo_service.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../providers/download_providers.dart';
import '../models/series_detail.dart';
import '../providers/data_providers.dart';
import '../providers/watch_providers.dart';
import '../services/drama_share.dart';
import '../theme/detail_palette.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/comment_section.dart';
import '../widgets/drama_detail_desktop_body.dart';
import '../widgets/duo_fold.dart';
import '../widgets/duo_layout.dart';
import '../widgets/page_layout.dart';
import '../widgets/poster_artwork.dart';
import '../widgets/section_header.dart';
import '../widgets/underline_tabs.dart';
import 'placeholder_screen.dart';
import 'player_screen.dart';

Future<void> openDramaDetail(BuildContext context, Drama drama) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => DramaDetailScreen(drama: drama),
    ),
  );
}

class DramaDetailScreen extends ConsumerStatefulWidget {
  const DramaDetailScreen({super.key, required this.drama});

  final Drama drama;

  @override
  ConsumerState<DramaDetailScreen> createState() => _DramaDetailScreenState();
}

class _DramaDetailScreenState extends ConsumerState<DramaDetailScreen> {
  /// 双栏布局左右留白；折痕定位也要用，两处须一致。
  static const double _wideMargin = 28;

  /// 竖栏里每个页面操作按钮的边长。
  static const double _stripActionSize = 48;

  int _tabIndex = 0;
  int? _selectedEpisode;

  /// 未手动选季时跟随最近观看记录，没有记录则采用详情页默认季。
  int _seasonIndex = -1;

  /// 播放前的「等分集」状态：详情页刚打开、分集还在路上时点播放，先等
  /// 分集回来再进播放页，期间按钮禁用，避免重复请求与「未开播」误报。
  bool _preparingPlayback = false;

  void _selectSeason(int index) {
    if (index == _seasonIndex) {
      return;
    }
    setState(() {
      _seasonIndex = index;
      // 让新季使用自己的观看记录。
      _selectedEpisode = null;
    });
  }

  void _retryDetail() {
    ref.invalidate(seriesDetailProvider(widget.drama.id));
  }

  @override
  Widget build(BuildContext context) {
    // 详情聚合（完整数据 + 多季 + 相关推荐）；加载中/失败时沿用传入的剧，
    // 页面始终有内容可看，不闪空也不白屏。
    final AsyncValue<SeriesDetailData> detailAsync =
        ref.watch(seriesDetailProvider(widget.drama.id));
    final SeriesDetailData? detail = detailAsync.value;
    final Drama drama = detail?.drama ?? widget.drama;

    final List<SeasonInfo> seasons = detail?.seasons ?? const <SeasonInfo>[];
    final bool showSeasons =
        detail != null && detail.isMultiSeason && seasons.isNotEmpty;
    final history = ref.watch(historyProvider).value ?? const <WatchSnapshot>[];
    int seasonIndex = _seasonIndex;
    if (showSeasons && (seasonIndex < 0 || seasonIndex >= seasons.length)) {
      final latest = history.where(
        (entry) => seasons.any((season) => season.seriesId == entry.seriesId),
      ).firstOrNull;
      seasonIndex = latest == null
          ? seasons.indexOf(detail.currentSeason ?? seasons.first)
          : seasons.indexWhere((season) => season.seriesId == latest.seriesId);
    }

    // 真实分集：多季剧按选中季的 seriesId 拉取，其余情况用剧 id；
    // 加载失败时回退到剧本身的集数字段。
    final String episodesSeriesId =
        showSeasons ? seasons[seasonIndex].seriesId : drama.id;
    final AsyncValue<List<EpisodeInfo>> episodesAsync =
        ref.watch(episodesProvider(episodesSeriesId));
    final seen = history.where((entry) => entry.seriesId == episodesSeriesId).firstOrNull;
    final episodeCount = showSeasons ? seasons[seasonIndex].episodeCount : drama.episodes;
    final int episode = _selectedEpisode ??
        (seen != null && seen.lastEpisodeNumber >= 1 &&
                seen.lastEpisodeNumber <= episodeCount ? seen.lastEpisodeNumber : 1);
    // 收藏态与追剧页共用同一 store，状态天然联动。
    final bool isFavorite = ref.watch(isFavoriteProvider(drama.id));
    // 分栏仍按整窗宽度决定：双栏宽度已随内容区伸缩，普通手机横屏扣掉两侧
    // 刘海后不足 840 也排得下，且比单列更省高度。
    final bool isWide = MediaQuery.sizeOf(context).width >= 840;
    // 三个操作要竖排进竖栏；灵动岛撑高或窗口被画中画压矮到放不下时，
    // 退回横向顶栏，不让按钮溢出或被裁掉。
    final DuoPose? duo = DuoPose.of(context);
    final DuoPose? pose =
        duo != null && DuoStrip.extentOf(context, duo) >= 3 * _stripActionSize
        ? duo
        : null;
    final DuoFoldSplit? fold = duoFoldSplit(
      context,
      contentLeft: MediaQuery.paddingOf(context).left + _wideMargin,
    );
    // 点集号直接播放与「立即播放」共用同一入口；返回后清掉临时选中，
    // 让季与集回到默认展示。
    Future<void> playAt(int targetEpisode) async {
      if (_preparingPlayback) {
        return; // 等待分集的这段时间里连点只有一次生效。
      }
      setState(() => _preparingPlayback = true);
      try {
        // 刚进详情就点播放时，分集可能还没回来（列表卡片上的集数也可能是
        // 0）。直接进播放页会让它在服务端还没给分集时报「未开播」；这里先
        // 把这一步等完，等同于播放前的懒加载。
        final List<EpisodeInfo> ready;
        try {
          ready = await ref.read(episodesProvider(episodesSeriesId).future);
        } catch (error) {
          // 失败要作废缓存，否则下一次点播放立刻拿到同一个错误。
          ref.invalidate(episodesProvider(episodesSeriesId));
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    error is ApiException
                        ? error.userMessage
                        : '分集加载失败，请重试',
                  ),
                ),
              );
          }
          return;
        }
        if (ready.isEmpty) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    showSeasons ? '该季暂未开播，敬请期待' : '该剧暂未开播，敬请期待',
                  ),
                ),
              );
          }
          return;
        }
        if (!context.mounted) {
          return;
        }
        await openPlayer(
          context,
          dramaForSeason(
            drama,
            showSeasons ? seasons[seasonIndex] : null,
          ),
          episodeNumber: targetEpisode,
          // 分集列表已经拿到手，跳过按 drama.episodes 的未开播兜底，
          // 免得卡片上的集数是 0 时被误拦。
          assumePlayable: true,
        );
        if (mounted) {
          setState(() {
            _selectedEpisode = null;
            _seasonIndex = -1;
          });
        }
      } finally {
        if (mounted) {
          setState(() => _preparingPlayback = false);
        }
      }
    }
    // 推荐位：聚合数据就绪前用本地 mock 过渡，就绪后换真实推荐。
    // 匿名推荐是通用榜单，标题用服务端给的「更多好剧」而不是「相关推荐」；
    // 类型对齐后可以是「更多漫剧 / 更多电影」，拿不到同类型内容时为空并隐藏。
    final List<Drama> related = detail?.recommend ?? _related;
    final String recommendTitle = detail?.recommendTitle ?? '相关推荐';

    // 详情页跟随全局明暗主题：不再强制深色，配色统一走 DetailPalette。
    final DetailPalette palette = DetailPalette.of(context);
    final bool isDark = palette.isDark;
    final List<Widget> actions = _detailActions(
      palette: palette,
      title: drama.title,
      isFavorite: isFavorite,
      onToggleFavorite: () => ref
          .read(favoritesProvider.notifier)
          .toggleFavorite(snapshotFromDrama(drama)),
      size: pose == null ? 44 : _stripActionSize,
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: palette.background,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ),
        child: Scaffold(
          backgroundColor: palette.background,
          body: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Positioned(
                top: -180,
                left: -80,
                right: -80,
                height: 420,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        colors: <Color>[
                          drama.coverColors[1].withValues(alpha: 0.24),
                          drama.coverColors[1].withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              HorizontalInsetPane(
                child: SafeArea(
                bottom: false,
                child: Column(
                  children: <Widget>[
                    // 竖栏姿态下这一行的操作都在竖栏里，不再占内容高度。
                    if (pose == null) _DetailTopBar(actions: actions),
                    Expanded(
                      // 边距按扣除安全区后的宽度算，须在 HorizontalInsetPane 之下取。
                      child: Builder(
                        builder: (BuildContext context) {
                          final double horizontal = isWide
                              ? _wideMargin
                              : math.max(20, horizontalPagePadding(context));
                          return SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          horizontal,
                          pose == null ? 8 : 20,
                          horizontal,
                          22 + MediaQuery.paddingOf(context).bottom,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWide ? 1200 : double.infinity,
                            ),
                            child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            if (isWide) ...<Widget>[
                              if (detailAsync.hasError) ...<Widget>[
                                _DetailErrorRow(onRetry: _retryDetail),
                                const SizedBox(height: 12),
                              ],
                              DramaDetailDesktopBody(
                                drama: drama,
                                isFavorite: isFavorite,
                                onToggleFavorite: () => ref
                                    .read(favoritesProvider.notifier)
                                    .toggleFavorite(snapshotFromDrama(drama)),
                                episodes: episodesAsync.value,
                                isLoadingEpisodes: episodesAsync.isLoading,
                                fallbackEpisodes: showSeasons
                                    ? seasons[seasonIndex].episodeCount
                                    : drama.episodes,
                                selectedEpisode: episode,
                                // 点集号即选中并直接播放，省掉再点「立即播放」。
                                onSelectEpisode: (int ep) {
                                  setState(() => _selectedEpisode = ep);
                                  playAt(ep);
                                },
                                onDownloadEpisode: (EpisodeInfo ep) {
                                  ref
                                      .read(downloadManagerProvider)
                                      .enqueue(drama, ep);
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content:
                                            Text('已加入下载：第${ep.number}集'),
                                      ),
                                    );
                                },
                                seasons: showSeasons
                                    ? seasons
                                    : const <SeasonInfo>[],
                                selectedSeasonIndex: seasonIndex,
                                onSelectSeason: _selectSeason,
                                fold: fold,
                                isPreparingPlayback: _preparingPlayback,
                                onPlay: () => playAt(episode),
                              ),
                              const SizedBox(height: 26),
                              const SectionHeader(title: '观众剧评'),
                              const SizedBox(height: 12),
                              CommentListSection.series(
                                seriesId: episodesSeriesId,
                              ),
                            ] else ...<Widget>[
                              _DetailHead(drama: drama),
                              const SizedBox(height: 16),
                              Text(
                                drama.description,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.7,
                                  color: palette.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 18),
                              if (detailAsync.hasError) ...<Widget>[
                                _DetailErrorRow(onRetry: _retryDetail),
                                const SizedBox(height: 12),
                              ],
                              UnderlineTabs(
                                labels: const <String>['选集', '详情', '剧评'],
                                selectedIndex: _tabIndex,
                                dense: true,
                                showDivider: false,
                                onChanged: (int index) =>
                                    setState(() => _tabIndex = index),
                              ),
                              const SizedBox(height: 14),
                              if (_tabIndex == 0)
                                _EpisodeSection(
                                  drama: drama,
                                  episodes: episodesAsync.value,
                                  isLoading: episodesAsync.isLoading,
                                  selectedEpisode: episode,
                                  // 点集号即选中并直接播放，省掉再点「立即播放」。
                                  onSelect: (int episode) {
                                    setState(() => _selectedEpisode = episode);
                                    playAt(episode);
                                  },
                                  // 季切换并入选集区：一个区域里先选季、再选集。
                                  seasons: showSeasons
                                      ? seasons
                                      : const <SeasonInfo>[],
                                  selectedSeasonIndex: seasonIndex,
                                  onSelectSeason: _selectSeason,
                                  // 分集拉取失败/未返回时用当前季的集数占位，
                                  // 不能回落到整部剧的集数（各季集数不同）。
                                  fallbackEpisodes: showSeasons
                                      ? seasons[seasonIndex].episodeCount
                                      : drama.episodes,
                                  isPreparingPlayback: _preparingPlayback,
                                  onPlay: () => playAt(episode),
                                )
                              else if (_tabIndex == 1)
                                // 详情里的集数要跟当前选中的季一致，
                                // 不能一直显示整部剧的总集数。
                                _SynopsisSection(
                                  drama: dramaForSeason(
                                    drama,
                                    showSeasons ? seasons[seasonIndex] : null,
                                  ),
                                  payType: detail?.payType ?? 0,
                                )
                              else
                                CommentListSection.series(
                                  seriesId: episodesSeriesId,
                                ),
                            ],
                            if (related.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 26),
                              SectionHeader(
                                title: recommendTitle,
                                trailing: '查看更多',
                                onTrailingTap: () => openPlaceholder(
                                  context,
                                  title: recommendTitle,
                                  icon: Icons.movie_filter_outlined,
                                  message: '更多同类好剧正在整理中',
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 198,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: related.length,
                                  separatorBuilder: (BuildContext _, int _) =>
                                      const SizedBox(width: 11),
                                  itemBuilder: (BuildContext context, int index) {
                                    final Drama item = related[index];
                                    return _RelatedCard(
                                      drama: item,
                                      onTap: () =>
                                          openDramaDetail(context, item),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                          ),
                        ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              ),
              if (pose != null)
                DuoStrip(
                  pose: pose,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: actions,
                  ),
                ),
            ],
          ),
        ),
    );
  }

  /// 页面级操作，横向顶栏与 Duo 竖栏共用同一组：返回在前，其余依次排列。
  List<Widget> _detailActions({
    required DetailPalette palette,
    required String title,
    required bool isFavorite,
    required VoidCallback onToggleFavorite,
    required double size,
  }) {
    Widget button({
      required String tooltip,
      required VoidCallback onPressed,
      required IconData icon,
      required double iconSize,
      Color? color,
    }) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: iconSize, color: color ?? palette.icon),
        constraints: BoxConstraints.tightFor(width: size, height: size),
      );
    }

    return <Widget>[
      button(
        tooltip: '返回',
        onPressed: () => Navigator.of(context).maybePop(),
        icon: Icons.arrow_back_ios_new_rounded,
        iconSize: 19,
      ),
      // 图标随收藏状态切换（实心高亮 / 空心）。
      button(
        tooltip: isFavorite ? '取消收藏' : '收藏',
        onPressed: onToggleFavorite,
        icon: isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
        iconSize: 22,
        color: isFavorite ? palette.accentBright : null,
      ),
      button(
        tooltip: '分享',
        onPressed: () => DramaShare.share(context, title),
        icon: Icons.ios_share_rounded,
        iconSize: 20,
      ),
    ];
  }

  /// 聚合数据未就绪（加载中/失败）时的推荐位过渡列表。
  /// 同样按当前剧轮转，否则每部剧的加载态都露出同一组 mock 卡片。
  List<Drama> get _related {
    final List<Drama> pool = mockDramas
        .where((Drama item) => item.id != widget.drama.id)
        .toList(growable: false);
    return rotateFrom(pool, widget.drama.id).take(6).toList(growable: false);
  }
}

class _SeasonRow extends StatefulWidget {
  const _SeasonRow({
    required this.seasons,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<SeasonInfo> seasons;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  State<_SeasonRow> createState() => _SeasonRowState();
}

class _SeasonRowState extends State<_SeasonRow> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 桌面滚轮默认不作用于横向列表：把垂直滚轮增量转成横向滚动。
    return Listener(
      onPointerSignal: (PointerSignalEvent event) {
        if (event is! PointerScrollEvent || !_controller.hasClients) {
          return;
        }
        final double target = (_controller.position.pixels +
                event.scrollDelta.dy)
            .clamp(0.0, _controller.position.maxScrollExtent);
        _controller.jumpTo(target);
      },
      child: SizedBox(
      key: const Key('detail-season-row'),
      height: 34,
      child: ListView.separated(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        itemCount: widget.seasons.length,
        separatorBuilder: (BuildContext _, int _) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int index) {
          final SeasonInfo season = widget.seasons[index];
          final bool selected = index == widget.selectedIndex;
          final DetailPalette palette = DetailPalette.of(context);
          return Semantics(
            button: true,
            selected: selected,
            child: Material(
              color: selected
                  ? palette.chipSelectedBg
                  : palette.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => widget.onSelect(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    child: Text(
                      season.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.1,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected
                            ? palette.chipSelectedFg
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      ),
    );
  }
}

/// 聚合数据拉取失败时的小字提示；主体内容仍然展示，点按重试。
class _DetailErrorRow extends StatelessWidget {
  const _DetailErrorRow({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return Material(
      color: palette.surfaceMuted,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: palette.hairline, width: 0.8),
      ),
      child: InkWell(
        onTap: onRetry,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.cloud_off_rounded,
                size: 14,
                color: palette.textTertiary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '完整信息加载失败，点按重试',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 横向顶栏：返回居左，其余操作居右。
class _DetailTopBar extends StatelessWidget {
  const _DetailTopBar({required this.actions});

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
      child: Row(
        children: <Widget>[actions.first, const Spacer(), ...actions.skip(1)],
      ),
    );
  }
}

class _DetailHead extends StatelessWidget {
  const _DetailHead({required this.drama});

  final Drama drama;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 112,
          height: 150,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: palette.posterBorder,
              width: 0.8,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.posterShadow,
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: PosterArtwork(drama: drama, variant: PosterVariant.full),
          ),
        ),
        const SizedBox(width: 15),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                drama.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 22,
                  height: 1.25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                drama.tags.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.2,
                  color: palette.textTertiary,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  // 真实数据没有评分/在追数时隐藏，避免出现「0.0分 在追」。
                  if (drama.rating > 0)
                    Text(
                      '${drama.ratingLabel}分',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: palette.accent,
                      ),
                    ),
                  if (drama.viewers.isNotEmpty)
                    Text(
                      '${drama.viewers}在追',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: palette.textSecondary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                '${drama.category} · 全${drama.episodes}集 · ${drama.kind}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.2,
                  color: palette.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 选集区：季切换 chips + 集号网格 + 立即播放。
///
/// 季切换并进这里（原先在 tab 上方单独一行），用户不用「先选季、再去下面
/// 找集号」。集数多时默认只渲染前 [_initialLimit] 集，底部给「展开全部」，
/// 兼顾滚动长度与首屏渲染成本。
class _EpisodeSection extends StatefulWidget {
  const _EpisodeSection({
    required this.drama,
    required this.episodes,
    required this.isLoading,
    required this.selectedEpisode,
    required this.onSelect,
    required this.onPlay,
    required this.fallbackEpisodes,
    this.isPreparingPlayback = false,
    this.seasons = const <SeasonInfo>[],
    this.selectedSeasonIndex = 0,
    this.onSelectSeason,
  });

  /// 所属剧：长按集号下载时要用剧 id 与剧名建下载任务。
  final Drama drama;

  /// 真实分集列表；null 表示还在加载（此时用 [fallbackEpisodes] 占位）。
  final List<EpisodeInfo>? episodes;
  final bool isLoading;
  final int selectedEpisode;
  final ValueChanged<int> onSelect;
  final VoidCallback onPlay;

  /// 分集列表不可用时用于占位的集数（多季剧取当前季的集数）。
  final int fallbackEpisodes;

  /// 正在等分集加载：播放按钮禁用并改文案，避免连点与「未开播」误报。
  final bool isPreparingPlayback;

  /// 多季剧的季列表；不足两季时为空，不显示季行。
  final List<SeasonInfo> seasons;
  final int selectedSeasonIndex;
  final ValueChanged<int>? onSelectSeason;

  @override
  State<_EpisodeSection> createState() => _EpisodeSectionState();
}

class _EpisodeSectionState extends State<_EpisodeSection> {
  /// 默认只展示前 20 集；更多交给「展开全部」或播放页选集。
  static const int _initialLimit = 20;

  bool _expanded = false;

  /// 首集按钮的焦点节点。
  ///
  /// 切季之后列表是新渲染出来的子树，遥控器焦点仍留在上面那排季 chip 上，
  /// 方向键下不去（新列表首帧还没参与遍历）。这里在切季后把焦点直接交给
  /// 新列表的第一集，用户按 OK 就能接着选。
  final FocusNode _firstEpisodeFocus = FocusNode(debugLabel: 'episode.first');

  /// 「批量下载」选择模式：点集号变成勾选，底部确认按钮统一入队。
  bool _downloadSelectMode = false;
  final Set<int> _downloadSelected = <int>{};

  @override
  void dispose() {
    _firstEpisodeFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _EpisodeSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedSeasonIndex != widget.selectedSeasonIndex) {
      _expanded = false; // 换季回到折叠态，避免一进来就铺满几百个按钮
      // 换季同时清掉批量勾选：集号按季重新从 1 开始，保留会勾到新季的同号集。
      _downloadSelectMode = false;
      _downloadSelected.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _playableAt(0)) {
          _firstEpisodeFocus.requestFocus();
        }
      });
    }
  }

  /// 服务端标记 disable_play 的分集不可播；分集列表未就绪时按可播处理。
  bool _playableAt(int index) {
    final List<EpisodeInfo>? episodes = widget.episodes;
    if (episodes == null || index >= episodes.length) {
      return true;
    }
    return episodes[index].playable;
  }

  /// 长按集号：把这一集加入下载队列。
  void _downloadAt(BuildContext context, int index) {
    final List<EpisodeInfo>? episodes = widget.episodes;
    if (episodes == null || index >= episodes.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('分集信息还没有就绪，稍后再试')),
      );
      return;
    }
    final EpisodeInfo episode = episodes[index];
    if (!episode.playable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该集暂不可下载')),
      );
      return;
    }
    final DownloadManager manager =
        ProviderScope.containerOf(context).read(downloadManagerProvider);
    manager.enqueue(widget.drama, episode);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已加入下载：第${episode.number}集')));
  }

  /// 批量下载勾选的集：按集号找到 EpisodeInfo 逐个入队。
  void _downloadSelectedEpisodes(BuildContext context) {
    final List<EpisodeInfo>? episodes = widget.episodes;
    if (episodes == null) {
      return;
    }
    final DownloadManager manager =
        ProviderScope.containerOf(context).read(downloadManagerProvider);
    int queued = 0;
    for (final int number in _downloadSelected) {
      if (number - 1 >= episodes.length) {
        continue;
      }
      final EpisodeInfo episode = episodes[number - 1];
      if (!episode.playable) {
        continue;
      }
      manager.enqueue(widget.drama, episode);
      queued++;
    }
    setState(() {
      _downloadSelectMode = false;
      _downloadSelected.clear();
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已加入下载 $queued 集')));
  }

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    final int total = widget.episodes?.length ?? widget.fallbackEpisodes;
    final int visible =
        _expanded || total <= _initialLimit ? total : _initialLimit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (widget.seasons.length > 1) ...<Widget>[
          // 多季剧用户常不知道季可切换，给一行小字提示。
          Text(
            '这部剧有多个季，点击下方季名即可切换',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          _SeasonRow(
            seasons: widget.seasons,
            selectedIndex: widget.selectedSeasonIndex,
            onSelect: (int index) => widget.onSelectSeason?.call(index),
          ),
          const SizedBox(height: 12),
        ],
        if (total <= 0)
          Text(
            '该季暂未开播',
            style: TextStyle(
              fontSize: 12.5,
              color: palette.textSecondary,
            ),
          )
        else ...<Widget>[
          Row(
            children: <Widget>[
              const Spacer(),
              TextButton.icon(
                onPressed: () => setState(() {
                  _downloadSelectMode = !_downloadSelectMode;
                  _downloadSelected.clear();
                }),
                icon: Icon(
                  _downloadSelectMode
                      ? Icons.close_rounded
                      : Icons.download_rounded,
                  size: 16,
                ),
                label: Text(
                  _downloadSelectMode ? '取消' : '批量下载',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          if (_downloadSelectMode)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '点选要缓存的集（长按单集也可直接下载）',
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textTertiary,
                ),
              ),
            ),
          // 列数随可用宽度自适应，格子均摊余量，避免固定 44 宽时
          // 差几 dp 就少一整列、右侧堆出大块空档（issue #95）。
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              const double gap = 8;
              const double minChipWidth = 44;
              final double maxW = constraints.maxWidth;
              final int columns =
                  ((maxW + gap) / (minChipWidth + gap)).floor().clamp(4, 12);
              final double chipWidth =
                  (maxW - (columns - 1) * gap) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: 8,
                children: <Widget>[
                  for (int index = 0; index < visible; index++)
                    _EpisodeChip(
                      width: chipWidth,
                      number: index + 1,
                  selected: _downloadSelectMode
                      ? _downloadSelected.contains(index + 1)
                      : index + 1 == widget.selectedEpisode,
                  enabled: _playableAt(index),
                  focusNode: index == 0 ? _firstEpisodeFocus : null,
                  onLongPress: () => _downloadAt(context, index),
                  onTap: () {
                    if (_downloadSelectMode) {
                      setState(() {
                        if (!_downloadSelected.add(index + 1)) {
                          _downloadSelected.remove(index + 1);
                        }
                      });
                      return;
                    }
                    if (!_playableAt(index)) {
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(content: Text('该集暂不可播放')),
                        );
                      return;
                    }
                    widget.onSelect(index + 1);
                  },
                    ),
                ],
              );
            },
          ),
          if (_downloadSelectMode && _downloadSelected.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            AppPillButton(
              label: '下载选中的 ${_downloadSelected.length} 集',
              icon: Icons.download_rounded,
              onPressed: () => _downloadSelectedEpisodes(context),
              expand: true,
              height: 46,
              radius: 12,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              horizontalPadding: 20,
            ),
          ],
        ],
        if (total > visible) ...<Widget>[
          const SizedBox(height: 10),
          Center(
            child: TextButton(
              onPressed: () => setState(() => _expanded = true),
              child: Text('展开全部 $total 集', style: const TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
        const SizedBox(height: 16),
        AppPillButton(
          label: widget.isPreparingPlayback ? '正在准备播放…' : '立即播放',
          icon: widget.isPreparingPlayback ? null : Icons.play_arrow_rounded,
          onPressed: widget.isPreparingPlayback ? null : widget.onPlay,
          expand: true,
          height: 52,
          radius: 14,
          fontSize: 15.5,
          fontWeight: FontWeight.w700,
          horizontalPadding: 20,
        ),
      ],
    );
  }
}

/// 单个集号按钮：选中态浅底深字，与季 chip 保持同一套视觉。
class _EpisodeChip extends StatelessWidget {
  const _EpisodeChip({
    required this.number,
    required this.selected,
    required this.onTap,
    this.width = 44,
    this.enabled = true,
    this.focusNode,
    this.onLongPress,
  });

  /// 仅首集传入：切季后用来把遥控器焦点接进新列表。
  final FocusNode? focusNode;

  /// 格子宽度：由外层 LayoutBuilder 均摊可用宽度得出。
  final double width;

  final int number;
  final bool selected;
  final VoidCallback onTap;

  /// 长按触发下载该集；为空时不响应长按。
  final VoidCallback? onLongPress;

  /// false 表示服务端禁止播放该集，置灰但仍可点（点了给提示）。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    final Color background = !enabled
        ? palette.surfaceMuted.withValues(alpha: 0.5)
        : selected
        ? palette.chipSelectedBg
        : palette.surfaceMuted;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        focusNode: focusNode,
        onLongPress: onLongPress,
        child: SizedBox(
          width: width,
          height: 44,
          child: Center(
            child: Text(
              '$number',
              style: TextStyle(
                fontSize: 14,
                height: 1.1,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: !enabled
                    ? palette.textDisabled
                    : selected
                    ? palette.chipSelectedFg
                    : palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SynopsisSection extends StatelessWidget {
  const _SynopsisSection({required this.drama, this.payType = 0});

  final Drama drama;

  /// 付费墙类型（0 免费 / 1 会员 / 2 单集购买），只作提示不阻断。
  final int payType;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    final List<(String, String)> rows = <(String, String)>[
      ('分类', drama.category),
      ('类型', drama.kind),
      ('集数', '全${drama.episodes}集'),
      ('评分', '${drama.ratingLabel}分'),
      ('状态', '全集已上线'),
      if (payType == 1) ('观看', '会员专享'),
      if (payType == 2) ('观看', '单集购买'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final (String label, String value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 62,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.2,
                      color: palette.textTertiary,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.2,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final String tag in <String>[
              drama.category,
              ...drama.tags,
              drama.kind,
            ])
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: palette.hairline,
                    width: 0.8,
                  ),
                ),
                child: Text(
                  tag,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    color: palette.textSecondary,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Icon(
              Icons.update_rounded,
              size: 14,
              color: palette.textTertiary,
            ),
            const SizedBox(width: 5),
            Text(
              '全集已上线 · 支持 1080P 与倍速',
              style: TextStyle(
                fontSize: 11,
                height: 1.2,
                color: palette.textTertiary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _RelatedCard extends StatelessWidget {
  const _RelatedCard({required this.drama, required this.onTap});

  final Drama drama;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DetailPalette palette = DetailPalette.of(context);
    return SizedBox(
      width: 108,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              height: 142,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: PosterArtwork(drama: drama),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              drama.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
