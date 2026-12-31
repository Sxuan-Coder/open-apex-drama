import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:openhongguo/openhongguo.dart';

import '../../models/catalog.dart';
import '../../models/comment.dart';
import '../../models/danmaku_cue.dart';
import '../../models/drama.dart';
import '../../models/playback.dart';
import '../../models/search_results.dart';
import '../../models/series_detail.dart';
import '../../services/net_diagnostics.dart';
import '../../services/runtime_config.dart';
import '../mappers.dart';
import '../rank_mapper.dart';
import '../recommend_rotation.dart';
import '../remote/openhongguo_service.dart';
import 'repositories.dart';

/// 两个仓库共用的 SDK 调用包装：拿客户端、执行、失败时翻译并记诊断日志。
///
/// 取址的结果要回报给签名服务的熔断器：成功说明签名服务恢复了（清零冷却），
/// 被服务端拒绝说明内置签名这条路也不通（缩短冷却，尽早回头探测）。
Future<T> _guardSdk<T>(
  OpenhongguoService service,
  NetOp op,
  Future<T> Function(OpenhongguoClient client) run,
) async {
  final Stopwatch stopwatch = Stopwatch()..start();
  try {
    final OpenhongguoClient client = await service.client();
    final T result = await run(client);
    if (op == NetOp.resolve) {
      OpenhongguoService.noteResolveSucceeded(client);
    }
    return result;
  } catch (error) {
    final ApiException translated =
        OpenhongguoService.translate(error, elapsed: stopwatch.elapsed);
    if (op == NetOp.resolve && translated.code == 'ANONYMOUS_LIMITED') {
      OpenhongguoService.noteResolveRejected();
    }
    recordNetError(op: op, error: translated);
    throw translated;
  }
}

/// 基于水果端 SDK 的实现。
class SdkCatalogRepository implements CatalogRepository {
  SdkCatalogRepository({
    OpenhongguoService? service,
    DateTime Function()? now,
    Set<String> Function()? watchedSeriesIds,
  })  : _service = service ?? OpenhongguoService.instance,
        _now = now ?? DateTime.now,
        _watchedSource = watchedSeriesIds;

  final OpenhongguoService _service;

  /// 季数探测冷却用的时间源；可注入便于测试。
  final DateTime Function() _now;

  /// 观看历史里的剧 id；推荐区据此把看过的排到后面。
  /// 数据层不直接依赖 Riverpod，由 provider 注入读取方式。
  final Set<String> Function()? _watchedSource;

  Set<String> get _watched => _watchedSource?.call() ?? const <String>{};

  /// [op] 用于诊断日志：SDK 请求失败时记下操作类别与错误码。
  Future<T> _guard<T>(
    NetOp op,
    Future<T> Function(OpenhongguoClient client) run,
  ) async {
    return _guardSdk<T>(_service, op, run);
  }

  @override
  Future<DramaPage> discoverFeed(String channelLabel, {String cursor = ''}) {
    final String? channel = kDiscoverChannels[channelLabel];
    if (channel == null) {
      throw UnsupportedError('频道「$channelLabel」暂未接入 SDK');
    }
    return _guard<DramaPage>(NetOp.discover, (OpenhongguoClient client) async {
      final PagedResult<SeriesSummary> page = await client.discover(
        DiscoverOptions(
          channel: channel,
          cursor: cursor.isEmpty ? null : cursor,
        ),
      );
      debugPrint(
        '[discover:$channelLabel${cursor.isEmpty ? '' : ':cursor'}] '
        '${page.items.length} 部: '
        '${page.items.take(5).map((SeriesSummary s) => s.title).join(' / ')}',
      );
      return DramaPage(
        items: <Drama>[
          for (final SeriesSummary item in page.items)
            dramaFromSummary(item, kind: channelLabel),
        ],
        cursor: page.cursor,
        hasMore: page.hasMore && page.cursor.isNotEmpty,
      );
    });
  }



  @override
  Future<SearchPage> searchPage(
    String query, {
    String cursor = '',
    int pageSize = 20,
  }) {
    return _guard<SearchPage>(NetOp.search, (OpenhongguoClient client) async {
      final PagedResult<SeriesSummary> page = await client.search(
        query,
        SearchOptions(
          cursor: cursor.isEmpty ? null : cursor,
          pageSize: pageSize,
        ),
      );
      // 官方搜索页会混入帖子 / UGC 视频（episodeCount 为 0），它们不是剧集，
      // 点开详情会返回 101000 content_gone。搜索结果只保留有集数的条目。
      final List<SeriesSummary> dramas = <SeriesSummary>[
        for (final SeriesSummary item in page.items)
          if (item.episodeCount > 0) item,
      ];
      final Map<String, SeriesDetail> details = await _searchDetails(
        client,
        dramas,
      );
      await _primeSeasonCounts(client, dramas, details, query);
      return SearchPage(
        items: <Drama>[
          for (final SeriesSummary item in dramas)
            dramaFromSummary(
              item,
              // 搜索摘要不带类型；批量详情里有 content_type，
              // 电影 / 漫剧在结果页就能标对，不用等点进详情。
              kind: kindForContentType(
                details[item.id]?.series?.contentType.value ?? 0,
              ),
              coverUrl: details[item.id]?.series?.coverUrl,
              seasonCount: _seasonCountFor(item.id, details[item.id]),
              isMultiSeason:
                  details[item.id]?.series?.isMultiSeason ?? false,
            ),
        ],
        cursor: page.cursor,
        hasMore: page.hasMore && page.cursor.isNotEmpty,
      );
    });
  }

