import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state/tv_prefs.dart';
import '../data/mock_data.dart';
import '../models/drama.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/app_icon_button.dart';
import '../widgets/app_pill_button.dart';
import '../widgets/carousel_key_handler.dart';
import '../widgets/drama_card.dart';
import '../widgets/drama_compact_tile.dart';
import '../widgets/duo_layout.dart';
import '../widgets/duo_reflow.dart';
import '../widgets/page_backdrop.dart';
import '../widgets/page_layout.dart';
import '../widgets/poster_artwork.dart';
import '../widgets/section_header.dart';
import 'drama_detail_screen.dart';
import 'feedback_screen.dart';
import 'rank_screen.dart';
import 'recent_updates_screen.dart';
import 'search_screen.dart';

/// 首页轮播是否展示：桌面宽窗隐藏（比例失衡、且没有运营位内容），
/// 电视遥控模式同样隐藏（横幅 PageView 会占掉大半屏并与遥控左右键的
/// 焦点移动打架）；移动端非遥控保留。抽成纯函数便于在桌面宿主上单测。
bool homeCarouselVisible({required bool isDesktop, required bool tvMode}) =>
    !isDesktop && !tvMode;

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key, this.onOpenRankTab, this.onOpenUpdatesTab});

  /// 仅在 AppShell 显示侧边栏时注入：榜单 / 最近更新已是一级页签，点首页
  /// 入口直接切页签；其余布局的导航没有这两项，为 null，走 push。
  final VoidCallback? onOpenRankTab;
  final VoidCallback? onOpenUpdatesTab;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const List<String> _tabs = <String>['推荐', '漫剧', '短剧', '电影'];

  /// 桌面（Windows / macOS / Linux）走宽窗布局：隐藏首页轮播、海报限高 380。
  /// 移动端保留轮播并按原始比例撑高。
  static bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  int _tabIndex = 0;

  /// 当前频道的分页游标；空串表示第一页。
  String _cursor = '';

  /// 本地轮转次数：仅在服务端没有下一页（单页频道 / 降级数据）时使用。
  int _rotation = 0;
  int _bannerIndex = 0;
  late final PageController _bannerController = PageController();

  @override
  void dispose() {
    _bannerController.dispose();
    super.dispose();
  }

  /// 当前频道数据（含 mock 降级标记）。
  AsyncValue<HomeFeed> get _feedAsync =>
      ref.watch(homeFeedProvider(HomeFeedKey(_tabs[_tabIndex], _cursor)));

  /// 兜底轮转：服务端已无下一页时至少让「换一换」有可见反馈。
  List<Drama> _rotated(List<Drama> base) {
    if (_rotation == 0 || base.length < 2) {
      return base;
    }
    final int offset = _rotation % base.length;
    return <Drama>[...base.sublist(offset), ...base.sublist(0, offset)];
  }

  /// 「换一换」：优先取服务端的下一页内容，没有下一页才退回本地轮转。
  void _shuffleFeed() {
    final HomeFeed? feed = _feedAsync.value;
    if (feed == null) {
      return; // 上一页还没加载完，避免并发翻页。
    }
    final String next = feed.hasMore && feed.cursor.isNotEmpty
        ? feed.cursor
        : '';
    if (next != _cursor) {
      // 有下一页 → 换一批内容；已在最后一页 → 回到第一页重新开始。
      setState(() {
        _cursor = next;
        _rotation = 0;
      });
      return;
    }
    setState(() => _rotation++);
  }

  void _onSearch() {
    openSearch(context);
  }

  void _openRank() {
    final VoidCallback? openTab = widget.onOpenRankTab;
    if (openTab != null) {
      openTab();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (BuildContext _) => const RankScreen()),
    );
  }

  void _openUpdates() {
    final VoidCallback? openTab = widget.onOpenUpdatesTab;
    if (openTab != null) {
      openTab();
      return;
    }
    openRecentUpdates(context);
  }

  void _retry() {
    ref.invalidate(homeFeedProvider(HomeFeedKey(_tabs[_tabIndex], _cursor)));
  }

  /// 折痕位置要在页面自己的 SafeArea 之外解出，页面主体放进它下面构建。
  @override
  Widget build(BuildContext context) =>
      ContentFoldScope(child: Builder(builder: _buildPage));

  Widget _buildPage(BuildContext context) {
    final double horizontal = horizontalPagePadding(context);
    final double contentWidth = pageContentWidth(context);
    final int columns = dramaGridColumns(contentWidth);
    final double cardWidth = (contentWidth - (columns - 1) * 11) / columns;
    final double itemExtent = cardWidth * 4 / 3 + 62;
    final AsyncValue<HomeFeed> feedAsync = _feedAsync;
    // 「换一换」轮转后的展示列表；推荐网格与轮播共用，否则桌面端点了没反应。
    final List<Drama> feed = _rotated(
      feedAsync.value?.items ?? const <Drama>[],
    );
    final HomeFeed? feedValue = feedAsync.value;
    // 首页轮播：移动端保留；桌面版与电视遥控模式暂时隐藏（宽窗下
    // 横幅比例失衡，且当前没有运营位内容；电视上还与遥控左右键打架）。
    // _HeroCarousel 代码保留，恢复时去掉条件即可。读法与搜索页一致，
    // 切页签回来时会随页面重建重新取值。
    final bool showCarousel = homeCarouselVisible(
      isDesktop: _isDesktop,
      tvMode: tvControlModeNotifier.value,
    );
    final List<Drama> banners = feed.take(3).toList(growable: false);
    // 内容区够宽时顶部分两栏：轮播在左，页面底部的「最近更新」提到右栏，
    // 首屏多露一段内容，而不是把横幅拉成一条。加载中也按两栏占位，
    // 数据落地时右栏不跳。
    final _TopPanes? panes =
        showCarousel && (banners.isNotEmpty || feedAsync.isLoading)
        ? _TopPanes.resolve(
            context,
            contentWidth: contentWidth,
            margin: horizontal,
          )
        : null;

    return PageBackdrop(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: <Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 6, horizontal - 8, 0),
                child: _HomeTopBar(
                  selectedIndex: _tabIndex,
                  onSelect: (int index) => setState(() {
                    _tabIndex = index;
                    // 换频道回到该频道第一页，避免沿用上一个频道的游标。
                    _cursor = '';
                    _rotation = 0;
                  }),
                  onSearch: _onSearch,
                  onRank: _openRank,
                ),
              ),
            ),
            // 桌面宽窗的编辑式欢迎横幅：移动端没有这一块（轮播已占首屏）。
            if (_isDesktop && MediaQuery.sizeOf(context).width >= 720)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 14, horizontal, 0),
                  child: _DesktopHeroBanner(onOpenRank: _openRank),
                ),
              ),
            if (feedValue != null && feedValue.isFallback)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 0),
                  child: _FallbackBanner(
                    reason: feedValue.fallbackReason,
                    onRetry: _retry,
                    onFeedback: () => openFeedback(
                      context,
                      fallbackReason: feedValue.fallbackReason,
                    ),
                  ),
                ),
              ),
            if (showCarousel)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 0),
                sliver: SliverToBoxAdapter(
                  child: TwoPaneRow(
                    split: panes?.split,
                    leading: _HeroCarousel(
                      controller: _bannerController,
                      activeIndex: _bannerIndex,
                      banners: banners,
                      height: panes?.height,
                      onPageChanged: (int index) =>
                          setState(() => _bannerIndex = index),
                    ),
                    trailing: panes == null
                        ? null
                        : SizedBox(
                            height: panes.height,
                            child: _RecentUpdatesPane(
                              key: const ValueKey<String>('home-updates-pane'),
                              onMore: _openUpdates,
                            ),
                          ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 24, horizontal, 12),
                child: SectionHeader(
                  title: '为你推荐',
                  trailing: '换一换',
                  trailingIcon: Icons.refresh_rounded,
                  onTrailingTap: _shuffleFeed,
                ),
              ),
            ),
            if (feedAsync.isLoading && feed.isEmpty)
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: horizontal),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 11,
                    mainAxisExtent: itemExtent,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (BuildContext context, int index) => const _SkeletonCard(),
                    childCount: columns * 2,
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: horizontal),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 18,
                    crossAxisSpacing: 11,
                    mainAxisExtent: itemExtent,
                  ),
                  delegate: SliverChildBuilderDelegate((
                    BuildContext context,
                    int index,
                  ) {
                    final Drama drama = feed[index];
                    return DramaCard(
                      drama: drama,
                      onTap: () => openDramaDetail(context, drama),
                    );
                  }, childCount: feed.length),
                ),
              ),
            // 已提到顶部右栏时这里不再重复。
            if (panes == null) ...<Widget>[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 26, horizontal, 12),
                  child: SectionHeader(
                    title: '最近更新',
                    trailing: '查看更多',
                    onTrailingTap: _openUpdates,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: _RecentUpdatesRow.heightFor(context),
                  child: _RecentUpdatesRow(horizontal: horizontal),
                ),
              ),
            ],
            SliverToBoxAdapter(
              child: SizedBox(height: 26 + duoBottomInset(context)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 桌面宽窗顶部的编辑式欢迎横幅：深蓝渐变卡 + 一句引导 + 主行动按钮。
class _DesktopHeroBanner extends StatelessWidget {
  const _DesktopHeroBanner({required this.onOpenRank});

  final VoidCallback onOpenRank;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Container(
        height: 128,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[colors.brandDeep, colors.brand],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Positioned(
              right: -36,
              top: -54,
              child: Container(
                width: 190,
                height: 190,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
            Positioned(
              right: 74,
              bottom: -72,
              child: Container(
                width: 150,
                height: 150,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.06),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '今天想看点什么？',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 21,
                            height: 1.25,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '从全站热播榜与每日更新里挑一部好剧，直接开看',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.3,
                            color: Colors.white.withValues(alpha: 0.82),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  AppPillButton(
                    label: '看看热播榜',
                    icon: Icons.emoji_events_rounded,
                    onPressed: onOpenRank,
                    tone: AppButtonTone.white,
                    height: 38,
                    horizontalPadding: 16,
                    radius: 10,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 降级提示条：真实数据拉取失败时显示原因并允许重试。
///
/// 整条点按是重试；右侧「反馈」打开带回退原因的反馈页，一键把诊断
/// 日志与网络探针发到 GitHub Issue（issue #159 验收时定的规矩）。
class _FallbackBanner extends StatelessWidget {
  const _FallbackBanner({
    required this.reason,
    required this.onRetry,
    required this.onFeedback,
  });

  final String reason;
  final VoidCallback onRetry;
  final VoidCallback onFeedback;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Material(
      color: colors.accentSoft,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: InkWell(
        onTap: onRetry,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: <Widget>[
              Icon(Icons.cloud_off_rounded, size: 15, color: colors.accentText),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '演示数据 · $reason',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    color: colors.accentText,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onFeedback,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    '反馈',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      color: colors.accentText,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '点按重试',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: colors.accentText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final Color base = colors.surfaceMuted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const SizedBox(height: 9),
        Container(
          height: 12,
          width: 72,
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 5),
        Container(
          height: 9,
          width: 48,
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ],
    );
  }
}

class _HomeTopBar extends StatelessWidget {
  const _HomeTopBar({
    required this.selectedIndex,
    required this.onSelect,
    required this.onSearch,
    required this.onRank,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onSearch;
  final VoidCallback onRank;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Row(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: colors.surfaceMuted.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: <Widget>[
                  for (int i = 0; i < _HomeScreenState._tabs.length; i++)
                    Padding(
                      padding: EdgeInsets.only(
                        right: i == _HomeScreenState._tabs.length - 1 ? 0 : 2,
                      ),
                      child: _TopTab(
                        label: _HomeScreenState._tabs[i],
                        selected: i == selectedIndex,
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        AppIconButton(
          icon: Icons.emoji_events_outlined,
          tooltip: '榜单',
          onPressed: onRank,
          size: 38,
          iconSize: 21,
          plain: true,
        ),
        AppIconButton(
          icon: Icons.search_rounded,
          tooltip: '搜索',
          onPressed: onSearch,
          size: 38,
          iconSize: 22,
          plain: true,
        ),
      ],
    );
  }
}

class _TopTab extends StatelessWidget {
  const _TopTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? colors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: selected
                ? <BoxShadow>[
                    BoxShadow(
                      color: colors.shadow,
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.2,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? colors.textPrimary : colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroCarousel extends StatelessWidget {
  const _HeroCarousel({
    required this.controller,
    required this.activeIndex,
    required this.banners,
    required this.onPageChanged,
    this.height,
  });

  final PageController controller;
  final int activeIndex;
  final List<Drama> banners;
  final ValueChanged<int> onPageChanged;

  /// 分栏时由外层定高（与右栏对齐）；为空按自身宽度算。
  final double? height;

  /// 维持 1.30 竖版比例但限高 380：更宽的窗口不再线性撑高（1.30 在 900+
  /// 宽会撑出 700px）。iPhone Duo 横向窗口矮，再限到窗高的 55%，首屏才露得出推荐列表。
  static double heightFor(BuildContext context, double width) {
    final double natural = width / 1.30;
    if (_HomeScreenState._isDesktop) {
      return math.min(natural, 380);
    }
    return isIPhoneDuo(context)
        ? math.min(natural, MediaQuery.sizeOf(context).height * 0.55)
        : math.min(natural, 380);
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    if (banners.isEmpty) {
      // 分栏加载中：按定好的高度占位，右栏已经在了，左边不能空着。
      return height == null
          ? const SizedBox(height: 0)
          : Container(
              height: height,
              decoration: BoxDecoration(
                color: colors.surfaceMuted,
                borderRadius: BorderRadius.circular(18),
              ),
            );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          return SizedBox(
            height: height ?? heightFor(context, constraints.maxWidth),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                CarouselKeyHandler(
                  controller: controller,
                  count: banners.length,
                  child: PageView.builder(
                    controller: controller,
                    itemCount: banners.length,
                    onPageChanged: onPageChanged,
                    itemBuilder: (BuildContext context, int index) {
                      return _HeroPage(drama: banners[index]);
                    },
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 10,
                  child: IgnorePointer(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        for (int i = 0; i < banners.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            margin: const EdgeInsets.symmetric(horizontal: 2.5),
                            width: i == activeIndex ? 14 : 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: i == activeIndex
                                  ? colors.brand
                                  : Colors.white.withValues(alpha: 0.38),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HeroPage extends StatelessWidget {
  const _HeroPage({required this.drama});

  final Drama drama;

  String get _stackedTitle {
    if (drama.title.length <= 2) {
      return drama.title;
    }
    final int middle = (drama.title.length / 2).ceil();
    return '${drama.title.substring(0, middle)}\n'
        '${drama.title.substring(middle)}';
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        PosterArtwork(drama: drama, variant: PosterVariant.full),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: <Color>[
                Colors.black.withValues(alpha: 0.82),
                Colors.black.withValues(alpha: 0.30),
                Colors.transparent,
              ],
              stops: const <double>[0, 0.48, 1],
            ),
          ),
        ),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => openDramaDetail(context, drama),
            splashColor: Colors.white.withValues(alpha: 0.08),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              Text(
                _stackedTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 30,
                  height: 1.12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 3,
                  color: Colors.white,
                  fontFamilyFallback: const <String>[
                    'Songti SC',
                    'STSong',
                    'Noto Serif CJK SC',
                    'serif',
                  ],
                  shadows: <Shadow>[
                    Shadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  if (drama.rating > 0) ...<Widget>[
                    Text(
                      '${drama.ratingLabel}分',
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFA9C2FF),
                      ),
                    ),
                    _Dot(),
                  ],
                  // 大字号下这一行会比半屏宽的轮播还长，后两段可收窄省略。
                  if (drama.viewers.isNotEmpty) ...<Widget>[
                    Flexible(
                      child: Text(
                        '${drama.viewers}在追',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.2,
                          color: Colors.white.withValues(alpha: 0.78),
                        ),
                      ),
                    ),
                    _Dot(),
                  ],
                  // 上游集数缺失（0）时隐藏，避免「全0集」。
                  if (drama.episodes > 0)
                    Flexible(
                      child: Text(
                        '全${drama.episodes}集',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.2,
                          color: Colors.white.withValues(alpha: 0.78),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 3,
      height: 3,
      margin: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.40),
      ),
    );
  }
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard({required this.drama, required this.onTap});

  final Drama drama;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SizedBox(
      width: 116,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              height: 148,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    PosterArtwork(drama: drama),
                    // 上游集数缺失（0）时隐藏角标。
                    if (drama.episodes > 0)
                      Positioned(
                        left: 7,
                        bottom: 7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.52),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '全${drama.episodes}集',
                            style: TextStyle(
                              fontSize: 8.5,
                              height: 1.1,
                              color: Colors.white.withValues(alpha: 0.92),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              drama.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${drama.category} · ${drama.ratingLabel}分',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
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

/// 「最近更新」的数据，横滑与分栏右栏共用同一份。
List<Drama> _recentUpdates(WidgetRef ref) =>
    ref.watch(newReleasesProvider('')).value ?? mockRecentUpdates;

/// 最近更新横滑：newReleases 真实数据，加载/失败回落 mock 过渡。
class _RecentUpdatesRow extends ConsumerWidget {
  const _RecentUpdatesRow({required this.horizontal});

  final double horizontal;

  /// 卡片高度：封面 148 + 两行文字。常规字号是原先的 198，
  /// 放大字号时跟着长高，文字不被裁掉。
  static double heightFor(BuildContext context) {
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    return math.max(
      198,
      148 + 7 + scaler.scale(12.5) * 1.3 + 2 + scaler.scale(10.5) * 1.25 + 4,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Drama> items = _recentUpdates(ref);
    return ListView.separated(
      // 分栏时这一行让位给右栏；记住横滑位置，合回单列时还在原处。
      key: const PageStorageKey<String>('home-recent-updates'),
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: horizontal),
      itemCount: items.length,
      separatorBuilder: (BuildContext _, int _) => const SizedBox(width: 11),
      itemBuilder: (BuildContext context, int index) {
        final Drama drama = items[index];
        return _UpdateCard(
          drama: drama,
          onTap: () => openDramaDetail(context, drama),
        );
      },
    );
  }
}

/// 首页顶部两栏的尺寸：[split] 定左右，两栏同高 [height]。
@immutable
class _TopPanes {
  const _TopPanes({required this.split, required this.height});

  final PaneSplit split;
  final double height;

  /// 分不了两栏时返回空：内容区不够宽，或右栏按轮播的高度放不下三行
  /// （矮窗如手机横屏、特大字号），那样的一栏不成其为一栏。
  static _TopPanes? resolve(
    BuildContext context, {
    required double contentWidth,
    required double margin,
  }) {
    if (!reflowsToTwoPanes(context, contentWidth)) {
      return null;
    }
    final PaneSplit split = paneSplit(
      context,
      width: contentWidth,
      margin: margin,
    );
    final double height = _HeroCarousel.heightFor(context, split.foldedLeading);
    if (_RecentUpdatesPane.rowsFor(context, height) <
        _RecentUpdatesPane.minRows) {
      return null;
    }
    return _TopPanes(split: split, height: height);
  }
}

/// 分栏右栏的「最近更新」：与底部横滑同一份数据，改成竖排紧凑列表。
/// 栏高放得下几行就显示前几条，其余走「查看更多」。
///
/// 横滑在页面最底下，加载时拿 mock 垫一下没人看见；这里在首屏，加载中
/// 改用骨架占位，免得先闪一批假数据再换掉。
class _RecentUpdatesPane extends ConsumerWidget {
  const _RecentUpdatesPane({super.key, required this.onMore});

  final VoidCallback onMore;

  static const double _headerGap = 10;
  static const double _rowGap = 10;
  static const int _maxRows = 5;

  /// 少于三行就不值得单开一栏。
  static const int minRows = 3;

  static int _rowsIn(double available, TextScaler scaler) =>
      ((available + _rowGap) / (DramaCompactTile.minExtent(scaler) + _rowGap))
          .floor()
          .clamp(0, _maxRows);

  /// 高 [height] 的一栏放得下几行；标题行的高度按字号估。
  static int rowsFor(BuildContext context, double height) {
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final double header =
        math.max(scaler.scale(17.5) * 1.25, scaler.scale(11.5) * 1.2 + 8) + 2;
    return _rowsIn(height - header - _headerGap, scaler);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Drama> items = _recentUpdates(ref);
    final AsyncValue<List<Drama>> async = ref.watch(newReleasesProvider(''));
    final bool loading = async.isLoading && !async.hasValue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionHeader(title: '最近更新', trailing: '查看更多', onTrailingTap: onMore),
        const SizedBox(height: _headerGap),
        Expanded(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final int rows = _rowsIn(
                constraints.maxHeight,
                MediaQuery.textScalerOf(context),
              );
              if (rows == 0) {
                return const SizedBox.shrink();
              }
              // 行高均分栏高：最后一行的封面底边正好与轮播底边对齐。
              final double extent =
                  (constraints.maxHeight - (rows - 1) * _rowGap) / rows;
              final int count = loading ? rows : math.min(rows, items.length);
              return Column(
                children: <Widget>[
                  for (int i = 0; i < count; i++) ...<Widget>[
                    if (i > 0) const SizedBox(height: _rowGap),
                    SizedBox(
                      height: extent,
                      child: loading
                          ? const _UpdateRowSkeleton()
                          : DramaCompactTile(
                              drama: items[i],
                              onTap: () => openDramaDetail(context, items[i]),
                            ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 右栏加载中的一行占位，形状与 [DramaCompactTile] 对应。
class _UpdateRowSkeleton extends StatelessWidget {
  const _UpdateRowSkeleton();

  @override
  Widget build(BuildContext context) {
    final Color base = context.colors.surfaceMuted;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(4),
      ),
    );
    return Row(
      children: <Widget>[
        AspectRatio(
          aspectRatio: 3 / 4,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            bar(120, 12),
            const SizedBox(height: 8),
            bar(84, 9),
          ],
        ),
      ],
    );
  }
}
