import 'dart:math' as math;

import '../../models/catalog.dart';
import '../../models/comment.dart';
import '../../models/danmaku_cue.dart';
import '../../models/drama.dart';
import '../../models/drama_category.dart';
import '../../models/playback.dart';
import '../../models/series_detail.dart';
import '../mock_data.dart';
import 'repositories.dart';

/// mock 演示数据实现：离线兜底与测试用。
class MockCatalogRepository implements CatalogRepository {
  /// 演示分页的每页条数：让 12 部演示数据正好分成两页，
  /// 首页与「换一换」都能观察到内容变化。
  static const int _discoverPageSize = 6;
  /// 筛选结果演示分页每页条数：与 discover 同大小时 12 部正好两页。
  static const int _filterPageSize = 6;

  @override
  Future<DramaPage> discoverFeed(
    String channelLabel, {
    String cursor = '',
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final List<Drama> all = channelLabel == '推荐'
        ? mockDramas
        : mockDramas.where((Drama d) => d.kind == channelLabel).toList();
    // 游标就是下一页的起始下标；演示数据按固定页大小切分。
    final int start = int.tryParse(cursor) ?? 0;
    if (start >= all.length) {
      return const DramaPage(items: <Drama>[]);
    }
    final int end = math.min(start + _discoverPageSize, all.length);
    final bool hasMore = end < all.length;
    return DramaPage(
      items: all.sublist(start, end),
      cursor: hasMore ? '$end' : '',
      hasMore: hasMore,
    );
  }

  @override
  Future<SearchPage> searchPage(
    String query, {
    String cursor = '',
    int pageSize = 20,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // 演示模式一次性返回全部结果，游标留空表示没有更多页。
    final List<Drama> all =
        mockDramas.where((Drama d) => d.title.contains(query)).toList();
    return SearchPage(items: all, cursor: '', hasMore: false);
  }

  @override
  Future<List<String>> suggest(String prefix) async {
    return <String>['$prefix 短剧', '$prefix 完结', '$prefix 第一季'];
  }

  @override
  Future<SearchHome> searchHome() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return SearchHome(
      guesses: <SearchCandidate>[
        for (final Drama drama in mockDramas.take(6))
          SearchCandidate(text: drama.title),
      ],
      hotBoard: <SearchCandidate>[
        for (final Drama drama in mockFeatured)
          SearchCandidate(text: drama.title, score: '${drama.ratingLabel}分'),
      ],
    );
  }

  @override
  Future<List<Drama>> categorySeries(String categoryId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return mockDramas
        .where((Drama d) => d.category == categoryId || d.kind == categoryId)
        .toList();
  }

  @override
  Future<DramaPage> filter({
    Map<String, List<String>>? selections,
    String cursor = '',
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final List<String> genres = selections?['genre'] ?? const <String>[];
    final List<Drama> all = genres.isEmpty
        ? mockDramas
        : mockDramas.where((Drama d) => genres.contains(d.category)).toList();
    final int start = int.tryParse(cursor) ?? 0;
    if (start >= all.length) {
      return const DramaPage(items: <Drama>[]);
    }
    final int end = math.min(start + _filterPageSize, all.length);
    final bool hasMore = end < all.length;
    return DramaPage(
      items: all.sublist(start, end),
      cursor: hasMore ? '$end' : '',
      hasMore: hasMore,
    );
  }

  @override
  Future<List<FilterGroupData>> filterPanel({String genre = ''}) async {
    return <FilterGroupData>[
      FilterGroupData(
        key: 'genre',
        name: '题材',
        options: <(String, String)>[
          for (final DramaCategory category in mockCategories)
            (category.name, category.name),
        ],
      ),
    ];
  }

  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final List<Drama> matches =
        mockDramas.where((Drama d) => d.id == seriesId).toList();
    final Drama drama = matches.isNotEmpty ? matches.first : mockDramas.first;
    return SeriesDetailData(
      drama: drama,
      recommend: mockDramas
          .where((Drama d) => d.id != drama.id)
          .take(6)
          .toList(growable: false),
    );
  }

  @override
  Future<List<Drama>> newReleases({String? date}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return mockDramas.reversed.take(8).toList(growable: false);
  }
}

/// mock 榜单：内容 → 榜单的两级目录 + 条目。
///
/// 「全部」与「真人剧」都有同名的热播榜 / 新剧榜（线上就是这样），「演员」
/// 没有二级榜单——这正是顶部 Tab 重复与演员榜不可达的复现数据。无参调用
/// 仍返回热播榜 / 新剧榜 / 完结榜，保持旧测试与旧界面可用。
class MockRankRepository implements RankRepository {
  /// 平铺的目录：contentId 相同即为同一个内容，boardId 为空表示该内容
  /// 没有二级榜单（演员）。
  static const List<RankTab> _directory = <RankTab>[
    RankTab(label: '热播榜', contentLabel: '全部', contentId: 'all', boardId: 'all_hot'),
    RankTab(label: '新剧榜', contentLabel: '全部', contentId: 'all', boardId: 'all_new'),
    RankTab(label: '完结榜', contentLabel: '全部', contentId: 'all', boardId: 'all_done'),
    RankTab(label: '热播榜', contentLabel: '真人剧', contentId: 'human', boardId: 'human_hot'),
    RankTab(label: '新剧榜', contentLabel: '真人剧', contentId: 'human', boardId: 'human_new'),
    RankTab(label: '演员', contentLabel: '演员', contentId: 'actor'),
  ];