  /// 季数按合集 id 缓存：同合集的不同季、重复搜索都只查一次。
  /// 单季（0）同样写入，否则每次搜索都会对它重新探测。
  final Map<String, int> _seasonCountCache = <String, int>{};

  /// 探测失败的合集与失败时间；冷却期内不再重试，过期后允许再探一次。
  final Map<String, DateTime> _seasonProbeFailedAt = <String, DateTime>{};
  static const Duration _seasonProbeRetryAfter = Duration(minutes: 10);

  /// 单页最多补几部剧的季数。seasons() 内部不止一次请求，而匿名设备的
  /// 目录额度有限，不能对每个结果都查。
  static const int _seasonCountProbeLimit = 3;

  /// 搜索接口不返回封面和多季标记（SDK 的 ParseSearch 只映射
  /// id/标题/简介/集数），直接渲染会整屏渐变色块、也看不出是否多季。
  /// 这里用一次 getSeriesBatch 批量补齐；失败时保持无封面，不影响结果本身。
  static Future<Map<String, SeriesDetail>> _searchDetails(
    OpenhongguoClient client,
    List<SeriesSummary> items,
  ) async {
    final List<String> ids = <String>[
      for (final SeriesSummary item in items)
        if (item.id.isNotEmpty) item.id,
    ];
    if (ids.isEmpty) {
      return const <String, SeriesDetail>{};
    }
    try {
      final List<SeriesDetail> details = await client.getSeriesBatch(ids);
      return <String, SeriesDetail>{
        for (final SeriesDetail detail in details)
          if (detail.series != null && detail.series!.id.isNotEmpty)
            detail.series!.id: detail,
      };
    } catch (_) {
      return const <String, SeriesDetail>{};
    }
  }

  /// 给「标题直接命中且确为多季」的结果补总季数，供卡片显示「共 N 季」。
  /// 只探测前几部：同名的不同制作版本都会各自给出季数。
  Future<void> _primeSeasonCounts(
    OpenhongguoClient client,
    List<SeriesSummary> items,
    Map<String, SeriesDetail> details,
    String query,
  ) async {
    final List<String> candidates = <String>[
      for (final SeriesSummary item in items)
        if (titleMatchesQuery(item.title, query) &&
            (details[item.id]?.series?.isMultiSeason ?? false) &&
            _needsSeasonProbe(item.id, details[item.id]))
          item.id,
    ].take(_seasonCountProbeLimit).toList();
    await Future.wait<void>(<Future<void>>[
      for (final String id in candidates) _probeSeasonCount(client, id, details[id]),
    ]);
  }

  bool _needsSeasonProbe(String seriesId, SeriesDetail? detail) {
    final String key = _seasonKey(seriesId, detail);
    if (_seasonCountCache.containsKey(key)) {
      return false;
    }
    final DateTime? failedAt = _seasonProbeFailedAt[key];
    if (failedAt == null) {
      return true;
    }
    if (_now().difference(failedAt) < _seasonProbeRetryAfter) {
      return false;
    }
    _seasonProbeFailedAt.remove(key);
    return true;
  }

  Future<void> _probeSeasonCount(
    OpenhongguoClient client,
    String seriesId,
    SeriesDetail? detail,
  ) async {
    try {
      final Album album = await client.seasons(seriesId);
      final int count = album.seasonCount > 0
          ? album.seasonCount
          : album.seasons.length;
      final String key = _seasonKey(seriesId, detail);
      if (count > 0) {
        _seasonCountCache[key] = count;
      } else {
        // 查到了但一季都没有：多半是服务端抖动，按失败处理（冷却后再探），
        // 否则 0 被永久记住，卡片再也不显示季数。
        _seasonProbeFailedAt[key] = _now();
      }
    } catch (_) {
      // 季接口失败不影响搜索结果本身，卡片不显示季数即可；
      // 只记下失败时间，冷却期内不重复探测。
      _seasonProbeFailedAt[_seasonKey(seriesId, detail)] = _now();
    }
  }

  String _seasonKey(String seriesId, SeriesDetail? detail) {
    final String albumId = detail?.series?.relatedAlbumId ?? '';
    return albumId.isEmpty ? seriesId : albumId;
  }

  int _seasonCountFor(String seriesId, SeriesDetail? detail) =>
      _seasonCountCache[_seasonKey(seriesId, detail)] ?? 0;

  @override
  Future<List<String>> suggest(String prefix) {
    return _guard<List<String>>(NetOp.suggest, (OpenhongguoClient client) async {
      final List<Suggestion> items = await client.suggest(prefix);
      return <String>[
        for (final Suggestion s in items) s.text.isEmpty ? s.keyword : s.text,
      ];
    });
  }

