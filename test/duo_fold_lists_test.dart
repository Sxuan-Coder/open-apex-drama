// iPhone Duo 半折：追剧、榜单的双列列表分居折痕两侧。
//
// 判据来自 Apple HIG：半折时可点的内容不压折痕；网格保持外侧边距，只加宽
// 铰链处的间距，每张卡片完整落在一侧；开合时只动必须动的。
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
import 'package:apexduanju/screens/following_screen.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_pill_button.dart';
import 'package:apexduanju/widgets/duo_layout.dart';
import 'package:apexduanju/widgets/duo_tab_bar.dart';
import 'package:apexduanju/widgets/rank_entry_tile.dart';

const Size _innerLandscape = Size(951, 669);
const double _strip = 84;
const double _margin = 16;
const FakeViewPadding _stripRight = FakeViewPadding(right: _strip, bottom: 34);
const FakeViewPadding _stripLeft = FakeViewPadding(left: _strip, bottom: 34);
const FakeViewPadding _topBar = FakeViewPadding(top: 82, bottom: 34);

/// Apple 给出的折痕：内屏正中 40pt。
const Rect _crease = Rect.fromLTWH(455.5, 0, 40, 669);

const FoldableCapabilities _capabilities = FoldableCapabilities(
  supportLevel: FoldableSupportLevel.available,
  isFoldable: true,
  hingeApiPresent: true,
  regionApiPresent: true,
  angleUnitVerified: false,
  strategy: 'test',
);

/// 平放时折痕区域仍会上报，只是不生效。
const FoldableData _flat = FoldableData(
  capabilities: _capabilities,
  status: HingeStatus.fullyOpen,
  angleDegrees: 180,
  regions: <ReservedRegion>[
    ReservedRegion(
      kind: ReservedRegionKind.division,
      bounds: _crease,
      isActive: false,
    ),
  ],
  displayFeatures: <DisplayFeature>[],
);

/// 半折。区域数据比姿态晚到，[region] 为空即尚未到达。
FoldableData _halfFold({Rect? region = _crease}) => FoldableData(
  capabilities: _capabilities,
  status: HingeStatus.partiallyOpen,
  angleDegrees: 95,
  regions: <ReservedRegion>[
    if (region != null)
      ReservedRegion(
        kind: ReservedRegionKind.division,
        bounds: region,
        isActive: true,
      ),
  ],
  displayFeatures: const <DisplayFeature>[],
);

/// 姿态由它驱动：换值即开合，应用那棵树原样不动。
late ValueNotifier<FoldableData> _posture;

