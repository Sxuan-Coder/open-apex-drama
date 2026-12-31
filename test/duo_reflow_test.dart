// iPhone Duo 内屏重排：宽内容区不再把手机单列拉宽，而是分成两栏。
//
// 判据来自 Apple HIG「Designing for iPhone Duo」：按可用宽度（紧凑 / 常规）
// 排版而不是按机型；内屏是「一栏熟悉的手机界面 + 多出来的一栏」；半折时两栏
// 各占折痕一侧，可点控件不落在折痕带里；平放与半折之间尽量少动；折叠、
// 展开、旋转都不丢状态。
import 'dart:ui' show DisplayFeature;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/download_providers.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/screens/downloads_screen.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/screens/following_screen.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/profile_screen.dart';
import 'package:apexduanju/screens/recent_updates_screen.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/services/download/download_store.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/app_pill_button.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/drama_compact_tile.dart';
import 'package:apexduanju/widgets/duo_tab_bar.dart';
import 'package:apexduanju/widgets/setting_tile.dart';

const Size _innerLandscape = Size(951, 669);
const Size _innerPortrait = Size(669, 951);
const Size _outerLandscape = Size(678, 466);
const Size _outerPortrait = Size(466, 678);
const Size _phonePortrait = Size(402, 874);
const Size _phoneLandscape = Size(874, 402);

const double _strip = 84;
const double _margin = 16;

/// 折痕带：内屏正中 40pt。
const double _foldStart = 455.5;
const double _foldEnd = 495.5;

/// 内屏横向内容区（扣掉竖栏）的右边界。
const double _contentRight = 951 - _strip;

const FakeViewPadding _side = FakeViewPadding(right: _strip, bottom: 34);

/// 各窗口的安全区：Duo 只有内屏竖向走顶部状态栏，其余姿态竖栏在右侧。
FakeViewPadding _insetsOf(Size size) {
  if (size == _innerPortrait) {
    return const FakeViewPadding(top: 82, bottom: 34);
  }
  if (size == _phonePortrait) {
    return const FakeViewPadding(top: 59, bottom: 34);
  }
  if (size == _phoneLandscape) {
    return const FakeViewPadding(left: 59, right: 59, bottom: 21);
  }
  return _side;
}

/// 单列（紧凑宽度）窗口：重排不应改变它们。
const Map<String, Size> _compactWindows = <String, Size>{
  '外屏竖向': _outerPortrait,
  '外屏横向': _outerLandscape,
  '内屏竖向': _innerPortrait,
  '普通手机竖屏': _phonePortrait,
};

void _resize(WidgetTester tester, Size size, {FakeViewPadding? insets}) {
  final FakeViewPadding value = insets ?? _insetsOf(size);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = value
    ..viewPadding = value;
}

const FoldableCapabilities _capabilities = FoldableCapabilities(
  supportLevel: FoldableSupportLevel.available,
  isFoldable: true,
  hingeApiPresent: true,
  regionApiPresent: true,
  angleUnitVerified: false,
  strategy: 'test',
);

const FoldableData _flat = FoldableData(
  capabilities: _capabilities,
  status: HingeStatus.unknown,
  angleDegrees: 180,
  regions: <ReservedRegion>[],
  displayFeatures: <DisplayFeature>[],
);

/// 半折：区域数据比姿态晚到，故分有无两种。
FoldableData _halfFold({bool withRegion = true}) => FoldableData(
  capabilities: _capabilities,
  status: HingeStatus.partiallyOpen,
  angleDegrees: 95,
  regions: <ReservedRegion>[
    if (withRegion)
      const ReservedRegion(
        kind: ReservedRegionKind.division,
        bounds: Rect.fromLTWH(_foldStart, 0, _foldEnd - _foldStart, 669),
        isActive: true,
      ),
  ],
  displayFeatures: const <DisplayFeature>[],
);

/// 折叠状态放在通知器里：换姿态只重建 DuoMediaQuery，整棵树不重挂。
final ValueNotifier<FoldableData> _fold = ValueNotifier<FoldableData>(_flat);