  @override
  Future<SearchHome> searchHome() {
    return _guard<SearchHome>(NetOp.searchHome, (OpenhongguoClient client) async {
      final HotSearch hot = await client.hotSearch();
      return SearchHome(
        guesses: <SearchCandidate>[
          for (final HotItem item in hot.guesses)
            SearchCandidate(
              text: item.title,
              seriesId: item.seriesId,
              coverUrl: item.coverUrl,
              episodeCount: item.episodeCount,
            ),
        ],
        hotBoard: <SearchCandidate>[
          if (hot.boards.isNotEmpty)
            for (final HotItem item in hot.boards.first.items)
              SearchCandidate(
                text: item.title,
                seriesId: item.seriesId,
                coverUrl: item.coverUrl,
                episodeCount: item.episodeCount,
                score: item.searchScore,
              ),
        ],
      );
    });
  }

  @override
  Future<List<Drama>> categorySeries(String categoryId) {
    return _guard<List<Drama>>(NetOp.category,
        (OpenhongguoClient client) async {
      final CategoryPage page = await client.categoryLanding(categoryId);
      return <Drama>[
        for (final SeriesSummary item in page.items) dramaFromSummary(item),
      ];
    });
  }

  @override
  Future<DramaPage> filter({
    Map<String, List<String>>? selections,
    String cursor = '',
  }) {
    return _guard<DramaPage>(NetOp.filter, (OpenhongguoClient client) async {
      final ShortFilterPage page;
      try {
        page = await client.shortFilter(
          ShortFilterQuery(
            selections: selections,
            cursor: cursor.isEmpty ? null : cursor,
          ),
        );
      } on Object catch (error) {
        final ApiException translated = OpenhongguoService.translate(error);
        // SDK 把「首屏 0 条」也报成 CONTENT_UNAVAILABLE；筛选没有命中是
        // 正常结果（拼错 scene 的旧 id 时也会走到这里），落成空页交给界面
        // 显示空态，不能当网络故障让用户反复重试。
        if (translated.code == 'CONTENT_UNAVAILABLE') {
          recordEmptyPage(NetOp.filter);
          return const DramaPage(items: <Drama>[]);
        }
        rethrow;
      }
      return DramaPage(
        items: <Drama>[
          for (final SeriesSummary item in page.items) dramaFromSummary(item),
        ],
        cursor: page.cursor,
        hasMore: page.hasMore && page.cursor.isNotEmpty,
      );
    });
  }

  @override
  Future<List<FilterGroupData>> filterPanel({String genre = ''}) {
    return _guard<List<FilterGroupData>>(NetOp.filterPanel,
        (OpenhongguoClient client) async {
      // 面板随 scene 不同：default / comic_series / ai_series 的主题、
      // 设定 id 各成一套，不能共用一份面板。
      final List<FilterRow> rows = await client.shortFilterPanel(genre);
      return <FilterGroupData>[
        for (final FilterRow row in rows)
          FilterGroupData(
            key: row.key,
            name: row.name,
            options: <(String, String)>[
              for (final FilterOption option in row.options)
                (option.name, option.value),
            ],
          ),
      ];
    });
  }

  /// 详情聚合缓存：同一部剧反复进入时直接复用，避免重复消耗匿名目录额度，
  /// 也避免推荐位每次刷新出不同内容。过期后重新拉取，失败时退回旧数据。
  static const Duration _detailCacheTtl = Duration(minutes: 10);
  static const int _detailCacheLimit = 40;

  /// 推荐候选池最多翻的页数：一页约十条，三页足够让不同剧切出不同窗口，
  /// 又不至于一次把匿名目录额度吃光；结果按类型缓存十分钟。
  static const int _recommendPoolPages = 3;

  /// 推荐位一次展示的条数（横向列表，约一屏四张）。
  static const int _recommendCount = 10;
  final Map<String, _CachedDetail> _detailCache = <String, _CachedDetail>{};

