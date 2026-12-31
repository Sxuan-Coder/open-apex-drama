// iPhone Duo 外壳：竖排标签栏的位置、姿态切换保状态，以及桌面侧边栏的
// 宽度结算（内容区按扣掉侧边栏与安全区后的真实宽度排版）。
import 'dart:ui' show DisplayFeature;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/watch_providers.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/screens/category_screen.dart';
import 'package:apexduanju/screens/following_screen.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/profile_screen.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/screens/recent_updates_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/app_side_nav.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/duo_tab_bar.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';
import 'package:apexduanju/widgets/rank_entry_tile.dart';
import 'package:apexduanju/widgets/watch_feed_page.dart';

const Size _innerLandscape = Size(951, 669);
const Size _innerPortrait = Size(669, 951);
const Size _outerLandscape = Size(678, 466);
const Size _outerPortrait = Size(466, 678);
const double _strip = 84;

const FoldableData _duoFlat = FoldableData(
  capabilities: FoldableCapabilities(
    supportLevel: FoldableSupportLevel.available,
    isFoldable: true,
    hingeApiPresent: true,
    regionApiPresent: true,
    angleUnitVerified: false,
    strategy: 'test',
  ),
  status: HingeStatus.fullyOpen,
  angleDegrees: 180,
  regions: <ReservedRegion>[],
  displayFeatures: <DisplayFeature>[],
);

const FakeViewPadding _side = FakeViewPadding(right: _strip, bottom: 34);
const FakeViewPadding _top = FakeViewPadding(top: 82, bottom: 34);

const Map<String, Size> _stripPoses = <String, Size>{
  '内屏横向': _innerLandscape,
  '外屏横向': _outerLandscape,
  '外屏竖向': _outerPortrait,
};

void _resize(WidgetTester tester, Size size, {FakeViewPadding? insets}) {
  final FakeViewPadding value =
      insets ?? (size == _innerPortrait ? _top : _side);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = value
    ..viewPadding = value;
}