  /// 演员样本：没有对应短剧（drama 为 null），头像留空——演示与测试环境
  /// 不拉网络图，UI 用人物图标占位。第三条故意不带 actorId，用来覆盖
  /// 「老数据只给名字」的情况。
  static const List<RankEntry> _actorEntries = <RankEntry>[
    RankEntry(
      rank: 1,
      actor: '林晚星',
      actorId: 'actor-1001',
      score: '700万人气',
      intro: '《闪婚老公是财阀》',
      details: <String>['12部作品', '双周追剧89万'],
    ),
    RankEntry(
      rank: 2,
      actor: '周叙白',
      actorId: 'actor-1002',
      score: '699万人气',
      intro: '《重生之逆风翻盘》',
      details: <String>['11部作品'],
    ),
    RankEntry(
      rank: 3,
      actor: '宋知遥',
      score: '698万人气',
      intro: '《不如热恋的我们》',
      details: <String>['10部作品', '双周追剧41万'],
    ),
  ];

  @override
  Future<RankPage> rankPage({String? contentId, String? boardId}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // 空 contentId 等价于默认内容「全部」。
    final String content = (contentId ?? '').isEmpty ? 'all' : contentId!;
    final String? board = (boardId ?? '').isEmpty ? null : boardId;
    final List<RankTab> boards = _directory
        .where((RankTab tab) => tab.contentId == content && tab.boardId.isNotEmpty)
        .toList(growable: false);
    // 没指定榜单时取本地 Mock 目录里该内容的首项；线上默认榜由服务端决定，
    // 不保证是首项。
    final String active = board ?? (boards.isEmpty ? '' : boards.first.boardId);
    return RankPage(
      tabs: <RankTab>[
        for (final RankTab tab in _directory)
          RankTab(
            label: tab.label,
            contentLabel: tab.contentLabel,
            contentId: tab.contentId,
            boardId: tab.boardId,
            contentSelected: tab.contentId == content,
            selected: tab.contentId == content && tab.boardId == active,
          ),
      ],
      entries: content == 'actor' ? _actorEntries : _entriesFor(content, active),
      contentId: content,
      boardId: active,
    );
  }

  /// 不同榜单给不同顺序，切榜能直接看出数据变了。
  List<RankEntry> _entriesFor(String content, String boardId) {
    final List<Drama> pool = <Drama>[
      for (final Drama drama in mockDramas)
        if (content == 'all' || drama.kind == '短剧' || drama.kind == '电视剧')
          drama,
    ];
    pool.sort((Drama a, Drama b) {
      if (boardId.endsWith('_new')) {
        return b.episodes.compareTo(a.episodes);
      }
      if (boardId.endsWith('_done')) {
        return a.title.compareTo(b.title);
      }
      return b.rating.compareTo(a.rating);
    });
    return <RankEntry>[
      for (final (int index, Drama drama) in pool.indexed)
        RankEntry(
          rank: index + 1,
          score: '${drama.ratingLabel}分',
          drama: drama,
        ),
    ];
  }
}

class MockPlaybackRepository implements PlaybackRepository {
  /// 公共测试流（Big Buck Bunny HLS），用于离线验证播放器链路。
  static const String _testHls =
      'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8';

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final List<Drama> matches =
        mockDramas.where((Drama d) => d.id == seriesId).toList(growable: false);
    if (matches.isEmpty) {
      return const <EpisodeInfo>[];
    }
    final Drama drama = matches.first;
    final int count = drama.episodeTitles.isEmpty ? 6 : drama.episodeTitles.length;
    return List<EpisodeInfo>.generate(count, (int i) {
      return EpisodeInfo(
        id: '${drama.id}-ep${i + 1}',
        seriesId: drama.id,
        number: i + 1,
        title: drama.episodeTitle(i + 1),
        playable: true,
      );
    });
  }

