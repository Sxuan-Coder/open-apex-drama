import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/duo_layout.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/rank_entries_sliver.dart';
import '../widgets/rank_menu.dart';
import '../widgets/rank_skeletons.dart';
import '../widgets/rank_tab_bar.dart';
import 'drama_detail_screen.dart';

class RankScreen extends ConsumerStatefulWidget {
  const RankScreen({super.key, this.showBack = true});

  /// 从首页 push 进入时显示返回；作为桌面一级页签时由 AppShell 传 false。
  final bool showBack;

  @override
  ConsumerState<RankScreen> createState() => _RankScreenState();
}

class _RankScreenState extends ConsumerState<RankScreen> {
  /// 默认请求：[contentId, boardId] 均传空串，由服务端选默认分类与榜单。
  static const List<String> _initialIds = <String>['', ''];

  List<String> _ids = _initialIds;

  /// 最近一次拿到的 Tab 菜单：切分类重新加载时保持 Tab 条不闪空。
  List<RankTab> _tabs = const <RankTab>[];

  /// contentId → 最近一次服务端返回的 boardId，切回看过的分类时先按它高亮。
  final Map<String, String> _knownBoards = <String, String>{};

  /// boardId → 该榜是否为演员榜，用于切换加载期间的骨架形状。
  final Map<String, bool> _actorBoards = <String, bool>{};

  AsyncValue<RankPage> get _pageAsync => ref.watch(rankPageProvider(_ids));

  void _onContentSelected(String contentId, String visibleContentId) {
    final bool sameDefaultRequest = _ids[0] == contentId && _ids[1].isEmpty;
    if (sameDefaultRequest &&
        (contentId == visibleContentId ||
            ref.read(rankPageProvider(_ids)).isLoading)) {
      return;
    }
    // boardId 留空：让服务端返回该分类的默认榜单。
    setState(() => _ids = <String>[contentId, '']);
  }

  void _onBoardSelected(String contentId, String boardId) {
    if (_ids[0] == contentId && _ids[1] == boardId) {
      return;
    }
    setState(() => _ids = <String>[contentId, boardId]);
  }

  void _retry() {
    ref.invalidate(rankPageProvider(_ids));
  }

