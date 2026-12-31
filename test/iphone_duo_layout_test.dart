// iPhone Duo 适配回归：博客/iOS 27 尺寸表给出的全部窗口几何（pt）
// 外屏 466x678（横 678x466）、内屏 669x951（横 951x669）、iPhone 18 Pro 402x874、
// Pro Max 440x956，叠加 Duo 非对称安全区（外屏/内屏横向右 84 下 34，内屏竖向
// 上 82 下 34）。折叠/展开 = 同一用例内改窗口尺寸，跨 720 断点时七页状态不得丢。
import 'dart:async';
import 'dart:ui' show DisplayFeature, Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app.dart';
import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/duo_tab_bar.dart';

Future<void> _pump(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(
          MockPlaybackRepository(),
        ),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: home),
    ),
  );
  // mock 仓库带人为延迟，显式推进让异步数据落地。
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

void _useIos(WidgetTester tester, Size logical, FakeViewPadding insets) {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  // 断言失败也要复位，否则覆写会泄漏到后续用例。
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = logical * 3;
  tester.view.padding = insets;
  tester.view.viewPadding = insets;
}

/// 半折快照：内屏正中一条 40pt 宽、贯穿全高的折痕 division 区域。
FoldableData _halfFoldData() => const FoldableData(
  capabilities: FoldableCapabilities(
    supportLevel: FoldableSupportLevel.available,
    isFoldable: true,
    hingeApiPresent: true,
    regionApiPresent: true,
    angleUnitVerified: false,
    strategy: 'test',
  ),
  status: HingeStatus.partiallyOpen,
  angleDegrees: 95,
  regions: <ReservedRegion>[
    ReservedRegion(
      kind: ReservedRegionKind.division,
      bounds: Rect.fromLTWH(314.5, 0, 40, 951),
      isActive: true,
    ),
  ],
  displayFeatures: <DisplayFeature>[],
);

typedef _Geometry = (String name, Size size, FakeViewPadding insets);