void _test(
  String name,
  Future<void> Function(WidgetTester tester) body, {
  TargetPlatform platform = TargetPlatform.iOS,
}) {
  testWidgets(name, (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(tester.view.reset);
    _fold.value = _flat;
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
  DownloadSnapshot downloads = const DownloadSnapshot(
    dramas: <DownloadedDrama>[],
  ),
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        // 真实实现走异步文件 IO，在 fake async 里永远不返回。
        downloadStoreProvider.overrideWith((Ref ref) async => downloads),
      ],
      child: ValueListenableBuilder<FoldableData>(
        valueListenable: _fold,
        builder: (BuildContext context, FoldableData data, Widget? child) =>
            DuoMediaQuery(data: data, child: child!),
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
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

Future<void> _setFold(WidgetTester tester, FoldableData data) async {
  _fold.value = data;
  await tester.pumpAndSettle();
}

/// 当前导航（竖排标签栏或底部栏）里的条目。
Finder _nav(String label) => find.descendant(
  of: find.byWidgetPredicate((Widget w) => w is DuoTabBar || w is AppBottomNav),
  matching: find.byWidgetPredicate(
    (Widget w) => w is Semantics && w.properties.label == label,
  ),
);

Future<void> _openProfile(WidgetTester tester) async {
  await tester.tap(_nav('我的'));
  await _settle(tester);
}

/// 首页轮播；看剧页也有 PageView，必须限定范围。
Finder get _carousel => find.descendant(
  of: find.byType(HomeScreen),
  matching: find.byType(PageView),
);

/// 双栏时右栏里的「最近更新」。
Finder get _pane => find.byKey(const ValueKey<String>('home-updates-pane'));

Finder get _paneRows =>
    find.descendant(of: _pane, matching: find.byType(DramaCompactTile));

/// 单列时页面底部的「最近更新」横滑。
Finder get _updatesRow =>
    find.byKey(const PageStorageKey<String>('home-recent-updates'));

ScrollableState _homeScroll(WidgetTester tester) => tester.state<ScrollableState>(
  find
      .descendant(
        of: find.byType(HomeScreen),
        matching: find.byType(Scrollable),
      )
      .first,
);

Future<void> _scrollHomeToEnd(WidgetTester tester) async {
  final ScrollPosition position = _homeScroll(tester).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
  // 懒加载的 sliver 进入视口后总高度才定下来，再贴一次底。
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
}

/// [within] 里与折痕带相交的可点控件；[above] 限定只看这条线以上的部分
/// （随页面滚动的内容不受折痕约束）。
List<String> _tappablesInFold(
  WidgetTester tester,
  Finder within, {
  double above = double.infinity,
}) {
  final List<String> hits = <String>[];
  for (final Element element in find
      .descendant(
        of: within,
        matching: find.byWidgetPredicate(
          (Widget w) =>
              (w is InkWell && w.onTap != null) ||
              (w is GestureDetector && w.onTap != null) ||
              w is PageView,
        ),
      )
      .evaluate()) {
    final RenderBox box = element.renderObject! as RenderBox;
    final Rect rect = box.localToGlobal(Offset.zero) & box.size;
    if (rect.top < above &&
        rect.right > _foldStart + 0.01 &&
        rect.left < _foldEnd - 0.01) {
      hits.add('${element.widget.runtimeType} → $rect');
    }
  }
  return hits;
}

/// 「我的」页左栏：头像行、统计与按钮；用整宽的按钮量栏的左右边界。
Finder get _starButton => find.ancestor(
  of: find.textContaining('点 Star'),
  matching: find.byType(AppPillButton),
);

Finder get _profileHeader => find.textContaining('ID: ');

/// 「我的」页里的文字；导航上也有同名标签，必须限定范围。
Finder _inProfile(String text) => find.descendant(
  of: find.byType(ProfileScreen, skipOffstage: false),
  matching: find.text(text, skipOffstage: false),
);

/// 「我的」页菜单面板（六个设置行的外框）。
Finder get _menu => find
    .ancestor(
      of: _inProfile('观看历史'),
      matching: find.byType(Material, skipOffstage: false),
    )
    .first;

const List<String> _menuTitles = <String>[
  '观看历史',
  '我的收藏',
  '榜单',
  '离线缓存',
  '意见反馈',
  '设置',
];

/// 四部已缓存的剧，够排出两行两栏。
final DownloadSnapshot _downloads = DownloadSnapshot(
  dramas: <DownloadedDrama>[
    for (int i = 1; i <= 4; i++)
      DownloadedDrama(
        id: 'd$i',
        title: '离线剧$i',
        coverSeed: const <int>[0xFF2B1E3A, 0xFF4B3560, 0xFF7A5C8F],
        episodes: <String, DownloadedEpisode>{
          for (int e = 1; e <= 2; e++)
            'd$i-e$e': DownloadedEpisode(
              episodeId: 'd$i-e$e',
              sizeBytes: 1 << 24,
              number: e,
            ),
        },
      ),
  ],
);

/// 下载页里第 [index] 部剧的卡片。
Finder _downloadCard(int index) => find
    .ancestor(of: find.text('离线剧$index'), matching: find.byType(Container))
    .first;

/// 搜索页热搜榜第 [rank] 名那一行。
Finder _hotRow(int rank) => find.byWidgetPredicate(
  (Widget w) =>
      w is Semantics &&
      (w.properties.label?.startsWith('热搜第$rank名') ?? false),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  group('首页', () {
    _test('内屏横向平放：轮播在左栏，最近更新进右栏，首屏同时可见', (
      WidgetTester tester,
    ) async {
      _resize(tester, _innerLandscape);
      await _pump(tester);
      expect(_carousel, findsOneWidget);
      expect(_pane, findsOneWidget);
      final Rect hero = tester.getRect(_carousel);
      final Rect pane = tester.getRect(_pane);
      expect(hero.left, _margin);
      expect(pane.right, closeTo(_contentRight - _margin, 0.5));
      expect(hero.right, lessThan(pane.left));
      // 两栏都得是手机形状的一栏，不是一条窄边栏。
      expect(hero.width, greaterThanOrEqualTo(320));
      expect(pane.width, greaterThanOrEqualTo(320));
      // 栏间距落在屏幕正中（折痕处），折起来时两栏才几乎不用动。
      expect((hero.right + pane.left) / 2, closeTo(951 / 2, 0.5));
      // 两栏等高、顶对齐，整块在首屏内。
      expect(pane.top, closeTo(hero.top, 0.5));
      expect(pane.bottom, closeTo(hero.bottom, 0.5));
      expect(pane.bottom, lessThan(_innerLandscape.height - 34));
      // 右栏是带标题和入口的紧凑列表。
      expect(
        find.descendant(of: _pane, matching: find.text('最近更新')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _pane, matching: find.text('查看更多')),
        findsOneWidget,
      );
      expect(_paneRows.evaluate().length, greaterThanOrEqualTo(3));
      for (final Element row in _paneRows.evaluate()) {
        final Rect rect = tester.getRect(find.byWidget(row.widget));
        expect(rect.left, greaterThanOrEqualTo(pane.left - 0.5));
        expect(rect.right, lessThanOrEqualTo(pane.right + 0.5));
        expect(rect.bottom, lessThanOrEqualTo(pane.bottom + 0.5));
      }
    });

    _test('内屏横向：最近更新只出现一次，下方网格仍是整宽偶数列', (
      WidgetTester tester,
    ) async {
      _resize(tester, _innerLandscape);
      await _pump(tester);
      expect(find.text('最近更新'), findsOneWidget);
      await _scrollHomeToEnd(tester);
      expect(_updatesRow, findsNothing);
      expect(find.text('最近更新').evaluate().length, lessThanOrEqualTo(1));
      final Map<double, List<Rect>> rows = <double, List<Rect>>{};
      for (final Element e in find.byType(DramaCard).evaluate()) {
        final Rect rect = tester.getRect(find.byWidget(e.widget));
        rows.putIfAbsent(rect.top, () => <Rect>[]).add(rect);
      }
      final List<Rect> row = rows.values.reduce(
        (List<Rect> a, List<Rect> b) => a.length >= b.length ? a : b,
      )..sort((Rect a, Rect b) => a.left.compareTo(b.left));
      expect(row.length.isEven, isTrue, reason: '${row.length} 列');
      expect(row.first.left, _margin);
      expect(row.last.right, closeTo(_contentRight - _margin, 0.5));
    });

    for (final bool withRegion in <bool>[true, false]) {
      _test('内屏横向半折（${withRegion ? '有' : '无'}区域数据）：两栏各在折痕一侧，折痕带里没有可点控件', (
        WidgetTester tester,
      ) async {
        _resize(tester, _innerLandscape);
        await _pump(tester);
        final Rect flatHero = tester.getRect(_carousel);
        final Rect flatPane = tester.getRect(_pane);
        final int flatRows = _paneRows.evaluate().length;
        final State<StatefulWidget> carouselState = tester.state(_carousel);

        await _setFold(tester, _halfFold(withRegion: withRegion));
        final Rect hero = tester.getRect(_carousel);
        final Rect pane = tester.getRect(_pane);
        expect(hero.left, _margin);
        expect(hero.right, lessThanOrEqualTo(_foldStart + 0.01));
        expect(pane.left, greaterThanOrEqualTo(_foldEnd - 0.01));
        expect(pane.right, closeTo(_contentRight - _margin, 0.5));
        expect(pane.top, closeTo(hero.top, 0.5));
        expect(pane.bottom, closeTo(hero.bottom, 0.5));
        // 首屏（顶栏 + 两栏）里可点的东西都不压折痕。
        expect(
          _tappablesInFold(
            tester,
            find.byType(HomeScreen),
            above: hero.bottom,
          ),
          isEmpty,
        );
        // 平放 ↔ 半折只挪必要的那一点：栏边最多让出半条折痕，行数不变。
        expect((hero.right - flatHero.right).abs(), lessThanOrEqualTo(12));
        expect((pane.left - flatPane.left).abs(), lessThanOrEqualTo(12));
        expect((hero.height - flatHero.height).abs(), lessThanOrEqualTo(12));
        expect(_paneRows.evaluate().length, flatRows);
        expect(tester.state(_carousel), same(carouselState));

        await _setFold(tester, _flat);
        expect(tester.getRect(_carousel), flatHero);
        expect(tester.getRect(_pane), flatPane);
      });
    }

    _compactWindows.forEach((String name, Size size) {
      _test('$name：保持单列，最近更新仍是页面底部的横滑', (
        WidgetTester tester,
      ) async {
        _resize(tester, size);
        await _pump(tester);
        final FakeViewPadding insets = _insetsOf(size);
        final double content =
            size.width - insets.left - insets.right - _margin * 2;
        expect(tester.getSize(_carousel).width, closeTo(content, 0.5));
        expect(_pane, findsNothing);
        expect(find.byType(DramaCompactTile), findsNothing);
        await _scrollHomeToEnd(tester);
        expect(_updatesRow, findsOneWidget);
        expect(find.text('最近更新'), findsOneWidget);
        expect(find.text('查看更多'), findsOneWidget);
      });
    });

    _test('外屏 → 内屏 → 半折 → 外屏：轮播页码与滚动位置都保留', (
      WidgetTester tester,
    ) async {
      double page() => tester.widget<PageView>(_carousel).controller!.page!;
      _resize(tester, _outerPortrait);
      await _pump(tester);
      await tester.drag(_carousel, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(page(), 1);
      await tester.drag(find.byType(HomeScreen), const Offset(0, -150));
      await tester.pumpAndSettle();
      final double pixels = _homeScroll(tester).position.pixels;
      expect(pixels, greaterThan(0));
      final State<HomeScreen> home = tester.state(find.byType(HomeScreen));
      final State<StatefulWidget> carousel = tester.state(_carousel);

      Future<void> expectKept(String step) async {
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(HomeScreen)), same(home), reason: step);
        expect(tester.state(_carousel), same(carousel), reason: step);
        expect(page(), 1, reason: step);
        expect(_homeScroll(tester).position.pixels, pixels, reason: step);
        expect(tester.takeException(), isNull, reason: step);
      }

      _resize(tester, _innerLandscape);
      await expectKept('展开到内屏');
      expect(_pane, findsOneWidget);
      _fold.value = _halfFold();
      await expectKept('半折');
      expect(_pane, findsOneWidget);
      _fold.value = _flat;
      _resize(tester, _innerPortrait);
      await expectKept('内屏竖向');
      expect(_pane, findsNothing);
      _resize(tester, _outerPortrait);
      await expectKept('合回外屏');
      expect(_pane, findsNothing);
    });

    _test('最近更新横滑的位置在展开再合上后还在', (WidgetTester tester) async {
      double offset() => tester
          .state<ScrollableState>(
            find.descendant(
              of: _updatesRow,
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels;
      _resize(tester, _outerPortrait);
      await _pump(tester);
      await _scrollHomeToEnd(tester);
      await tester.drag(_updatesRow, const Offset(-160, 0));
      await tester.pumpAndSettle();
      final double before = offset();
      expect(before, greaterThan(0));
      _resize(tester, _innerLandscape);
      await tester.pumpAndSettle();
      expect(_updatesRow, findsNothing);
      _resize(tester, _outerPortrait);
      await tester.pumpAndSettle();
      await _scrollHomeToEnd(tester);
      expect(offset(), before);
    });

    _test('右栏与横滑是同一份内容、同样的去向', (WidgetTester tester) async {
      _resize(tester, _outerPortrait);
      await _pump(tester);
      await _scrollHomeToEnd(tester);
      final List<Drama> updates = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      ).read(newReleasesProvider('')).value!;
      expect(updates.length, greaterThanOrEqualTo(3));
      expect(
        find.descendant(
          of: _updatesRow,
          matching: find.text(updates.first.title),
        ),
        findsOneWidget,
      );

      _resize(tester, _innerLandscape);
      await tester.pumpAndSettle();
      _homeScroll(tester).position.jumpTo(0);
      await tester.pumpAndSettle();
      final List<Drama> shown = <Drama>[
        for (final Element e in _paneRows.evaluate())
          (e.widget as DramaCompactTile).drama,
      ];
      // 右栏按高度只放得下前几条，顺序与横滑一致，其余走「查看更多」。
      expect(shown, updates.take(shown.length));
      expect(shown.length, greaterThanOrEqualTo(3));

      await tester.tap(_paneRows.first);
      await _settle(tester);
      expect(find.byType(DramaDetailScreen), findsOneWidget);
      await tester.tap(find.byTooltip('返回'));
      await _settle(tester);
      expect(find.byType(DramaDetailScreen), findsNothing);

      await tester.tap(
        find.descendant(of: _pane, matching: find.text('查看更多')),
      );
      await _settle(tester);
      expect(find.byType(RecentUpdatesScreen), findsOneWidget);
    });

    for (final double scale in <double>[1.3, 1.6, 2, 3]) {
      _test('内屏横向字号 $scale 倍：平放与半折都不溢出', (WidgetTester tester) async {
        _resize(tester, _innerLandscape);
        await _pump(tester, textScale: scale);
        expect(tester.takeException(), isNull);
        expect(_carousel, findsOneWidget);
        await _setFold(tester, _halfFold());
        expect(tester.takeException(), isNull);
        // 无论落在哪种排法，最近更新都还在页面上。
        if (_pane.evaluate().isEmpty) {
          await _scrollHomeToEnd(tester);
          expect(_updatesRow, findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }

    _test('反向横屏（竖栏在左）：两栏照样落在折痕两侧', (WidgetTester tester) async {
      _resize(
        tester,
        _innerLandscape,
        insets: const FakeViewPadding(left: _strip, bottom: 34),
      );
      await _pump(tester);
      Rect hero = tester.getRect(_carousel);
      Rect pane = tester.getRect(_pane);
      expect(hero.left, _strip + _margin);
      expect(pane.right, closeTo(951 - _margin, 0.5));
      expect((hero.right + pane.left) / 2, closeTo(951 / 2, 0.5));
      expect(_paneRows.evaluate().length, greaterThanOrEqualTo(3));
      await _setFold(tester, _halfFold());
      hero = tester.getRect(_carousel);
      pane = tester.getRect(_pane);
      expect(hero.left, _strip + _margin);
      expect(hero.right, lessThanOrEqualTo(_foldStart + 0.01));
      expect(pane.left, greaterThanOrEqualTo(_foldEnd - 0.01));
      expect(pane.right, closeTo(951 - _margin, 0.5));
      expect(_paneRows.evaluate().length, greaterThanOrEqualTo(3));
    });

    _test('外接键盘：方向键能从轮播走到右栏再走回来', (WidgetTester tester) async {
      _resize(tester, _innerLandscape);
      await _pump(tester);
      final Rect pane = tester.getRect(_pane);
      // 轮播卡片的 InkWell 自己的焦点节点（它里面的 MouseRegion 之上最近的那个）。
      Focus.of(
        tester.element(
          find
              .descendant(
                of: find.descendant(
                  of: _carousel,
                  matching: find.byType(InkWell),
                ),
                matching: find.byType(MouseRegion),
              )
              .first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final Rect first = FocusManager.instance.primaryFocus!.rect;
      expect(first.left, greaterThanOrEqualTo(pane.left - 0.5));
      expect(first.bottom, lessThanOrEqualTo(pane.bottom + 0.5));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final Rect next = FocusManager.instance.primaryFocus!.rect;
      expect(next.left, greaterThanOrEqualTo(pane.left - 0.5));
      expect(next.top, greaterThan(first.top));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus!.rect.right,
        lessThanOrEqualTo(tester.getRect(_carousel).right + 0.5),
      );
    });

    _test('iPad 横屏：不是 iPhone Duo，够宽也不重排，页面与原先一致', (
      WidgetTester tester,
    ) async {
      // iPad 上折痕插件报告的是「不是折叠设备」。
      _fold.value = FoldableData.unsupported;
      _resize(
        tester,
        const Size(1024, 768),
        insets: const FakeViewPadding(top: 24, bottom: 20),
      );
      await _pump(tester);
      expect(_carousel, findsOneWidget);
      expect(_pane, findsNothing);
      await _scrollHomeToEnd(tester);
      expect(_updatesRow, findsOneWidget);
    });

    for (final double width in <double>[720, 860, 1000, 1150, 1300]) {
      _test('桌面 ${width.toInt()} 宽：没有轮播，页面与原先一致', (
        WidgetTester tester,
      ) async {
        _resize(
          tester,
          Size(width, 800),
          insets: const FakeViewPadding(),
        );
        await _pump(tester);
        expect(_carousel, findsNothing);
        expect(_pane, findsNothing);
        await _scrollHomeToEnd(tester);
        expect(_updatesRow, findsOneWidget);
      }, platform: TargetPlatform.windows);
    }
  });

  // 被盖住的页面不参与布局：展开那一帧它按新的 MediaQuery 重建，手里却还
  // 是外屏的约束，照着算好的栏宽排会把右栏挤成一条。
  for (final String tab in <String>['首页', '我的']) {
    _test('$tab 被别的页面盖住时展开、半折、合上都不溢出，返回后是两栏', (
      WidgetTester tester,
    ) async {
      _resize(tester, _outerLandscape);
      await _pump(tester);
      await tester.tap(_nav(tab));
      await _settle(tester);
      final NavigatorState navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Center(child: Text('盖住'))),
        ),
      );
      await tester.pumpAndSettle();
      for (final Size size in <Size>[
        _innerLandscape,
        _outerPortrait,
        _innerLandscape,
      ]) {
        _resize(tester, size);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$size');
        // 溢出只在绘制时报，被盖住的页面不绘制，所以直接量右栏的宽度。
        final Finder trailing = tab == '首页'
            ? find.byKey(
                const ValueKey<String>('home-updates-pane'),
                skipOffstage: false,
              )
            : _menu;
        if (size == _innerLandscape) {
          expect(
            tester.getSize(trailing).width,
            greaterThanOrEqualTo(240),
            reason: '$size',
          );
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size');
      }
      _fold.value = _halfFold();
      await tester.pump();
      expect(tester.takeException(), isNull);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (tab == '首页') {
        expect(tester.getRect(_carousel).right, closeTo(_foldStart, 0.01));
        expect(tester.getRect(_pane).left, closeTo(_foldEnd, 0.01));
      } else {
        expect(tester.getRect(_starButton).right, closeTo(_foldStart, 0.01));
        expect(tester.getRect(_menu).left, closeTo(_foldEnd, 0.01));
      }
    });
  }

  group('我的', () {
    _test('内屏横向平放：身份、统计与按钮在左栏，菜单在右栏', (
      WidgetTester tester,
    ) async {
      _resize(tester, _innerLandscape);
      await _pump(tester);
      await _openProfile(tester);
      final Rect button = tester.getRect(_starButton);
      final Rect menu = tester.getRect(_menu);
      final Rect header = tester.getRect(_profileHeader);
      final Rect stats = tester.getRect(_inProfile('追剧'));
      expect(button.left, _margin);
      expect(menu.right, closeTo(_contentRight - _margin, 0.5));
      expect(button.right, lessThan(menu.left));
      expect((button.right + menu.left) / 2, closeTo(951 / 2, 0.5));
      expect(button.width, greaterThanOrEqualTo(320));
      expect(menu.width, greaterThanOrEqualTo(320));
      // 左栏自上而下：身份 → 统计 → 按钮；菜单与身份行顶对齐。
      expect(header.right, lessThan(menu.left));
      expect(stats.right, lessThan(menu.left));
      expect(stats.top, greaterThan(header.bottom));
      expect(button.top, greaterThan(stats.bottom));
      expect(menu.top, lessThan(header.top));
      expect(menu.top, lessThan(100));
      for (final String title in _menuTitles) {
        final Rect tile = tester.getRect(
          find.ancestor(
            of: _inProfile(title),
            matching: find.byType(SettingTile),
          ),
        );
        expect(tile.left, greaterThanOrEqualTo(menu.left - 0.5), reason: title);
        expect(tile.right, lessThanOrEqualTo(menu.right + 0.5), reason: title);
      }
      // 两栏底边对齐：按钮组贴在左栏底，版本号压在菜单面板的底边上。
      expect(
        tester.getRect(_inProfile('ApexDrama')).bottom,
        closeTo(menu.bottom, 0.5),
      );
      // 整页在首屏内，不用滚动。
      expect(button.bottom, lessThan(_innerLandscape.height - 34));
      expect(menu.bottom, lessThan(_innerLandscape.height - 34));
    });

    for (final bool withRegion in <bool>[true, false]) {
      _test('内屏横向半折（${withRegion ? '有' : '无'}区域数据）：两栏各在折痕一侧', (
        WidgetTester tester,
      ) async {
        _resize(tester, _innerLandscape);
        await _pump(tester);
        await _openProfile(tester);
        final Rect flatButton = tester.getRect(_starButton);
        final Rect flatMenu = tester.getRect(_menu);
        await _setFold(tester, _halfFold(withRegion: withRegion));
        final Rect button = tester.getRect(_starButton);
        final Rect menu = tester.getRect(_menu);
        expect(button.left, _margin);
        expect(button.right, lessThanOrEqualTo(_foldStart + 0.01));
        expect(menu.left, greaterThanOrEqualTo(_foldEnd - 0.01));
        expect(menu.right, closeTo(_contentRight - _margin, 0.5));
        expect(_tappablesInFold(tester, find.byType(ProfileScreen)), isEmpty);
        expect((button.right - flatButton.right).abs(), lessThanOrEqualTo(12));
        expect((menu.left - flatMenu.left).abs(), lessThanOrEqualTo(12));
        expect(button.top, flatButton.top);
        expect(menu.top, flatMenu.top);
      });
    }

    _compactWindows.forEach((String name, Size size) {
      _test('$name：保持居中单列', (WidgetTester tester) async {
        _resize(tester, size);
        await _pump(tester);
        await _openProfile(tester);
        final FakeViewPadding insets = _insetsOf(size);
        final double area = size.width - insets.left - insets.right;
        final Rect header = tester.getRect(_profileHeader);
        final Rect menu = tester.getRect(_menu);
        expect(menu.top, greaterThan(header.bottom));
        expect(menu.width, closeTo(area - _margin * 2 > 640 ? 640 : area - _margin * 2, 0.5));
        expect(menu.center.dx, closeTo(insets.left + area / 2, 0.5));
        await tester.scrollUntilVisible(
          _starButton,
          120,
          scrollable: find
              .descendant(
                of: find.byType(ProfileScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final Rect button = tester.getRect(_starButton);
        expect(button.width, closeTo(tester.getRect(_menu).width, 0.5));
        expect(button.top, greaterThan(tester.getRect(_menu).bottom));
      });
    });

    _test('外屏 → 内屏 → 半折 → 外屏：页面 State 不换，入口一个不少', (
      WidgetTester tester,
    ) async {
      _resize(tester, _outerPortrait);
      await _pump(tester);
      await _openProfile(tester);
      final State<ProfileScreen> state = tester.state(
        find.byType(ProfileScreen),
      );
      Future<void> expectSame(String step) async {
        await tester.pumpAndSettle();
        expect(
          tester.state(find.byType(ProfileScreen)),
          same(state),
          reason: step,
        );
        for (final String label in <String>[
          ..._menuTitles,
          '追剧',
          '收藏',
          '历史',
        ]) {
          expect(_inProfile(label), findsOneWidget, reason: '$step / $label');
        }
        expect(_profileHeader, findsOneWidget, reason: step);
        expect(
          find.textContaining('点 Star', skipOffstage: false),
          findsOneWidget,
          reason: step,
        );
        expect(tester.takeException(), isNull, reason: step);
      }

      await expectSame('外屏');
      _resize(tester, _innerLandscape);
      await expectSame('展开到内屏');
      _fold.value = _halfFold();
      await expectSame('半折');
      _fold.value = _flat;
      _resize(tester, _innerPortrait);
      await expectSame('内屏竖向');
      _resize(tester, _outerPortrait);
      await expectSame('合回外屏');
    });

    _test('双栏里的入口照常可用', (WidgetTester tester) async {
      _resize(tester, _innerLandscape);
      await _pump(tester);
      await _openProfile(tester);
      await tester.tap(_inProfile('历史'));
      await _settle(tester);
      expect(find.byType(FollowingScreen), findsOneWidget);
      await _openProfile(tester);
      await tester.tap(_inProfile('设置'));
      await _settle(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    _test('反向横屏（竖栏在左）：两栏照样落在折痕两侧', (WidgetTester tester) async {
      _resize(
        tester,
        _innerLandscape,
        insets: const FakeViewPadding(left: _strip, bottom: 34),
      );
      await _pump(tester);
      await _openProfile(tester);
      expect(tester.getRect(_starButton).left, _strip + _margin);
      expect(
        (tester.getRect(_starButton).right + tester.getRect(_menu).left) / 2,
        closeTo(951 / 2, 0.5),
      );
      await _setFold(tester, _halfFold());
      expect(
        tester.getRect(_starButton).right,
        lessThanOrEqualTo(_foldStart + 0.01),
      );
      expect(tester.getRect(_menu).left, greaterThanOrEqualTo(_foldEnd - 0.01));
      expect(tester.getRect(_menu).right, closeTo(951 - _margin, 0.5));
    });

    _test('方向键：左右键在两栏之间来回，上下键走完整栏', (WidgetTester tester) async {
      // 两栏只在 iPhone Duo 上有；接了键盘时焦点要能在两栏间走。
      _resize(tester, _innerLandscape);
      await _pump(tester);
      await _openProfile(tester);
      final Rect menu = tester.getRect(_menu);
      expect(
        menu.left,
        greaterThan(tester.getRect(_profileHeader).right),
        reason: '菜单在右栏',
      );
      Rect focused() => FocusManager.instance.primaryFocus!.rect;
      Focus.of(tester.element(_profileHeader)).requestFocus();
      await tester.pump();
      expect(focused().right, lessThan(menu.left));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(focused().left, greaterThanOrEqualTo(menu.left - 0.5));
      // 菜单六行，从第一行往下按五次到最后一行，每次都前进。
      double top = focused().top;
      for (int i = 0; i < _menuTitles.length - 1; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focused().top, greaterThan(top), reason: '第 ${i + 2} 行');
        expect(focused().left, greaterThanOrEqualTo(menu.left - 0.5));
        top = focused().top;
      }
      expect(focused().bottom, closeTo(menu.bottom, 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(focused().right, lessThan(menu.left));
      // 左栏自上而下：身份 → 统计 → 按钮。
      Focus.of(tester.element(_profileHeader)).requestFocus();
      await tester.pump();
      final List<double> tops = <double>[focused().top];
      for (int i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        if (focused().top > tops.last) {
          tops.add(focused().top);
        }
        expect(focused().right, lessThan(menu.left));
      }
      expect(tops.length, greaterThanOrEqualTo(3));
    });

    for (final double scale in <double>[1.3, 2, 3]) {
      _test('内屏横向字号 $scale 倍：平放与半折都不溢出', (WidgetTester tester) async {
        _resize(tester, _innerLandscape);
        await _pump(tester, textScale: scale);
        await _openProfile(tester);
        expect(tester.takeException(), isNull);
        await _setFold(tester, _halfFold());
        expect(tester.takeException(), isNull);
      });
    }

    for (final double width in <double>[720, 1000, 1300]) {
      _test('桌面 ${width.toInt()} 宽：仍是 640 居中单列', (
        WidgetTester tester,
      ) async {
        _resize(tester, Size(width, 800), insets: const FakeViewPadding());
        await _pump(
          tester,
          home: Scaffold(
            body: ProfileScreen(
              onOpenFollowing: (FollowingTab _) {},
              onOpenCategory: () {},
            ),
          ),
        );
        final Rect menu = tester.getRect(_menu);
        expect(menu.width, closeTo(640, 0.5));
        expect(menu.center.dx, closeTo(width / 2, 0.5));
        expect(menu.top, greaterThan(tester.getRect(_profileHeader).bottom));
      }, platform: TargetPlatform.windows);
    }
  });

  group('我的下载', () {
    Future<void> open(WidgetTester tester, Size size) async {
      _resize(tester, size);
      await _pump(
        tester,
        home: DownloadsScreen(onBrowse: () {}),
        downloads: _downloads,
      );
    }

    _test('内屏横向平放：卡片排成两栏，行优先', (WidgetTester tester) async {
      await open(tester, _innerLandscape);
      final List<Rect> cards = <Rect>[
        for (int i = 1; i <= 4; i++) tester.getRect(_downloadCard(i)),
      ];
      expect(cards[0].left, _margin);
      expect(cards[1].right, closeTo(_contentRight - _margin, 0.5));
      expect(cards[1].top, cards[0].top);
      expect((cards[0].right + cards[1].left) / 2, closeTo(951 / 2, 0.5));
      expect(cards[2].left, cards[0].left);
      // 卡片的 Container 含 12 的下外边距，上下两张的矩形首尾相接。
      expect(cards[2].top, greaterThanOrEqualTo(cards[0].bottom));
      expect(cards[3].left, cards[1].left);
      expect(cards[3].top, cards[2].top);
    });

    _test('内屏横向半折：两栏各在折痕一侧', (WidgetTester tester) async {
      await open(tester, _innerLandscape);
      await _setFold(tester, _halfFold());
      final Rect left = tester.getRect(_downloadCard(1));
      final Rect right = tester.getRect(_downloadCard(2));
      expect(left.right, lessThanOrEqualTo(_foldStart + 0.01));
      expect(right.left, greaterThanOrEqualTo(_foldEnd - 0.01));
      expect(right.right, closeTo(_contentRight - _margin, 0.5));
      expect(
        _tappablesInFold(tester, find.byType(DownloadsScreen)),
        isEmpty,
      );
    });

    _compactWindows.forEach((String name, Size size) {
      _test('$name：保持单列', (WidgetTester tester) async {
        await open(tester, size);
        final FakeViewPadding insets = _insetsOf(size);
        final Rect first = tester.getRect(_downloadCard(1));
        final Rect second = tester.getRect(_downloadCard(2));
        expect(
          first.width,
          closeTo(size.width - insets.left - insets.right - _margin * 2, 0.5),
        );
        expect(second.left, first.left);
        expect(second.top, greaterThanOrEqualTo(first.bottom));
      });
    });

    _test('展开的卡片在外屏 → 内屏 → 半折 → 外屏之间保持展开', (
      WidgetTester tester,
    ) async {
      await open(tester, _outerPortrait);
      await tester.tap(find.text('离线剧2'));
      await tester.pumpAndSettle();
      expect(find.text('第1集'), findsOneWidget);
      final State<StatefulWidget> card = tester.state(
        find
            .ancestor(
              of: find.text('离线剧2'),
              matching: find.byWidgetPredicate(
                (Widget w) => w is ConsumerStatefulWidget,
              ),
            )
            .first,
      );
      Future<void> expectKept(String step) async {
        await tester.pumpAndSettle();
        expect(find.text('第1集'), findsOneWidget, reason: step);
        expect(find.text('第2集'), findsOneWidget, reason: step);
        expect(
          tester.state(
            find
                .ancestor(
                  of: find.text('离线剧2'),
                  matching: find.byWidgetPredicate(
                    (Widget w) => w is ConsumerStatefulWidget,
                  ),
                )
                .first,
          ),
          same(card),
          reason: step,
        );
        expect(tester.takeException(), isNull, reason: step);
      }

      _resize(tester, _innerLandscape);
      await expectKept('展开到内屏');
      // 展开的是右栏那张：只推开右栏下面的，左栏不被撑高、也不留空洞。
      expect(
        tester.getRect(_downloadCard(1)).height,
        lessThan(tester.getRect(_downloadCard(2)).height),
      );
      expect(
        tester.getRect(_downloadCard(3)).top,
        tester.getRect(_downloadCard(1)).bottom,
      );
      expect(
        tester.getRect(_downloadCard(4)).top,
        tester.getRect(_downloadCard(2)).bottom,
      );
      expect(
        tester.getRect(_downloadCard(4)).left,
        tester.getRect(_downloadCard(2)).left,
      );
      _fold.value = _halfFold();
      await expectKept('半折');
      _fold.value = _flat;
      _resize(tester, _outerPortrait);
      await expectKept('合回外屏');
    });

    _test('列表滚动位置在外屏 → 内屏 → 外屏之间保留', (WidgetTester tester) async {
      _resize(tester, _outerLandscape);
      await _pump(
        tester,
        home: DownloadsScreen(onBrowse: () {}),
        downloads: DownloadSnapshot(
          dramas: <DownloadedDrama>[
            for (int i = 1; i <= 30; i++)
              DownloadedDrama(
                id: 'd$i',
                title: '离线剧$i',
                coverSeed: const <int>[0xFF2B1E3A, 0xFF4B3560, 0xFF7A5C8F],
                episodes: const <String, DownloadedEpisode>{},
              ),
          ],
        ),
      );
      ScrollPosition position() => tester
          .state<ScrollableState>(
            // 页签条自己也是个横向滚动条，只认竖向的列表。
            find.descendant(
              of: find.byType(DownloadsScreen),
              matching: find.byWidgetPredicate(
                (Widget w) =>
                    w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            ),
          )
          .position;
      position().jumpTo(240);
      await tester.pumpAndSettle();
      final ScrollPosition before = position();
      for (final Size size in <Size>[_innerLandscape, _outerLandscape]) {
        _resize(tester, size);
        await tester.pumpAndSettle();
        expect(position(), same(before), reason: '$size');
        expect(position().pixels, 240, reason: '$size');
      }
    });

    _test('内屏横向字号 2 倍不溢出', (WidgetTester tester) async {
      _resize(tester, _innerLandscape);
      await _pump(
        tester,
        home: DownloadsScreen(onBrowse: () {}),
        downloads: _downloads,
        textScale: 2,
      );
      await tester.tap(find.text('离线剧1'));
      await tester.pumpAndSettle();
      await _setFold(tester, _halfFold());
      expect(tester.takeException(), isNull);
    });
  });

  group('搜索', () {
    Future<void> open(WidgetTester tester, Size size) async {
      _resize(tester, size);
      await _pump(tester, home: const SearchScreen());
    }

    _test('内屏横向平放：热搜榜排成两栏，行优先', (WidgetTester tester) async {
      await open(tester, _innerLandscape);
      final Rect first = tester.getRect(_hotRow(1));
      final Rect second = tester.getRect(_hotRow(2));
      final Rect third = tester.getRect(_hotRow(3));
      expect(second.top, first.top);
      expect(first.right, lessThan(second.left));
      expect((first.right + second.left) / 2, closeTo(951 / 2, 0.5));
      expect(second.right, closeTo(_contentRight - _margin, 0.5));
      expect(third.left, first.left);
      expect(third.top, greaterThanOrEqualTo(first.bottom));
    });

    _test('内屏横向半折：热搜两栏各在折痕一侧', (WidgetTester tester) async {
      await open(tester, _innerLandscape);
      await _setFold(tester, _halfFold());
      expect(
        tester.getRect(_hotRow(1)).right,
        lessThanOrEqualTo(_foldStart + 0.01),
      );
      expect(
        tester.getRect(_hotRow(2)).left,
        greaterThanOrEqualTo(_foldEnd - 0.01),
      );
      expect(tester.takeException(), isNull);
    });

    _compactWindows.forEach((String name, Size size) {
      _test('$name：热搜榜保持单列', (WidgetTester tester) async {
        await open(tester, size);
        final Rect first = tester.getRect(_hotRow(1));
        final Rect second = tester.getRect(_hotRow(2));
        expect(second.left, first.left);
        expect(second.top, greaterThanOrEqualTo(first.bottom));
      });
    });

    _test('两栏里点热搜照常打开', (WidgetTester tester) async {
      await open(tester, _innerLandscape);
      await tester.tap(_hotRow(2));
      await _settle(tester);
      expect(_hotRow(1), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