  /// 进行中的详情请求：同一部剧的并发调用复用同一个 Future，
  /// 不各自消耗一次目录额度。
  final Map<String, Future<SeriesDetailData>> _detailInFlight =
      <String, Future<SeriesDetailData>>{};
  final Map<String, _CachedFeed> _kindFeedCache = <String, _CachedFeed>{};

  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) {
    final _CachedDetail? cached = _detailCache[seriesId];
    if (cached != null && cached.isFresh) {
      return Future<SeriesDetailData>.value(cached.data);
    }
    return _detailInFlight[seriesId] ??= _dedupe(
      _detailInFlight,
      seriesId,
      () => _fetchDetail(seriesId),
    );
  }

  Future<SeriesDetailData> _fetchDetail(String seriesId) async {
    final _CachedDetail? cached = _detailCache[seriesId];
    try {
      final SeriesDetailData data = await _guard<SeriesDetailData>(NetOp.detail,
          (OpenhongguoClient client) async {
        // 先取详情确定类型；推荐、多季、同类型频道随后并行发出，
        // 不再等三个请求全部结束才补推荐。
        final Series series = await client.getSeries(seriesId);
        final String kind = kindForContentType(series.contentType.value);
        final Future<Recommend> recommendFuture = client.seriesRecommend(
          seriesId,
        );
        final Future<Album> albumFuture = client
            .seasons(seriesId)
            .catchError((Object _) => Album());
        final Future<List<Drama>> poolFuture = _recommendPool(client, kind);
        final Recommend recommend = await recommendFuture;
        final Album album = await albumFuture;
        final List<Drama> pool = await poolFuture;
        final _Recommendation recommendation = _recommendationFor(
          series: series,
          recommend: recommend,
          kind: kind,
          pool: pool,
          watched: _watched,
        );
        debugPrint(
          '[recommend:$seriesId] kind=$kind pool=${pool.length} '
          'title=${recommendation.title} n=${recommendation.items.length} '
          '${recommendation.items.take(3).map((Drama d) => d.title).join(' / ')}',
        );
        return SeriesDetailData(
          drama: dramaFromSeries(series, kind: kind),
          seasons: <SeasonInfo>[
            for (final Season season in album.seasons)
              SeasonInfo(
                seriesId: season.seriesId,
                title: season.title,
                index: season.index,
                episodeCount: season.episodeCount,
              ),
          ],
          recommend: recommendation.items,
          recommendTitle: recommendation.title,
          isMultiSeason: series.isMultiSeason,
          relatedAlbumId: series.relatedAlbumId,
          payType: series.payType.value,
        );
      });
      _rememberDetail(seriesId, data);
      return data;
    } catch (_) {
      if (cached != null) {
        return cached.data;
      }
      rethrow;
    }
  }

  void _rememberDetail(String seriesId, SeriesDetailData data) {
    _detailCache[seriesId] = _CachedDetail(data);
    if (_detailCache.length <= _detailCacheLimit) {
      return;
    }
    // 超出上限时淘汰最旧的一条，避免长会话无限增长。
    String? oldestKey;
    DateTime? oldestAt;
    for (final MapEntry<String, _CachedDetail> entry in _detailCache.entries) {
      if (oldestAt == null || entry.value.at.isBefore(oldestAt)) {
        oldestAt = entry.value.at;
        oldestKey = entry.key;
      }
    }
    if (oldestKey != null) {
      _detailCache.remove(oldestKey);
    }
  }

  /// 推荐候选池：同类型频道翻若干页的结果。
  /// 池子越大，不同剧轮转出来的差异越明显；按类型缓存摊薄多页请求的额度开销。
  Future<List<Drama>> _recommendPool(OpenhongguoClient client, String kind) async {
    // 频道名要走映射表：短剧对应「真人剧」频道，直接传中文类型名服务端不认。
    final String? channel = kDiscoverChannels[kind];
    if (channel == null) {
      return const <Drama>[];
    }
    final _CachedFeed? cached = _kindFeedCache[kind];
    if (cached != null && cached.isFresh) {
      return cached.items;
    }
    final List<Drama> pool = <Drama>[];
    String cursor = '';
    for (int page = 0; page < _recommendPoolPages; page++) {
      try {
        final PagedResult<SeriesSummary> result = await client.discover(
          DiscoverOptions(
            channel: channel,
            cursor: cursor.isEmpty ? null : cursor,
          ),
        );
        for (final SeriesSummary item in result.items) {
          if (item.id.isEmpty || item.episodeCount <= 0) {
            continue;
          }
          pool.add(dramaFromSummary(item, kind: kind));
        }
        if (!result.hasMore || result.cursor.isEmpty) {
          break;
        }
        cursor = result.cursor;
      } catch (_) {
        // 翻页失败就用手上已有的部分，不回退整块推荐。
        break;
      }
    }
    if (pool.isEmpty) {
      return cached?.items ?? const <Drama>[];
    }
    _kindFeedCache[kind] = _CachedFeed(pool);
    return pool;
  }

  /// 统一处理详情页推荐：匿名接口固定回通用的「更多好剧」（与当前剧无关、
  /// 且恒为真人剧），这里把通用榜单（仅短剧可信）与频道池合并后轮转，
  /// 让不同剧拿到不同的一组，同题材优先并排除看过的。
  static _Recommendation _recommendationFor({
    required Series series,
    required Recommend recommend,
    required String kind,
    required List<Drama> pool,
    required Set<String> watched,
  }) {
    final String cellTitle = recommend.cellTitle.trim();
    final List<Drama> generic = <Drama>[
      for (final SeriesSummary item in recommend.items)
        if (item.id.isNotEmpty && item.id != series.id)
          dramaFromSummary(item),
    ];
    if (cellTitle != '更多好剧') {
      return _Recommendation(
        title: cellTitle.isEmpty ? '相关推荐' : cellTitle,
        items: generic,
      );
    }
    // 非短剧类型不信通用榜单（那是全真人剧），只用同类型频道池，
    // 拿不到就隐藏推荐区，避免漫剧下面挂一排真人剧。
    final List<Drama> source = kind == '短剧'
        ? <Drama>[...generic, ...pool]
        : pool;
    final List<Drama> candidates = <Drama>[];
    final Set<String> seen = <String>{};
    for (final Drama item in source) {
      if (item.id == series.id || !seen.add(item.id)) {
        continue;
      }
      candidates.add(item);
    }
    if (candidates.isEmpty) {
      return kind == '短剧'
          ? _Recommendation(title: cellTitle, items: generic)
          : const _Recommendation(title: '', items: <Drama>[]);
    }
    return _Recommendation(
      title: kind == '短剧' ? cellTitle : '更多$kind',
      items: _rotationSlice(
        candidates,
        seed: series.id,
        category: series.category,
        watched: watched,
      ),
    );
  }

  /// 以当前剧 id 的稳定哈希为起点做环形切片：不同剧看到不同的窗口，
  /// 同一部剧结果稳定（详情缓存期内不会跳动）。
  static List<Drama> _rotationSlice(
    List<Drama> pool, {
    required String seed,
    required String category,
    required Set<String> watched,
  }) {
    final List<Drama> ordered = rotateFrom(pool, seed);
    final List<Drama> fresh = <Drama>[
      for (final Drama item in ordered)
        if (!watched.contains(item.id)) item,
    ];
    // 排除看过后不足一屏，就把看过的按同样顺序补在末尾，避免推荐位变短。
    final List<Drama> picked = <Drama>[
      ...fresh,
      if (fresh.length < _recommendCount)
        for (final Drama item in ordered)
          if (watched.contains(item.id)) item,
    ].take(_recommendCount).toList(growable: false);
    final String target = category.trim();
    if (target.isEmpty) {
      return picked;
    }
    return <Drama>[
      for (final Drama item in picked)
        if (item.category == target) item,
      for (final Drama item in picked)
        if (item.category != target) item,
    ];
  }

  @override
  Future<List<Drama>> newReleases({String? date}) {
    return _guard<List<Drama>>(NetOp.newReleases,
        (OpenhongguoClient client) async {
      final NewReleasePage page = await client.newReleases(
        NewReleaseQuery(date: date),
      );
      return <Drama>[
        for (final NewRelease item in page.items)
          Drama(
            id: item.seriesId,
            title: item.title,
            kind: '短剧',
            category:
                item.categories.isNotEmpty ? item.categories.first : '短剧',
            tags: item.categories,
            episodes: item.episodeCount,
            rating: 0,
            viewers: '',
            description: item.description,
            coverColors: paletteFor(item.seriesId + item.title),
            coverUrl: item.coverUrl,
            episodeTitles: const <String>[],
            badge: publishBadge(item.publishAt),
          ),
      ];
    });
  }
}