  /// Mock 每次都返回固定测试流，没有缓存可作废。
  @override
  void invalidate(String episodeId) {}

  /// 固定测试流不存在编码问题，恢复路径与普通解析一致。
  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  @override
  Future<PlaybackBundle> resolve(String episodeId) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return PlaybackBundle(
      episodeId: episodeId,
      streams: const <StreamInfo>[
        StreamInfo(
          definition: '720p',
          url: _testHls,
          backupUrl: '',
          width: 1280,
          height: 720,
          hls: true,
        ),
      ],
      contentKeyHex: '',
      durationSeconds: 888,
    );
  }

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) async {
    return const <DanmakuCue>[];
  }

}

/// 离线演示与测试用的评论仓库。
class MockCommentRepository implements CommentRepository {
  @override
  Future<CommentPageData> seriesComments(
    String seriesId, {
    String cursor = '',
    int pageSize = 20,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final DateTime now = DateTime.now();
    if (cursor == 'page2') {
      return CommentPageData(
        items: <CommentItem>[
          CommentItem(
            id: '$seriesId-review-3',
            text: '熬夜一口气刷完，配角戏份也立得住，期待下一季！',
            userName: '深夜追剧党',
            score: '9',
            scoreSuffix: '观看1小时后点评',
            createdAt: now.subtract(const Duration(days: 2)),
            likes: 186,
          ),
        ],
        total: 3,
        hasMore: false,
      );
    }
    return CommentPageData(
      items: <CommentItem>[
        CommentItem(
          id: '$seriesId-review-1',
          text: '节奏明快不注水，前几集铺垫和后面的反转衔接得很顺畅，群像塑造尤其加分。',
          userName: '影迷阿青',
          userBadge: '出品方',
          score: '10',
          scoreSuffix: '观看2小时后点评',
          createdAt: now.subtract(const Duration(hours: 3)),
          likes: 1024,
          replyCount: 2,
        ),
        CommentItem(
          id: '$seriesId-review-2',
          text: '服化道和台词都挺在线，没有硬凑误会的狗血桥段，推荐给喜欢强剧情的朋友。',
          userName: '风轻云淡',
          score: '10',
          scoreSuffix: '观看3小时后点评',
          createdAt: now.subtract(const Duration(days: 1)),
          likes: 432,
          replyCount: 1,
        ),
      ],
      total: 3,
      hasMore: true,
      cursor: 'page2',
    );
  }

  @override
  Future<CommentPageData> episodeComments(
    String seriesId,
    String episodeId, {
    String cursor = '',
    int pageSize = 20,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final DateTime now = DateTime.now();
    if (cursor == 'ep-page2') {
      return CommentPageData(
        items: <CommentItem>[
          CommentItem(
            id: '$episodeId-c3',
            text: '结尾卡点太会了，马上点下一集！',
            userName: '追更小能手',
            createdAt: now.subtract(const Duration(hours: 9)),
            likes: 58,
          ),
        ],
        total: 3,
        hasMore: false,
      );
    }
    return CommentPageData(
      items: <CommentItem>[
        CommentItem(
          id: '$episodeId-c1',
          text: '这一集开场高能，台词接梗笑死我了！',
          userName: '夏雨悠悠',
          createdAt: now.subtract(const Duration(minutes: 45)),
          likes: 615,
          replyCount: 2,
        ),
        CommentItem(
          id: '$episodeId-c2',
          text: '回头二刷才发现这集埋了个大伏笔，编剧细节拉满。',
          userName: '细节控',
          createdAt: now.subtract(const Duration(hours: 4)),
          likes: 239,
        ),
      ],
      total: 3,
      hasMore: true,
      cursor: 'ep-page2',
    );
  }

  @override
  Future<CommentReplyPageData> commentReplies(
    String seriesId,
    String commentId, {
    String cursor = '',
    int pageSize = 20,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final DateTime now = DateTime.now();
    return CommentReplyPageData(
      items: <CommentReplyItem>[
        CommentReplyItem(
          id: '$commentId-r1',
          text: '同感，这段情绪递进特别到位！',
          userName: '橘子汽水',
          createdAt: now.subtract(const Duration(minutes: 30)),
          likes: 19,
        ),
        CommentReplyItem(
          id: '$commentId-r2',
          text: '而且后面第 20 集还呼应上了。',
          userName: '路人甲',
          replyToUser: '橘子汽水',
          createdAt: now.subtract(const Duration(minutes: 12)),
          likes: 7,
        ),
      ],
      total: 2,
      hasMore: false,
    );
  }
}
