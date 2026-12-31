/// 数据仓库契约。UI 只依赖这些接口与 App 域模型；
/// 实现有三个：SDK 直连 / mock 演示 /（未来）自建后端 HTTP。
///
/// 仓库层负责：错误统一翻译为 [ApiException]、播放结果缓存、敏感调用节流。
library;

import '../../models/catalog.dart';
import '../../models/comment.dart';
import '../../models/danmaku_cue.dart';
import '../../models/drama.dart';
import '../../models/playback.dart';
import '../../models/series_detail.dart';

/// 发现 / 搜索。
abstract class CatalogRepository {
  /// 首页频道流的一页。[channelLabel] 为 UI 频道名（推荐/短剧/电影…），
  /// 无映射或映射失败的频道抛 [UnsupportedError] 由调用方降级。
  ///
  /// 首次取第一页传空 [cursor]；「换一换」把上一页的 [DramaPage.cursor]
  /// 原样传回即可拿到下一批内容，[DramaPage.hasMore] 为 false 表示已到底。
  Future<DramaPage> discoverFeed(String channelLabel, {String cursor = ''});

  /// 关键词搜索的一页。第一页传空 [cursor]；[SearchPage.cursor] 为下一页游标，
  /// [SearchPage.hasMore] 为 false 时表示已到底。
  Future<SearchPage> searchPage(
    String query, {
    String cursor = '',
    int pageSize = 20,
  });

  /// 搜索联想词。
  Future<List<String>> suggest(String prefix);

  /// 搜索首页：猜你想搜 + 热搜榜。
  Future<SearchHome> searchHome();

  /// 分类落地页：题材 + 剧集。
  Future<List<Drama>> categorySeries(String categoryId);

  /// 按筛选条件取剧集（shortFilter）：[cursor] 为空取第一页，
  /// 否则续取下一页（分页契约同其他多页接口）。
  Future<DramaPage> filter({
    Map<String, List<String>>? selections,
    String cursor = '',
  });

  /// 分类筛选面板（题材/状态/排序等维度）。
  ///
  /// [genre] 是体裁 scene（`short_play` / `comic_series` / `ai_series`，
  /// 空即 default scene）。不同 scene 的主题 / 设定等选项 id 完全不同，
  /// 面板必须按 scene 单独加载，否则会把旧 scene 的 id 当作筛选值。
  Future<List<FilterGroupData>> filterPanel({String genre = ''});

  /// 详情页聚合：完整剧集数据 + 多季 + 相关推荐。
  Future<SeriesDetailData> seriesDetail(String seriesId);

  /// 上新日历（[date] 为 YYYYMMDD，空取今日）。
  Future<List<Drama>> newReleases({String? date});
}

/// 榜单。
abstract class RankRepository {
  /// 榜单页：Tab（内容/榜单）与条目。无参调用返回默认榜单。
  Future<RankPage> rankPage({String? contentId, String? boardId});
}

/// 分集与播放。
abstract class PlaybackRepository {
  /// 某部短剧的公开分集列表。
  Future<List<EpisodeInfo>> episodes(String seriesId);

  /// 解析一集的播放模型（含内容密钥）。
  /// 匿名设备基本只能解析一次，结果按 episodeId 缓存复用。
  Future<PlaybackBundle> resolve(String episodeId);

  /// 前台点播用的解析：在 [resolve] 之上多一层取址恢复。
  ///
  /// 解析结果全部无法解码时（典型是全档位 bytevc2，issue #8），先重解析一次；
  /// 仍是坏流再考虑换一台匿名设备。后台预加载仍用 [resolve]，不占恢复额度。
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  /// 作废某一集的解析缓存（地址开流失败时调用），下次 [resolve] 重新取址。
  /// 不影响其他分集的缓存。全档位 bytevc2 等无法解码时，重解析也有机会
  /// 换到可解码流（服务端按解析时机切换编码，issue #8）。
  void invalidate(String episodeId);

  /// 一集的弹幕，按出现时间排序。分页在仓库层翻完；
  /// 拉取失败返回空列表（弹幕是锦上添花，不该影响播放）。
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId);
}

/// 评论与楼中楼回复（独立契约，不影响现有片库与播放仓库的测试替身）。
abstract class CommentRepository {
  /// 整剧剧评的一页；[cursor] 为空读取第一页。
  Future<CommentPageData> seriesComments(
    String seriesId, {
    String cursor = '',
    int pageSize = 20,
  });

  /// 单集评论的一页；[cursor] 为空读取第一页。
  Future<CommentPageData> episodeComments(
    String seriesId,
    String episodeId, {
    String cursor = '',
    int pageSize = 20,
  });

  /// 某条评论下的楼中楼回复一页；[cursor] 为空读取第一页。
  Future<CommentReplyPageData> commentReplies(
    String seriesId,
    String commentId, {
    String cursor = '',
    int pageSize = 20,
  });
}

/// 搜索结果的一页：条目 + 下一页游标。
class SearchPage {
  const SearchPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
  });

  final List<Drama> items;
  final String cursor;
  final bool hasMore;
}