/// 榜单：短剧榜（contents/boards 提供 Tab，items 提供条目）。
class SdkRankRepository implements RankRepository {
  SdkRankRepository({OpenhongguoService? service})
      : _service = service ?? OpenhongguoService.instance;

  final OpenhongguoService _service;

  @override
  Future<RankPage> rankPage({String? contentId, String? boardId}) async {
    try {
      final OpenhongguoClient client = await _service.client();
      final ShortRanking ranking = await client.shortRank(
        ShortRankQuery(content: contentId, board: boardId),
      );
      // 两级目录与演员行的映射在 data/rank_mapper.dart，便于脱离网络单测。
      return rankPageFromRanking(ranking);
    } catch (error) {
      throw OpenhongguoService.translate(error);
    }
  }
}

/// 播放解析：按分集缓存结果（匿名设备额度有限，绝不重复解析）。
///
/// 缓存只在两种情况下让路：服务端给了 [PlaybackBundle.expiresAt] 且已到期，
/// 或调用方开流失败后显式调用 [invalidate]。未给出失效时间的地址按长期有效处理。
class SdkPlaybackRepository implements PlaybackRepository {
  SdkPlaybackRepository({
    OpenhongguoService? service,
    DateTime Function()? now,
    List<Duration>? resolveBackoff,
    DeviceRotation? rotation,
    PlaybackChannel Function()? playbackChannel,
  })  : _service = service ?? OpenhongguoService.instance,
        _now = now ?? DateTime.now,
        _backoff = resolveBackoff ?? _resolveBackoff,
        // 取址通道由 runtime.json 远程控制，见 [RuntimeConfig]。
        _playbackChannel = playbackChannel ??
            (() => RuntimeConfig.playbackChannel.value),
        // 注入自定义 service 的测试请一并注入 rotation：默认那个绑在真实单例上。
        _rotation = rotation ?? OpenhongguoService.rotation();

  final OpenhongguoService _service;
  final DateTime Function() _now;
  final List<Duration> _backoff;
  final DeviceRotation _rotation;
  final PlaybackChannel Function() _playbackChannel;
  final Map<String, PlaybackBundle> _cache = <String, PlaybackBundle>{};

  /// 缓存条目上限：长时间追剧不会无限增长，超了淘汰最早写入的那条。
  static const int _cacheLimit = 128;

  /// 按集的作废计数：[invalidate] 某一集时该集自增，用来识别「作废之前就开始」
  /// 的解析结果。只记被作废过的集，所以不会随解析次数增长。
  final Map<String, int> _cacheEpoch = <String, int>{};

  /// 进行中的解析：并发请求同一集只发一次。
  final Map<String, Future<PlaybackBundle>> _inFlight =
      <String, Future<PlaybackBundle>>{};

  /// 进行中的前台恢复：与 [_inFlight] 分开，避免和后台预加载抢同一份结果。
  final Map<String, Future<PlaybackBundle>> _foreground =
      <String, Future<PlaybackBundle>>{};

  /// 到期前多久就视为过期：开流本身要花时间，卡着到期点取出的地址拉不动。
  static const Duration _expiryMargin = Duration(seconds: 30);

  /// 分集列表缓存：播放器每次切集 / 重试启动都会重新取一遍列表，而
  /// listEpisodes 是分页接口（百集剧要翻多页）。列表几乎不变，按剧缓存一段时间；
  /// 过期后刷新失败时退回旧列表，不影响切集。
  static const Duration _episodesCacheTtl = Duration(minutes: 10);
  static const int _episodesCacheLimit = 20;
  final Map<String, _CachedEpisodes> _episodesCache =
      <String, _CachedEpisodes>{};
  final Map<String, Future<List<EpisodeInfo>>> _episodesInFlight =
      <String, Future<List<EpisodeInfo>>>{};