  void _openDrama(RankEntry entry) {
    final Drama? drama = entry.drama;
    if (drama != null) {
      openDramaDetail(context, drama);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final AsyncValue<RankPage> pageAsync = _pageAsync;
    final RankPage? page = pageAsync.value;
    if (page != null) {
      _remember(page);
    }

    final RankMenu menu = RankMenu.fromTabs(_tabs);
    final int contentIndex = menu.contentIndex(
      served: page?.contentId ?? '',
      requested: _ids[0],
    );
    final RankContentGroup? group = menu.groupAt(contentIndex);
    final List<RankTab> boards = group?.boards ?? const <RankTab>[];
    final String visibleContentId = group?.contentId ?? '';
    final int boardIndex = menu.boardIndex(
      contentIndex,
      served: page?.boardId ?? '',
      requested: _ids[1],
      known: _knownBoards,
    );
    final bool awaitingDefaultBoard =
        pageAsync.isLoading && page == null && _ids[1].isEmpty;
    final String pendingContent = visibleContentId;
    final String pendingBoard = _ids[1].isNotEmpty || boards.isEmpty
        ? _ids[1]
        : boards[boardIndex].boardId;
    // 加载期间沿用上次记住的榜类型；服务端不回 boardId 时按分类记。
    final bool actorSkeleton =
        _actorBoards[pendingBoard.isNotEmpty ? pendingBoard : pendingContent] ??
        false;

    return Scaffold(
      // 作为一级页签时底衬在外壳那层，自己的底色要让开。
      backgroundColor: PageBackdrop.drawnOutside(context)
          ? Colors.transparent
          : colors.page,
      body: PageBackdrop(
        child: AdaptivePage(
          showBack: widget.showBack,
          // 边距与列数要按扣掉安全区后的宽度算，须取 AdaptivePage 之内的
          // context。
          child: Builder(
            builder: (BuildContext context) {
              final double horizontal = horizontalPagePadding(context);
              return Column(
                children: <Widget>[
                  PageHeader(title: '榜单', showBack: widget.showBack),
                  Expanded(
                    child: SafeArea(
                      top: false,
                      bottom: false,
                      child: CustomScrollView(
                        slivers: <Widget>[
                          SliverToBoxAdapter(
                            child: _pad(
                              horizontal,
                              6,
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: <Widget>[
                                  Text(
                                    '全站榜单',
                                    style: TextStyle(
                                      fontSize: 22,
                                      height: 1.2,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.2,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(bottom: 2),
                                      child: Text(
                                        '按实时热度排序',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          height: 1.2,
                                          color: colors.textTertiary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: _pad(
                              horizontal,
                              12,
                              menu.isEmpty
                                  ? (pageAsync.isLoading
                                        ? const RankSkeletonTabs()
                                        : const SizedBox.shrink())
                                  : RankTabBar(
                                      contentLabels: menu.contentLabels,
                                      contentIds: menu.contentIds,
                                      selectedContentIndex: contentIndex,
                                      onContentSelected: (String id) =>
                                          _onContentSelected(
                                            id,
                                            visibleContentId,
                                          ),
                                      boardLabels: <String>[
                                        for (final RankTab board in boards)
                                          board.label,
                                      ],
                                      boardIds: <String>[
                                        for (final RankTab board in boards)
                                          board.boardId,
                                      ],
                                      selectedBoardIndex: awaitingDefaultBoard
                                          ? -1
                                          : boardIndex,
                                      onBoardSelected: _onBoardSelected,
                                    ),
                            ),
                          ),
                          ..._bodySlivers(
                            context,
                            pageAsync,
                            horizontal,
                            actorSkeleton,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 记下服务端返回的菜单、真实选中 ID 与该榜类型，供切分类时占位使用。
  void _remember(RankPage page) {
    if (page.tabs.isNotEmpty) {
      _tabs = page.tabs;
    }
    final bool actor =
        page.entries.isNotEmpty &&
        page.entries.every((RankEntry e) => e.isActor);
    if (page.boardId.isNotEmpty) {
      _knownBoards[page.contentId] = page.boardId;
    }
    // 服务端不回 boardId 时（Mock、默认榜）按分类记，骨架才能沿用上次形状。
    final String key = page.boardId.isNotEmpty ? page.boardId : page.contentId;
    if (key.isNotEmpty) {
      _actorBoards[key] = actor;
    }
    if (_ids[1].isNotEmpty) {
      _actorBoards[_ids[1]] = actor;
    }
  }

  Widget _pad(double horizontal, double top, Widget child) {
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, 0),
      child: child,
    );
  }

  /// 榜单主体：切分类/首载骨架，错误重试，空数据，正常列表。
  List<Widget> _bodySlivers(
    BuildContext context,
    AsyncValue<RankPage> pageAsync,
    double horizontal,
    bool actorSkeleton,
  ) {
    // 切分类时 provider 换 key 重新加载：旧条目不再展示，只留 Tab 条。
    if (pageAsync.isLoading && !pageAsync.hasValue) {
      return <Widget>[
        RankSkeletonSliver(
          horizontalPadding: horizontal,
          columns: rankColumns(MediaQuery.sizeOf(context).width),
          isActor: actorSkeleton,
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: 24 + duoBottomInset(context)),
        ),
      ];
    }

    if (pageAsync.hasError && !pageAsync.isLoading) {
      return <Widget>[
        _messageSliver(
          EmptyState(
            icon: Icons.leaderboard_outlined,
            title: '榜单加载失败',
            message: '网络似乎开小差了，稍后再试试',
            actionLabel: '重新加载',
            onAction: _retry,
          ),
        ),
      ];
    }

    // 缺剧集数据的短剧行打不开详情，直接隐藏；演员行按自身类型渲染。
    final List<RankEntry> entries =
        pageAsync.value?.entries ?? const <RankEntry>[];
    final List<RankEntry> rows = entries
        .where((RankEntry e) => e.isActor || e.drama != null)
        .toList(growable: false);
    if (rows.isEmpty) {
      return <Widget>[
        _messageSliver(
          const EmptyState(
            icon: Icons.leaderboard_outlined,
            title: '榜单正在整理中',
            message: '更多好剧正在集结，稍后再来看看',
          ),
        ),
      ];
    }

    return <Widget>[
      RankEntriesSliver(
        entries: rows,
        horizontalPadding: horizontal,
        onOpen: _openDrama,
      ),
      SliverToBoxAdapter(child: SizedBox(height: 24 + duoBottomInset(context))),
    ];
  }

  Widget _messageSliver(Widget child) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(top: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[child, const SizedBox(height: 24)],
        ),
      ),
    );
  }
}