void _testIos(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(tester.view.reset);
    try {
      await body(tester);
      // 看剧页的诊断日志带落盘防抖，走完再收尾，否则报 pending timer。
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

Future<void> _pump(
  WidgetTester tester, {
  Widget home = const AppShell(),
  double textScale = 1,
  List<WatchSnapshot>? continueWatching,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        if (continueWatching != null)
          continueWatchingProvider.overrideWithValue(continueWatching),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        builder: (BuildContext context, Widget? child) => DuoMediaQuery(
          data: _duoFlat,
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
        home: home,
      ),
    ),
  );
  await _settle(tester);
}

/// mock 仓库带人为延迟，显式推进让异步数据落地。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

/// 标签栏里各条目的语义标签，按竖直顺序。
List<Semantics> _items(WidgetTester tester) => tester
    .widgetList<Semantics>(
      find.descendant(
        of: find.byType(DuoTabBar),
        matching: find.byWidgetPredicate(
          (Widget w) => w is Semantics && w.properties.button == true,
        ),
      ),
    )
    .toList();

Finder _item(String label) => find.descendant(
  of: find.byType(DuoTabBar),
  matching: find.byWidgetPredicate(
    (Widget w) => w is Semantics && w.properties.label == label,
  ),
);

/// 首页轮播；看剧页也有 PageView，必须限定范围。
Finder get _carousel => find.descendant(
  of: find.byType(HomeScreen),
  matching: find.byType(PageView),
);

/// 同一行（纵坐标相同）的卡片数。
int _columnsOf(WidgetTester tester, Finder cards) {
  final Map<double, int> rows = <double, int>{};
  for (final Element e in cards.evaluate()) {
    final double y = tester.getTopLeft(find.byWidget(e.widget)).dy;
    rows[y] = (rows[y] ?? 0) + 1;
  }
  return rows.values.reduce((int a, int b) => a > b ? a : b);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  group('竖排标签栏', () {
    _stripPoses.forEach((String name, Size size) {
      _testIos('$name：在竖栏内、状态区下方并贴底', (WidgetTester tester) async {
        _resize(tester, size);
        await _pump(tester);
        expect(find.byType(AppSideNav), findsNothing);
        expect(find.byType(AppBottomNav), findsNothing);
        final Rect bar = tester.getRect(find.byType(DuoTabBar));
        expect(bar.left, greaterThanOrEqualTo(size.width - _strip));
        expect(bar.right, lessThanOrEqualTo(size.width));
        expect(bar.top, greaterThanOrEqualTo(170), reason: '没有区域数据时');
        // 下沿停在主屏幕指示条（底部安全区 34）之上，与系统竖栏一致。
        expect(bar.bottom, closeTo(size.height - 34, 0.5));
      });

      _testIos('$name：目的地与底部导航一致，点击切页', (WidgetTester tester) async {
        _resize(tester, size);
        await _pump(tester);
        expect(
          _items(tester).map((Semantics s) => s.properties.label),
          AppBottomNav.entries.map((AppNavEntry e) => e.label),
        );
        const Map<String, Type> pages = <String, Type>{
          '分类': CategoryScreen,
          '看剧': WatchFeedScreen,
          '追剧': FollowingScreen,
          '我的': ProfileScreen,
          '首页': HomeScreen,
        };
        for (final MapEntry<String, Type> page in pages.entries) {
          expect(
            tester.getSize(_item(page.key)).shortestSide,
            greaterThanOrEqualTo(44),
          );
          await tester.tap(_item(page.key));
          await _settle(tester);
          expect(find.byType(page.value), findsOneWidget, reason: page.key);
          expect(
            _items(tester)
                .where((Semantics s) => s.properties.selected ?? false)
                .map((Semantics s) => s.properties.label),
            <String>[page.key],
          );
        }
      });

      _testIos('$name：最大字号不溢出', (WidgetTester tester) async {
        _resize(tester, size);
        await _pump(tester, home: Scaffold(
          body: Center(
            child: SizedBox(
              width: _strip,
              height: size.height - 194,
              child: Center(child: DuoTabBar(index: 0, onChanged: (_) {})),
            ),
          ),
        ), textScale: 3);
        expect(_items(tester), hasLength(5));
      });
    });

    _testIos('外屏横向只剩图标，标签走 Tooltip；内屏横向带文字', (
      WidgetTester tester,
    ) async {
      final Finder labels = find.descendant(
        of: find.byType(DuoTabBar),
        matching: find.byType(Text),
      );
      _resize(tester, _outerLandscape);
      await _pump(tester);
      expect(labels, findsNothing);
      expect(
        find.descendant(
          of: find.byType(DuoTabBar),
          matching: find.byTooltip('分类'),
        ),
        findsOneWidget,
      );
      _resize(tester, _innerLandscape);
      await tester.pumpAndSettle();
      expect(labels, findsNWidgets(5));
    });

    _testIos('高度装不下五个图标时滚动而不溢出', (WidgetTester tester) async {
      _resize(tester, _outerLandscape);
      await _pump(
        tester,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: 150,
              width: _strip,
              child: DuoTabBar(index: 0, onChanged: (_) {}),
            ),
          ),
        ),
      );
      await tester.ensureVisible(_item('我的'));
      expect(_items(tester), hasLength(5));
    });

    _testIos('内屏竖向保持底部横栏', (WidgetTester tester) async {
      _resize(tester, _innerPortrait);
      await _pump(tester);
      expect(find.byType(AppBottomNav), findsOneWidget);
      expect(find.byType(DuoTabBar), findsNothing);
    });
  });

  _testIos('外屏竖向 → 内屏横向 → 内屏竖向：七页 State 与滚动位置都保留', (
    WidgetTester tester,
  ) async {
    const List<Type> pages = <Type>[
      HomeScreen,
      CategoryScreen,
      WatchFeedScreen,
      RankScreen,
      RecentUpdatesScreen,
      FollowingScreen,
      ProfileScreen,
    ];
    List<Element> elements() => <Element>[
      for (final Type page in pages)
        find.byType(page, skipOffstage: false).evaluate().single,
    ];
    double offset() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(HomeScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .pixels;
    _resize(tester, _outerPortrait);
    await _pump(tester);
    await tester.drag(find.byType(HomeScreen), const Offset(0, -200));
    await tester.pumpAndSettle();
    final List<Element> before = elements();
    final double pixels = offset();
    expect(pixels, greaterThan(0));
    for (final Size size in <Size>[_innerLandscape, _innerPortrait]) {
      _resize(tester, size);
      await tester.pumpAndSettle();
      expect(elements(), before, reason: '$size');
      expect(offset(), pixels, reason: '$size');
    }
  });

  group('首页轮播', () {
    <Size, double>{
      // 内屏横向顶部分两栏：轮播只占折痕左边的半屏（让出半条折痕与边距）。
      _innerLandscape: (951 / 2 - 20 - 16) / 1.30,
      _outerLandscape: 466 * 0.55,
      // 够不到上限的窗口维持 1.30 比例。
      _outerPortrait: (466 - _strip - 32) / 1.30,
      _innerPortrait: (669 - 32) / 1.30,
    }.forEach((Size size, double height) {
      _testIos('$size 高 ${height.toStringAsFixed(1)}', (
        WidgetTester tester,
      ) async {
        _resize(tester, size);
        await _pump(tester);
        expect(tester.getSize(_carousel).height, closeTo(height, 0.5));
      });
    });

    _testIos('外屏横向大字号标题不溢出', (WidgetTester tester) async {
      _resize(tester, _outerLandscape);
      await _pump(tester, home: const Scaffold(body: HomeScreen()), textScale: 1.6);
      expect(_carousel, findsOneWidget);
    });
  });

  group('看剧页', () {
    _stripPoses.forEach((String name, Size size) {
      _testIos('$name：画面铺满全窗，按钮不进竖栏', (WidgetTester tester) async {
        _resize(tester, size);
        await _pump(tester);
        await tester.tap(_item('看剧'));
        await _settle(tester);
        expect(tester.getRect(find.byType(WatchFeedPage)), Offset.zero & size);
        final double limit = size.width - _strip;
        for (final Finder control in <Finder>[
          find.text('看全集'),
          find.byTooltip('换一批'),
          find.byTooltip('静音'),
        ]) {
          expect(tester.getRect(control).right, lessThanOrEqualTo(limit));
        }
        expect(
          tester.getRect(find.text('看全集')).bottom,
          lessThanOrEqualTo(size.height - 34),
        );
      });
    });
  });

  group('列数', () {
    <Size, int>{
      _innerLandscape: 4,
      _innerPortrait: 4,
      _outerLandscape: 3,
      _outerPortrait: 3,
    }.forEach((Size size, int columns) {
      _testIos('$size 首页与分类 $columns 列、海报 3:4', (
        WidgetTester tester,
      ) async {
        _resize(tester, size);
        await _pump(tester);
        for (final String tab in <String>['首页', '分类']) {
          await tester.tap(
            size == _innerPortrait ? find.text(tab).last : _item(tab),
          );
          await _settle(tester);
          await tester.drag(
            find.byType(CustomScrollView).last,
            const Offset(0, -300),
          );
          await tester.pumpAndSettle();
          expect(_columnsOf(tester, find.byType(DramaCard)), columns);
          final Size poster = tester.getSize(
            find
                .descendant(
                  of: find.byType(DramaCard),
                  matching: find.byType(PosterArtwork),
                )
                .first,
          );
          expect(poster.width / poster.height, inInclusiveRange(0.64, 0.82));
        }
      });
    });

    <Size, int>{
      _innerLandscape: 2,
      _innerPortrait: 1,
      _outerLandscape: 2,
      _outerPortrait: 1,
    }.forEach((Size size, int columns) {
      _testIos('$size 继续观看 $columns 列', (WidgetTester tester) async {
        _resize(tester, size);
        await _pump(tester, continueWatching: _snapshots());
        await tester.tap(
          size == _innerPortrait ? find.text('追剧').last : _item('追剧'),
        );
        await _settle(tester);
        expect(
          _columnsOf(tester, find.byType(AspectRatio)),
          columns,
        );
      });
    });
  });

  group('榜单 / 最近更新作为路由', () {
    _stripPoses.forEach((String name, Size size) {
      _testIos('$name：首页入口 push，返回键在竖栏、内容让开', (
        WidgetTester tester,
      ) async {
        _resize(tester, size);
        await _pump(tester);
        await tester.tap(find.byTooltip('榜单'));
        await _settle(tester);
        final double limit = size.width - _strip;
        final Rect back = tester.getRect(find.byTooltip('返回'));
        expect(back.left, greaterThanOrEqualTo(limit));
        expect(back.top, greaterThanOrEqualTo(170));
        final Finder tiles = find.byType(DramaRankTile);
        expect(tiles, findsWidgets);
        for (final Element e in tiles.evaluate()) {
          expect(
            tester.getRect(find.byWidget(e.widget)).right,
            lessThanOrEqualTo(limit),
          );
        }
        expect(_columnsOf(tester, tiles), size == _innerLandscape ? 2 : 1);
        await tester.tap(find.byTooltip('返回'));
        await _settle(tester);
        expect(find.byType(RankScreen), findsNothing);
      });

      _testIos('$name：最近更新网格不进竖栏', (WidgetTester tester) async {
        _resize(tester, size);
        await _pump(tester, home: const RecentUpdatesScreen());
        final double limit = size.width - _strip;
        expect(
          tester.getRect(find.byTooltip('返回')).left,
          greaterThanOrEqualTo(limit),
        );
        final Finder cards = find.byType(DramaCard);
        expect(cards, findsWidgets);
        for (final Element e in cards.evaluate()) {
          expect(
            tester.getRect(find.byWidget(e.widget)).right,
            lessThanOrEqualTo(limit),
          );
        }
      });
    });
  });

  group('侧边栏宽度结算', () {
    double pageWidth(WidgetTester tester, Type page) => MediaQuery.sizeOf(
      tester.element(find.byType(page, skipOffstage: false)),
    ).width;

    testWidgets('桌面：侧边栏立即收起，内容按实际宽度排版且不逐帧重建', (
      WidgetTester tester,
    ) async {
      _resize(
        tester,
        const Size(1000, 800),
        insets: FakeViewPadding.zero,
      );
      addTearDown(tester.view.reset);
      await _pump(tester);
      expect(find.byType(AppSideNav), findsOneWidget);
      expect(pageWidth(tester, HomeScreen), 1000 - AppSideNav.width);
      expect(pageWidth(tester, WatchFeedScreen), 1000 - AppSideNav.width);

      await tester.tap(
        find.byIcon(Icons.keyboard_double_arrow_left_rounded),
      );
      await tester.pump();
      expect(pageWidth(tester, HomeScreen), 1000 - AppSideNav.collapsedWidth);
      expect(
        tester.getSize(find.byType(AppSideNav)).width,
        AppSideNav.collapsedWidth,
      );
      // 本地侧栏直接切到目标宽度，后续帧不再触发内容重建。
      final Widget grid = tester.widget(
        find
            .descendant(
              of: find.byType(HomeScreen),
              matching: find.byType(CustomScrollView),
            )
            .first,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.getSize(find.byType(AppSideNav)).width,
        AppSideNav.collapsedWidth,
      );
      expect(
        tester.widget(
          find
              .descendant(
                of: find.byType(HomeScreen),
                matching: find.byType(CustomScrollView),
              )
              .first,
        ),
        same(grid),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byIcon(Icons.keyboard_double_arrow_right_rounded),
      );
      await tester.pump();
      expect(tester.getSize(find.byType(AppSideNav)).width, AppSideNav.width);
      expect(pageWidth(tester, HomeScreen), 1000 - AppSideNav.width);
      await tester.pumpAndSettle();
    });

    _testIos('普通 iPhone 横屏：侧边栏含左刘海，右侧由内容让', (
      WidgetTester tester,
    ) async {
      const Size window = Size(874, 402);
      _resize(
        tester,
        window,
        insets: const FakeViewPadding(left: 59, right: 59, bottom: 21),
      );
      await _pump(tester);
      const double nav = AppSideNav.width + 59;
      expect(tester.getSize(find.byType(AppSideNav)).width, nav);
      expect(pageWidth(tester, HomeScreen), window.width - nav - 59);
      final Rect home = tester.getRect(find.byType(HomeScreen));
      expect(home.left, nav);
      expect(home.right, window.width - 59);
      // 条目区不替右侧刘海让位，仍使用完整的侧栏宽度。
      expect(
        tester
            .getSize(
              find
                  .ancestor(
                    of: find.descendant(
                      of: find.byType(AppSideNav),
                      matching: find.text('首页'),
                    ),
                    matching: find.byType(InkWell),
                  )
                  .first,
            )
            .width,
        greaterThan(150),
      );
    });

    testWidgets('有侧边栏时首页与分类宽度和海报比例不依赖列数策略', (
      WidgetTester tester,
    ) async {
      addTearDown(tester.view.reset);
      for (final Size window in <Size>[
        const Size(1080, 720),
        const Size(800, 600),
        const Size(1000, 800),
      ]) {
        _resize(tester, window, insets: FakeViewPadding.zero);
        await _pump(tester);
        for (int pass = 0; pass < 2; pass++) {
          if (pass == 1) {
            await tester.tap(
              find.byIcon(Icons.keyboard_double_arrow_left_rounded),
            );
            await tester.pumpAndSettle();
          }
          for (final (int index, String label, Finder page) in <(int, String, Finder)>[
            (0, '首页', find.byType(HomeScreen)),
            (1, '分类', find.byType(CategoryScreen)),
          ]) {
            final Finder navItem = find
                .descendant(
                  of: find.byType(AppSideNav),
                  matching: find.byType(InkWell),
                )
                .at(index);
            await tester.ensureVisible(navItem);
            await tester.pumpAndSettle();
            await tester.tap(navItem);
            await _settle(tester);
            _expectUnsquashedPage(tester, page, label: label, window: window);
          }
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      }
    });
  });

  group('其它设备的榜单 / 最近更新入口', () {
    testWidgets('有侧边栏时榜单直接切页签，不 push', (WidgetTester tester) async {
      _resize(
        tester,
        const Size(1000, 800),
        insets: FakeViewPadding.zero,
      );
      addTearDown(tester.view.reset);
      await _pump(tester);
      await tester.tap(find.byTooltip('榜单'));
      await _settle(tester);
      expect(find.byType(RankScreen), findsOneWidget);
      expect(find.byTooltip('返回'), findsNothing);
    });

    testWidgets('普通手机竖屏：首页入口走 push 带返回键，不切入底栏没有的页签', (
      WidgetTester tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      _resize(
        tester,
        const Size(400, 800),
        insets: const FakeViewPadding(top: 24),
      );
      addTearDown(tester.view.reset);
      try {
        await _pump(tester);
        await tester.tap(find.byTooltip('榜单'));
        await _settle(tester);
        final Finder rank = find.byType(RankScreen);
        expect(rank, findsOneWidget);
        expect(tester.widget<RankScreen>(rank).showBack, isTrue);
        expect(
          find.descendant(of: rank, matching: find.byTooltip('返回')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<AppBottomNav>(
                find.byType(AppBottomNav, skipOffstage: false),
              )
              .index,
          0,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}

void _expectUnsquashedPage(
  WidgetTester tester,
  Finder page, {
  required String label,
  required Size window,
}) {
  expect(page, findsOneWidget);
  final double logicalWidth = MediaQuery.sizeOf(tester.element(page)).width;
  final double physicalWidth = tester.getSize(page).width;
  expect(
    logicalWidth,
    closeTo(physicalWidth, 0.01),
    reason: '${window.width}x${window.height} $label 的 MediaQuery 宽度应等于实际排版宽度',
  );

  // 只约束海报不被横向压扁的比例区间，不限定网格具体列数。
  final Finder posters = find.descendant(
    of: page,
    matching: find.descendant(
      of: find.byType(DramaCard),
      matching: find.byType(PosterArtwork),
    ),
  );
  expect(posters, findsWidgets);
  final int count = posters.evaluate().length;
  for (int i = 0; i < count; i++) {
    final Size poster = tester.getSize(posters.at(i));
    if (poster.width == 0 || poster.height == 0) continue;
    expect(
      poster.width / poster.height,
      inInclusiveRange(0.64, 0.82),
      reason: '${window.width}x${window.height} $label 海报不应被压扁',
    );
  }
}

List<WatchSnapshot> _snapshots() => <WatchSnapshot>[
  for (final Drama drama in mockDramas.take(4)) WatchSnapshot(
      seriesId: drama.id,
      title: drama.title,
      category: drama.category,
      kind: drama.kind,
      episodes: drama.episodes,
      coverColorsSeed: drama.title,
      lastEpisodeNumber: 3,
      progressSeconds: 30,
      durationSeconds: 90,
    ),
];