  /// [op] 用于诊断日志：SDK 请求失败时记下操作类别与错误码。
  Future<T> _guard<T>(
    NetOp op,
    Future<T> Function(OpenhongguoClient client) run,
  ) async {
    return _guardSdk<T>(_service, op, run);
  }

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) {
    final _CachedEpisodes? cached = _episodesCache[seriesId];
    if (cached != null && cached.isFresh) {
      return Future<List<EpisodeInfo>>.value(cached.items);
    }
    return _dedupe(_episodesInFlight, seriesId, () async {
      try {
        final List<EpisodeInfo> items = await _fetchEpisodes(seriesId);
        // 服务端偶发返回空列表；本地有旧列表时沿用旧列表，不把空结果交出去。
        if (items.isEmpty && cached != null) {
          return _keepStale(cached);
        }
        if (items.isNotEmpty) {
          _rememberEpisodes(seriesId, items);
        }
        return items;
      } catch (error) {
        _logResolve('episodes fail series=$seriesId error=$error');
        if (cached != null) {
          return _keepStale(cached);
        }
        rethrow;
      }
    });
  }

  /// 沿用旧列表时顺延它的有效期：网络持续异常时不必每次切集都重试一遍。
  List<EpisodeInfo> _keepStale(_CachedEpisodes cached) {
    cached.at = _now();
    return cached.items;
  }

  void _rememberEpisodes(String seriesId, List<EpisodeInfo> items) {
    if (_episodesCache.length >= _episodesCacheLimit) {
      _episodesCache.remove(
        _episodesCache.keys.reduce(
          (String a, String b) =>
              _episodesCache[a]!.at.isBefore(_episodesCache[b]!.at) ? a : b,
        ),
      );
    }
    _episodesCache[seriesId] = _CachedEpisodes(items, _now);
  }

  Future<List<EpisodeInfo>> _fetchEpisodes(String seriesId) {
    return _guard<List<EpisodeInfo>>(NetOp.episodes,
        (OpenhongguoClient client) async {
        // listEpisodes 是分页接口（默认一页 20 条），必须按 cursor 翻页
        // 拉全，否则百集剧只显示首页 20 集。上限防御：单剧最多 50 页。
        final List<EpisodeInfo> all = <EpisodeInfo>[];
        String? cursor;
        for (int page = 0; page < 50; page++) {
          final PagedResult<Episode> result = await client.listEpisodes(
            seriesId,
            EpisodeOptions(cursor: cursor, pageSize: 100),
          );
          all.addAll(<EpisodeInfo>[
            for (final Episode e in result.items) episodeInfoFrom(e),
          ]);
          if (!result.hasMore || result.cursor.isEmpty) {
            break;
          }
          cursor = result.cursor;
        }
        return all;
    });
  }

  /// 解析重试退避：服务端播放接口会间歇性返回空结果或 5xx（实测成片出现，
  /// 几十秒后自愈），而 SDK 把空结果当成设备失效、每次都要换 2 台设备。
  /// App 侧先原地重试几次，能覆盖掉大部分抖动，避免直接给用户报错。
  static const List<Duration> _resolveBackoff = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 6),
  ];

  /// 这些错误码属于「服务端一时取不到」，值得重试；其余（内容下架、
  /// 需要登录等）重试也不会变好。SIGNER_UNAVAILABLE 多为客户端到签名
  /// 服务的瞬时网络抖动（服务端正常），1 秒后重试往往就成功。
  static bool _retryableResolve(String code) {
    switch (code) {
      case 'ANONYMOUS_LIMITED':
      case 'DEVICE_REJECTED':
      case 'TRANSPORT':
      case 'RATE_LIMITED':
      case 'SIGNER_UNAVAILABLE':
        return true;
      default:
        return false;
    }
  }

  /// 已缓存的地址是否还能用。expiresAt 为 0 表示服务端没给失效时间，
  /// 此时只能继续复用（重新解析要消耗额度），交给开流失败后的
  /// [invalidate] 兜底。
  bool _isUsable(PlaybackBundle bundle) {
    if (bundle.expiresAt <= 0) {
      return true;
    }
    final int nowSeconds = _now().millisecondsSinceEpoch ~/ 1000;
    return bundle.expiresAt - nowSeconds > _expiryMargin.inSeconds;
  }

  @override
  void invalidate(String episodeId) {
    _cacheEpoch[episodeId] = (_cacheEpoch[episodeId] ?? 0) + 1;
    _cache.remove(episodeId);
    // 该集若还在解析中，让后续请求另起一次；旧请求完成时因计数已变不会回写缓存。
    _inFlight.remove(episodeId);
    _foreground.remove(episodeId);
  }

  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    final PlaybackBundle? cached = _cache[episodeId];
    if (cached != null) {
      if (_isUsable(cached)) {
        return Future<PlaybackBundle>.value(cached);
      }
      _logResolve('expired episode=$episodeId expiresAt=${cached.expiresAt}');
      _cache.remove(episodeId);
    }
    final int epoch = _cacheEpoch[episodeId] ?? 0;
    return _dedupe(
      _inFlight,
      episodeId,
      () => _resolveWithRetry(episodeId, epoch),
    );
  }

  /// 前台点播：解析结果全是坏流时多试两步，仍不行才把坏结果交出去。
  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) {
    return _dedupe(_foreground, episodeId, () async {
      final PlaybackBundle initial = await resolve(episodeId);
      if (!initial.allUndecodable) {
        return initial;
      }

      // 坏流不入缓存（见 [_resolveWithRetry]），这次是重新向服务端取址。
      // 服务端按解析时机分配编码，换一次往往就能拿到可解码的那一档。
      final PlaybackBundle refreshed = await resolve(episodeId);
      if (!refreshed.allUndecodable) {
        return refreshed;
      }

      // 同一台设备持续给同一档坏编码：换一台新匿名设备再取址。
      final PlaybackBundle? recovered = await _rotation.rotate<PlaybackBundle>(
        (OpenhongguoClient client) async {
          final PlaybackBundle bundle =
              bundleFrom(await client.resolvePlayback(
                episodeId,
                channel: _playbackChannel().wire,
              ));
          if (!bundle.hasPlayableStream || !_isUsable(bundle)) {
            return null;
          }
          return bundle;
        },
      );
      if (recovered != null) {
        _rememberPlayback(episodeId, recovered);
        _logResolve('fresh device recovered episode=$episodeId');
        return recovered;
      }
      return refreshed;
    });
  }

  /// 写入缓存并维持条目上限（FIFO：先淘汰最早写入的那条）。
  void _rememberPlayback(String episodeId, PlaybackBundle bundle) {
    _cache.remove(episodeId);
    if (_cache.length >= _cacheLimit) {
      _cache.remove(_cache.keys.first);
    }
    _cache[episodeId] = bundle;
  }

  Future<PlaybackBundle> _resolveWithRetry(String episodeId, int epoch) async {
    for (int attempt = 0; ; attempt++) {
      try {
        final PlaybackBundle bundle = await _guard<PlaybackBundle>(
          NetOp.resolve,
          (OpenhongguoClient client) async {
            final PlaybackResult result = await client.resolvePlayback(
              episodeId,
              channel: _playbackChannel().wire,
            );
            return bundleFrom(result);
          },
        );
        // 全部无法解码的结果不缓存：缓存了就等于把黑屏钉死在这集上，
        // 每次重进都拿同一份坏流，也没机会再向服务端要别的编码。
        if (bundle.hasPlayableStream &&
            epoch == (_cacheEpoch[episodeId] ?? 0)) {
          _rememberPlayback(episodeId, bundle);
        }
        // 记录各清晰度编码：bytevc2 等无法解码的编码会在播放器层
        // 黑屏，取址日志看不出问题，必须在这里留痕（issue #8）。
        final String codecs = bundle.streams
            .map((StreamInfo s) => '${s.definition}:${s.codec}')
            .join(',');
        _logResolve(
          'ok episode=$episodeId streams=${bundle.streams.length} codecs=$codecs'
          '${attempt > 0 ? ' retry=$attempt' : ''}',
        );
        return bundle;
      } on ApiException catch (error) {
        _logResolve(
          'fail episode=$episodeId attempt=$attempt error=$error',
        );
        if (!_retryableResolve(error.code) || attempt >= _backoff.length) {
          rethrow;
        }
        await Future<void>.delayed(_backoff[attempt]);
      }
    }
  }

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) async {
    try {
      return await _guard<List<DanmakuCue>>(NetOp.danmaku,
          (OpenhongguoClient client) async {
        final List<DanmakuCue> cues = <DanmakuCue>[];
        String cursor = '';
        // 服务端按播放时间分 30 秒一段下发，一集通常 2~6 页；
        // 上限 30 页防止异常情况下无限翻页。
        for (int page = 0; page < 30; page++) {
          final DanmakuPage result = await client.listDanmaku(
            seriesId,
            episodeId,
            DanmakuOptions(cursor: cursor.isEmpty ? null : cursor),
          );
          for (final Danmaku item in result.items) {
            final String text = item.text.trim();
            if (text.isNotEmpty) {
              cues.add(DanmakuCue(text: text, offsetMs: item.offsetMs));
            }
          }
          if (!result.hasMore || result.cursor.isEmpty) {
            break;
          }
          if (result.cursor == cursor) {
            break; // 游标没有推进，避免死循环
          }
          cursor = result.cursor;
        }
        cues.sort((DanmakuCue a, DanmakuCue b) => a.offsetMs - b.offsetMs);
        return cues;
      });
    } catch (error) {
      _logResolve('danmaku fail series=$seriesId episode=$episodeId error=$error');
      return const <DanmakuCue>[];
    }
  }

  /// 播放解析诊断日志。写入系统临时目录的 `apex-resolve.log`。
  ///
  /// 线上「匿名设备次数已用尽」这类报错只有错误码，看不出是哪一集、
  /// 失败在分集列表还是播放解析上，出问题时要靠这份日志定位。
  static void _logResolve(String line) {
    final String stamp = DateTime.now().toIso8601String();
    debugPrint('[resolve] $line');
    try {
      File('${Directory.systemTemp.path}/apex-resolve.log').writeAsStringSync(
        '$stamp $line\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // 日志写失败不影响播放。
    }
  }
}