void _testIos(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(tester.view.reset);
    _posture = ValueNotifier<FoldableData>(_flat);
    addTearDown(_posture.dispose);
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
  WidgetTester tester,
  Size size,
  FakeViewPadding insets, {
  Widget home = const AppShell(),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = insets
    ..viewPadding = insets;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        continueWatchingProvider.overrideWithValue(_snapshots),
      ],
      child: ValueListenableBuilder<FoldableData>(
        valueListenable: _posture,
        builder: (BuildContext context, FoldableData data, Widget? child) =>
            DuoMediaQuery(data: data, child: child!),
        child: MaterialApp(theme: AppTheme.light, home: home),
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

Future<void> _setPosture(WidgetTester tester, FoldableData data) async {
  _posture.value = data;
  await tester.pumpAndSettle();
}

Future<void> _openFollowing(WidgetTester tester) async {
  final Finder stripItem = find.descendant(
    of: find.byType(DuoTabBar),
    matching: find.byWidgetPredicate(
      (Widget w) => w is Semantics && w.properties.label == '追剧',
    ),
  );
  // 内屏竖向没有竖栏，走底部导航。
  await tester.tap(
    stripItem.evaluate().isEmpty ? find.text('追剧').last : stripItem,
  );
  await _settle(tester);
}

Future<void> _openRank(WidgetTester tester) async {
  await tester.tap(find.byTooltip('榜单'));
  await _settle(tester);
}

/// 继续观看卡片的封面（整块可点）。
Finder get _covers => find.descendant(
  of: find.byType(FollowingScreen),
  matching: find.byType(AspectRatio),
);

Finder get _playButtons => find.descendant(
  of: find.byType(FollowingScreen),
  matching: find.byType(AppPillButton),
);

Finder get _rankTiles => find.byType(DramaRankTile);

Finder _scrollableIn(Type screen, Type list) => find
    .descendant(
      of: find.descendant(of: find.byType(screen), matching: find.byType(list)),
      matching: find.byType(Scrollable),
    )
    .first;

/// [of] 之内第一个带 State 的组件（水波纹等）：重建过就不再是同一个。
State _firstStateIn(WidgetTester tester, Finder of) => tester.state(
  find
      .descendant(
        of: of,
        matching: find.byElementPredicate((Element e) => e is StatefulElement),
      )
      .first,
);

List<Rect> _rects(WidgetTester tester, Finder finder) {
  expect(finder, findsWidgets);
  return <Rect>[
    for (final Element e in finder.evaluate())
      (e.renderObject! as RenderBox).localToGlobal(Offset.zero) &
          (e.renderObject! as RenderBox).size,
  ];
}

double _left(List<Rect> rects) =>
    rects.map((Rect r) => r.left).reduce((double a, double b) => a < b ? a : b);

double _right(List<Rect> rects) =>
    rects.map((Rect r) => r.right).reduce((double a, double b) => a > b ? a : b);

/// 两列分居 [crease] 两侧：没有一张压折痕，内侧贴着折痕，外侧边距与平放
/// 时的 [flat] 相同。
void _expectAstride(List<Rect> rects, List<Rect> flat, Rect crease) {
  final List<Rect> leading = <Rect>[
    for (final Rect r in rects)
      if (r.center.dx < crease.center.dx) r,
  ];
  final List<Rect> trailing = <Rect>[
    for (final Rect r in rects)
      if (r.center.dx > crease.center.dx) r,
  ];
  expect(leading, isNotEmpty);
  expect(trailing, isNotEmpty);
  for (final Rect r in leading) {
    expect(r.left, closeTo(_left(flat), 0.01), reason: '左边距不动 $r');
    expect(r.right, closeTo(crease.left, 0.01), reason: '左列止于折痕 $r');
  }
  for (final Rect r in trailing) {
    expect(r.left, closeTo(crease.right, 0.01), reason: '右列起于折痕 $r');
    expect(r.right, closeTo(_right(flat), 0.01), reason: '右边距不动 $r');
  }
}

/// 可点的小控件：整个落在折痕一侧即可。
void _expectClear(List<Rect> rects, Rect crease) {
  for (final Rect r in rects) {
    expect(
      r.right <= crease.left + 0.01 || r.left >= crease.right - 0.01,
      isTrue,
      reason: '$r 压在折痕 $crease 上',
    );
  }
}

/// 平放时的两列：等宽，间距 [gap] 在内容区正中。
void _expectEvenColumns(List<Rect> rects, double contentLeft, double gap) {
  const double content = 951 - _strip - _margin * 2;
  final double column = (content - gap) / 2;
  final double left = contentLeft + _margin;
  for (final Rect r in rects) {
    final bool first = r.left < left + 1;
    expect(r.left, closeTo(first ? left : left + column + gap, 0.01));
    expect(r.width, closeTo(column, 0.01));
  }
  expect(_right(rects), closeTo(left + content, 0.01));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  const Map<String, FakeViewPadding> sides = <String, FakeViewPadding>{
    '竖栏在右': _stripRight,
    '竖栏在左': _stripLeft,
  };
  // 实机上报的折痕可能比 40pt 宽，间距跟着它走。
  const Rect wideCrease = Rect.fromLTWH(449.5, 0, 52, 669);
  const Map<String, Rect?> regions = <String, Rect?>{
    '有区域数据': _crease,
    '区域数据未到': null,
    '折痕更宽': wideCrease,
  };

  group('内屏横向半折', () {
    sides.forEach((String side, FakeViewPadding insets) {
      regions.forEach((String label, Rect? region) {
        final Rect crease = region ?? _crease;

        _testIos('追剧 $side、$label：两列分居折痕两侧', (WidgetTester tester) async {
          await _pump(tester, _innerLandscape, insets);
          await _openFollowing(tester);
          final List<Rect> flat = _rects(tester, _covers);

          await _setPosture(tester, _halfFold(region: region));
          final List<Rect> covers = _rects(tester, _covers);
          _expectAstride(covers, flat, crease);
          _expectClear(_rects(tester, _playButtons), crease);
          // 两列不等宽，同一行的两张封面仍要一样高。
          expect(
            covers.map((Rect r) => (r.top, r.height.toStringAsFixed(2))).toSet(),
            hasLength(covers.map((Rect r) => r.top).toSet().length),
          );
        });

        _testIos('榜单 $side、$label：两列分居折痕两侧', (WidgetTester tester) async {
          await _pump(tester, _innerLandscape, insets);
          await _openRank(tester);
          final List<Rect> flat = _rects(tester, _rankTiles);

          await _setPosture(tester, _halfFold(region: region));
          _expectAstride(_rects(tester, _rankTiles), flat, crease);
        });
      });

      _testIos('榜单作为页签（已在内容窗格之内）$side：同样对准折痕', (
        WidgetTester tester,
      ) async {
        await _pump(
          tester,
          _innerLandscape,
          insets,
          home: const Scaffold(
            body: HorizontalInsetPane(child: RankScreen(showBack: false)),
          ),
        );
        final List<Rect> flat = _rects(tester, _rankTiles);

        await _setPosture(tester, _halfFold());
        _expectAstride(_rects(tester, _rankTiles), flat, _crease);
      });

      _testIos('追剧 平放 $side：两列等分，与适配前一致', (WidgetTester tester) async {
        await _pump(tester, _innerLandscape, insets);
        await _openFollowing(tester);
        final List<Rect> covers = _rects(tester, _covers);
        _expectEvenColumns(covers, insets.left, 16);
        for (final Rect r in covers) {
          expect(r.width / r.height, closeTo(1.48, 0.001));
        }
      });

      _testIos('榜单 平放 $side：两列等分，与适配前一致', (WidgetTester tester) async {
        await _pump(tester, _innerLandscape, insets);
        await _openRank(tester);
        _expectEvenColumns(_rects(tester, _rankTiles), insets.left, 18);
      });
    });

    _testIos('追剧：开合保留滚动位置与卡片状态，展平后复原', (WidgetTester tester) async {
      await _pump(tester, _innerLandscape, _stripRight);
      await _openFollowing(tester);
      final Finder scrollable = _scrollableIn(FollowingScreen, ListView);
      await tester.drag(scrollable, const Offset(0, -150));
      await tester.pumpAndSettle();
      final ScrollableState state = tester.state<ScrollableState>(scrollable);
      final double offset = state.position.pixels;
      expect(offset, greaterThan(100));
      final List<Rect> flat = _rects(tester, _covers);
      final Element card = _covers.evaluate().first;
      final State ink = _firstStateIn(tester, _covers.first);

      await _setPosture(tester, _halfFold());
      expect(_rects(tester, _covers), isNot(flat));
      expect(tester.state<ScrollableState>(scrollable), same(state));
      expect(state.position.pixels, offset);
      expect(_covers.evaluate().first, same(card));
      expect(ink.mounted, isTrue);

      await _setPosture(tester, _flat);
      expect(state.position.pixels, offset);
      expect(_covers.evaluate().first, same(card));
      expect(ink.mounted, isTrue);
      expect(_rects(tester, _covers), flat);
    });

    _testIos('榜单：开合保留滚动位置与条目状态，展平后复原', (WidgetTester tester) async {
      await _pump(tester, _innerLandscape, _stripRight);
      await _openRank(tester);
      final Finder scrollable = _scrollableIn(RankScreen, CustomScrollView);
      await tester.drag(scrollable, const Offset(0, -150));
      await tester.pumpAndSettle();
      final ScrollableState state = tester.state<ScrollableState>(scrollable);
      final double offset = state.position.pixels;
      expect(offset, greaterThan(100));
      final List<Rect> flat = _rects(tester, _rankTiles);
      final Element tile = _rankTiles.evaluate().first;
      final State ink = _firstStateIn(tester, _rankTiles.first);

      await _setPosture(tester, _halfFold());
      expect(_rects(tester, _rankTiles), isNot(flat));
      expect(tester.state<ScrollableState>(scrollable), same(state));
      expect(state.position.pixels, offset);
      expect(_rankTiles.evaluate().first, same(tile));
      expect(ink.mounted, isTrue);

      await _setPosture(tester, _flat);
      expect(state.position.pixels, offset);
      expect(_rankTiles.evaluate().first, same(tile));
      expect(ink.mounted, isTrue);
      expect(_rects(tester, _rankTiles), flat);
    });
  });

  group('其余窗口不受半折影响', () {
    // 外屏没有折痕；内屏竖向折痕是横的，不在两列之间。
    const Map<String, (Size, FakeViewPadding)> windows =
        <String, (Size, FakeViewPadding)>{
          '外屏竖向': (Size(466, 678), _stripRight),
          '外屏横向': (Size(678, 466), _stripRight),
          '内屏竖向': (Size(669, 951), _topBar),
        };
    windows.forEach((String name, (Size, FakeViewPadding) window) {
      _testIos('$name：追剧排法不变', (WidgetTester tester) async {
        await _pump(tester, window.$1, window.$2);
        await _openFollowing(tester);
        final List<Rect> covers = _rects(tester, _covers);
        await _setPosture(tester, _halfFold(region: null));
        expect(_rects(tester, _covers), covers);
      });

      _testIos('$name：榜单排法不变', (WidgetTester tester) async {
        await _pump(tester, window.$1, window.$2);
        await _openRank(tester);
        final List<Rect> tiles = _rects(tester, _rankTiles);
        await _setPosture(tester, _halfFold(region: null));
        expect(_rects(tester, _rankTiles), tiles);
      });
    });
  });
}

final List<WatchSnapshot> _snapshots = <WatchSnapshot>[
  for (final Drama drama in mockDramas.take(8))
    WatchSnapshot(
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