const List<_Geometry> _geometries = <_Geometry>[
  (
    'Duo 外屏竖向 466x678',
    Size(466, 678),
    FakeViewPadding(right: 84 * 3, bottom: 34 * 3),
  ),
  (
    'Duo 外屏横向 678x466',
    Size(678, 466),
    FakeViewPadding(right: 84 * 3, bottom: 34 * 3),
  ),
  (
    'Duo 内屏竖向 669x951',
    Size(669, 951),
    FakeViewPadding(top: 82 * 3, bottom: 34 * 3),
  ),
  (
    'Duo 内屏横向 951x669',
    Size(951, 669),
    FakeViewPadding(right: 84 * 3, bottom: 34 * 3),
  ),
  ('iPhone 18 Pro 402x874', Size(402, 874), FakeViewPadding(bottom: 34 * 3)),
  (
    'iPhone 18 Pro Max 440x956',
    Size(440, 956),
    FakeViewPadding(bottom: 34 * 3),
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  for (final (String name, Size size, FakeViewPadding insets) in _geometries) {
    testWidgets('shell 五页签在 $name 不溢出', (WidgetTester tester) async {
      _useIos(tester, size, insets);
      addTearDown(tester.view.reset);
      await _pump(tester, const AppShell());
      // 五签（底部或竖排）没有榜单 / 最近更新；导航上有的签逐个点一遍。
      final Finder nav = find.byWidgetPredicate(
        (Widget w) => w is DuoTabBar || w is AppBottomNav,
      );
      expect(nav, findsOneWidget);
      for (final String label in <String>[
        '分类',
        '看剧',
        '榜单',
        '最近更新',
        '追剧',
        '我的',
        '首页',
      ]) {
        final Finder tab = find.descendant(
          of: nav,
          matching: find.byWidgetPredicate(
            (Widget w) => w is Semantics && w.properties.label == label,
          ),
        );
        if (tab.evaluate().isEmpty) {
          expect(label, anyOf('榜单', '最近更新'));
          continue;
        }
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$name/$label');
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final _Geometry geometry in _geometries.sublist(0, 4)) {
    final (String name, Size size, FakeViewPadding insets) = geometry;
    testWidgets('播放页在 $name 不溢出', (WidgetTester tester) async {
      _useIos(tester, size, insets);
      addTearDown(tester.view.reset);
      await _pump(tester, PlayerScreen(drama: mockHero));
      expect(tester.takeException(), isNull, reason: name);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('折叠展开跨 720 断点时首页状态与滚动位置保留', (
    WidgetTester tester,
  ) async {
    _useIos(
      tester,
      const Size(466, 678),
      FakeViewPadding(right: 84 * 3, bottom: 34 * 3),
    );
    addTearDown(tester.view.reset);
    await _pump(tester, const AppShell());
    await tester.drag(find.byType(HomeScreen), const Offset(0, -600));
    await tester.pumpAndSettle();
    final State<HomeScreen> before = tester.state(find.byType(HomeScreen));
    final ScrollableState scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final double pixelsBefore = scrollable.position.pixels;
    expect(pixelsBefore, greaterThan(0));

    // 展开到内屏横向（951 宽），再转内屏竖向（669 宽 → 底部栏）。
    tester.view.physicalSize = const Size(951, 669) * 3;
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(HomeScreen)), same(before));
    tester.view.physicalSize = const Size(669, 951) * 3;
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(HomeScreen)), same(before));
    final ScrollableState innerScrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final double pixelsInner = innerScrollable.position.pixels;

    // 合回外屏：状态不换人，位置停在内屏竖向时的钳后值（宽布局内容变短时
    // 框架会把位置钳到新范围，合回不会弹回原值，这与桌面缩放行为一致；
    // 修复前是重建回顶部 0）。
    tester.view.physicalSize = const Size(466, 678) * 3;
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(HomeScreen)), same(before));
    final ScrollableState restored = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(HomeScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(restored.position.pixels, closeTo(pixelsInner, 1));
    expect(pixelsInner, greaterThan(0));
    expect(pixelsBefore, greaterThan(0));
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  // 桥接必须经 ApexApp 同款的 builder 内 FoldableScope 发布：放到
  // MaterialApp 外面时框架的 MediaQueryData.fromView 只读
  // view.displayFeatures，发布值会被整层覆盖，弹层不再避痕。
  testWidgets('半折时折痕发布为 displayFeatures 且对话框被限制在半屏', (
    WidgetTester tester,
  ) async {
    _useIos(
      tester,
      const Size(669, 951),
      FakeViewPadding(top: 82 * 3, bottom: 34 * 3),
    );
    addTearDown(tester.view.reset);
    final StreamController<FoldableData> feed =
        StreamController<FoldableData>.broadcast();
    addTearDown(feed.close);
    late List<DisplayFeature> observed;
    await tester.pumpWidget(
      MaterialApp(
        builder: (BuildContext context, Widget? child) =>
            FoldableScope(debugData: feed.stream, child: child!),
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) {
              observed = MediaQuery.of(context).displayFeatures;
              return ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const AlertDialog(content: Text('x')),
                ),
                child: const Text('open'),
              );
            },
          ),
        ),
      ),
    );
    feed.add(_halfFoldData());
    await tester.pump();
    await tester.pump();
    expect(observed, hasLength(1));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final double dialogWidth = tester.getSize(find.byType(AlertDialog)).width;
    // 669 宽内屏被折痕竖劈，对话框只能落在半屏内（约 314pt 以内）。
    expect(dialogWidth, lessThan(330));
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  // 锁 ApexApp 本身的接线：上一条用例自建了 builder 布局，
  // 若有人把 FoldableScope 挪回 MaterialApp 外层它仍会绿；
  // 这里直接泵 ApexApp（iOS 覆写下）做结构断言，挪错位置即红。
  testWidgets('ApexApp 内 FoldableProvider 位于 MaterialApp 与 AppShell 之间', (
    WidgetTester tester,
  ) async {
    _useIos(
      tester,
      const Size(669, 951),
      FakeViewPadding(top: 82 * 3, bottom: 34 * 3),
    );
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: const ApexApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(MaterialApp),
        matching: find.byType(FoldableProvider),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(FoldableProvider),
        matching: find.byType(AppShell),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