/// 同一 key 并发调用共享一个进行中的请求，结束后（成功或失败）移除。
///
/// 注意不能用 `map[k] ??= run().whenComplete(() => map.remove(k))`：
/// `remove` 会返回那个 Future 本身，whenComplete 把它当成要等待的结果，
/// 形成自等待，Future 永远不完成。
Future<T> _dedupe<T>(
  Map<String, Future<T>> inFlight,
  String key,
  Future<T> Function() run,
) {
  final Future<T>? existing = inFlight[key];
  if (existing != null) {
    return existing;
  }
  late final Future<T> created;
  created = run().whenComplete(() {
    // 只摘除自己：key 上可能已被 invalidate 后的新请求替换。
    if (identical(inFlight[key], created)) {
      inFlight.remove(key);
    }
  });
  inFlight[key] = created;
  return created;
}

/// 带过期时间的详情缓存。
class _CachedDetail {
  _CachedDetail(this.data) : at = DateTime.now();

  final SeriesDetailData data;
  final DateTime at;

  bool get isFresh =>
      DateTime.now().difference(at) < SdkCatalogRepository._detailCacheTtl;
}

/// 带过期时间的分集列表缓存；时间源由仓库注入，便于测试。
class _CachedEpisodes {
  _CachedEpisodes(this.items, DateTime Function() now)
      : _now = now,
        at = now();

  final List<EpisodeInfo> items;
  final DateTime Function() _now;

  /// 入缓存（或最近一次被沿用）的时间。
  DateTime at;

  bool get isFresh =>
      _now().difference(at) < SdkPlaybackRepository._episodesCacheTtl;
}

/// 带过期时间的频道列表缓存。
class _CachedFeed {
  _CachedFeed(this.items) : at = DateTime.now();

  final List<Drama> items;
  final DateTime at;

  bool get isFresh =>
      DateTime.now().difference(at) < SdkCatalogRepository._detailCacheTtl;
}

/// 详情页推荐区的最终内容与标题。
class _Recommendation {
  const _Recommendation({required this.title, required this.items});

  final String title;
  final List<Drama> items;
}

/// 水果端 SDK 的评论与回复仓库实现。
class SdkCommentRepository implements CommentRepository {
  SdkCommentRepository({OpenhongguoService? service})
      : _service = service ?? OpenhongguoService.instance;

  final OpenhongguoService _service;

  @override
  Future<CommentPageData> seriesComments(
    String seriesId, {
    String cursor = '',
    int pageSize = 20,
  }) {
    return _guardSdk<CommentPageData>(_service, NetOp.comments,
        (OpenhongguoClient client) async {
      final CommentPage page = await client.listSeriesComments(
        seriesId,
        CommentOptions(
          cursor: cursor.isEmpty ? null : cursor,
          pageSize: pageSize,
        ),
      );
      return _commentPageFrom(page);
    });
  }

  @override
  Future<CommentPageData> episodeComments(
    String seriesId,
    String episodeId, {
    String cursor = '',
    int pageSize = 20,
  }) {
    return _guardSdk<CommentPageData>(_service, NetOp.comments,
        (OpenhongguoClient client) async {
      final CommentPage page = await client.listEpisodeComments(
        seriesId,
        episodeId,
        CommentOptions(
          cursor: cursor.isEmpty ? null : cursor,
          pageSize: pageSize,
        ),
      );
      return _commentPageFrom(page);
    });
  }

  @override
  Future<CommentReplyPageData> commentReplies(
    String seriesId,
    String commentId, {
    String cursor = '',
    int pageSize = 20,
  }) {
    return _guardSdk<CommentReplyPageData>(_service, NetOp.commentReplies,
        (OpenhongguoClient client) async {
      final CommentReplyPage page = await client.listCommentReplies(
        seriesId,
        commentId,
        ReplyOptions(
          cursor: cursor.isEmpty ? null : cursor,
          pageSize: pageSize,
        ),
      );
      return CommentReplyPageData(
        items: <CommentReplyItem>[
          for (final CommentReply item in page.items)
            CommentReplyItem(
              id: item.id,
              text: item.text,
              userName: item.userName,
              userAvatar: item.userAvatar,
              userBadge: item.userBadge,
              replyToUser: item.replyToUser,
              createdAt: _parseTimestamp(item.createdAt),
              likes: item.likes,
            ),
        ],
        total: page.total,
        hasMore: page.hasMore && page.cursor.isNotEmpty,
        cursor: page.cursor,
      );
    });
  }

  static CommentPageData _commentPageFrom(CommentPage page) {
    return CommentPageData(
      items: <CommentItem>[
        for (final Comment item in page.items)
          CommentItem(
            id: item.id,
            text: item.text,
            userName: item.userName,
            userAvatar: item.userAvatar,
            userBadge: item.userBadge,
            score: item.score,
            scoreSuffix: item.scoreSuffix,
            createdAt: _parseTimestamp(item.createdAt),
            likes: item.likes,
            replyCount: item.replyCount,
          ),
      ],
      total: page.total,
      hasMore: page.hasMore && page.cursor.isNotEmpty,
      cursor: page.cursor,
    );
  }

  static DateTime? _parseTimestamp(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    return DateTime.tryParse(trimmed);
  }
}
