// iPhone Duo 竖栏被挤压时的表现：别的应用的实时活动把灵动岛撑高（状态区
// 170 → 250）、键盘弹起、画中画把窗口压矮。控件要么等比压缩，要么退回横向
// 栏，不能被裁掉或点不到。
import 'dart:ui' show DisplayFeature;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/screens/profile_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/duo_fold.dart';
import 'package:apexduanju/widgets/duo_layout.dart';
import 'package:apexduanju/widgets/duo_tab_bar.dart';
import 'package:apexduanju/widgets/page_header.dart';

const Size _outerLandscape = Size(678, 466);
const Size _outerPortrait = Size(466, 678);
const double _strip = 84;
const FakeViewPadding _side = FakeViewPadding(right: _strip, bottom: 34);

/// 外屏合拢态；[statusHeight] 是竖栏顶部状态区（含灵动岛）的高度。
FoldableData _closed(Size window, double statusHeight) => FoldableData(
  capabilities: const FoldableCapabilities(
    supportLevel: FoldableSupportLevel.available,
    isFoldable: true,
    hingeApiPresent: true,
    regionApiPresent: true,
    angleUnitVerified: false,
    strategy: 'test',
  ),
  status: HingeStatus.closed,
  angleDegrees: 0,
  regions: <ReservedRegion>[
    ReservedRegion(
      kind: ReservedRegionKind.occlusion,
      bounds: Rect.fromLTWH(window.width - _strip, 0, _strip, statusHeight),
      isActive: true,
    ),
  ],
  displayFeatures: const <DisplayFeature>[],
);

void _useWindow(WidgetTester tester, Size size, {double keyboard = 0}) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = _side
    ..viewPadding = _side
    ..viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
}

Future<void> _pumpApp(
  WidgetTester tester,
  Widget home, {
  FoldableData? fold,
}) async {
  final Widget app = MaterialApp(theme: AppTheme.light, home: home);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
      ],
      child: fold == null ? app : DuoMediaQuery(data: fold, child: app),
    ),
  );
  // mock 仓库带人为延迟。
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

Finder _tab(String label) => find.descendant(
  of: find.byType(DuoTabBar),
  matching: find.byWidgetPredicate(
    (Widget w) => w is Semantics && w.properties.label == label,
  ),
);

/// 平台覆写必须在用例体结束前复位，放 tearDown 里框架会先报错。
void _testIos(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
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

void main() {
  group('duoStripInsets', () {
    const DuoPose pose = DuoPose(onLeft: false, stripWidth: _strip);

    test('下沿让开主屏幕指示条，与系统竖栏参考线一致', () {
      expect(
        duoStripInsets(
          _outerPortrait,
          pose,
          const <ReservedRegion>[],
          bottomInset: 34,
        ),
        (top: 170.0, bottom: 34.0),
      );
    });

    test('没有底部安全区（键盘弹起）时保留基本边距', () {
      expect(duoStripInsets(_outerPortrait, pose, const <ReservedRegion>[]), (
        top: 170.0,
        bottom: 24.0,
      ));
    });
  });

  group('标签栏', () {
    for (final double status in <double>[170, 250]) {
      _testIos('外屏横向、状态区高 $status：五项都完整可点', (tester) async {
        _useWindow(tester, _outerLandscape);
        await _pumpApp(
          tester,
          const AppShell(),
          fold: _closed(_outerLandscape, status),
        );
        final List<Rect> rects = <Rect>[
          for (final AppNavEntry entry in AppBottomNav.entries)
            tester.getRect(_tab(entry.label)),
        ];
        for (int i = 0; i < rects.length; i += 1) {
          expect(rects[i].top, greaterThanOrEqualTo(status), reason: '$i');
          expect(
            rects[i].bottom,
            lessThanOrEqualTo(_outerLandscape.height - 34),
            reason: '第 $i 项不能伸进主屏幕指示条',
          );
          // HIG 的最小点按尺寸是 28，留一点余量。
          expect(rects[i].height, greaterThanOrEqualTo(32), reason: '$i');
          if (i > 0) {
            expect(
              rects[i].top,
              greaterThanOrEqualTo(rects[i - 1].bottom - 0.01),
            );
          }
        }
        // 最后一项原先被裁到只剩几个点、点不中。
        await tester.tap(_tab('我的'));
        await tester.pumpAndSettle();
        expect(find.byType(ProfileScreen).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('返回键', () {
    Future<void> pumpPage(WidgetTester tester, {FoldableData? fold}) =>
        _pumpApp(
          tester,
          Scaffold(
            body: AdaptivePage(
              child: Column(
                children: const <Widget>[
                  PageHeader(title: '标题'),
                  Expanded(child: TextField()),
                ],
              ),
            ),
          ),
          fold: fold,
        );

    _testIos('竖栏放得下时在竖栏里', (tester) async {
      _useWindow(tester, _outerLandscape);
      await pumpPage(tester, fold: _closed(_outerLandscape, 250));
      final Rect back = tester.getRect(find.byTooltip('返回'));
      expect(back.left, greaterThanOrEqualTo(_outerLandscape.width - _strip));
      expect(back.top, greaterThanOrEqualTo(250));
      expect(back.height, 48);
    });

    _testIos('键盘把竖栏压到放不下时回到标题栏，仍然只有一个且可点', (tester) async {
      _useWindow(tester, _outerLandscape, keyboard: 230);
      await pumpPage(tester, fold: _closed(_outerLandscape, 250));
      expect(find.byTooltip('返回'), findsOneWidget);
      final Rect back = tester.getRect(find.byTooltip('返回'));
      expect(back.right, lessThan(_outerLandscape.width - _strip));
      expect(back.bottom, lessThanOrEqualTo(_outerLandscape.height - 230));
      expect(back.height, greaterThanOrEqualTo(40));
      expect(find.byTooltip('返回').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('详情页操作', () {
    final Widget page = DramaDetailScreen(drama: mockHero);

    _testIos('外屏横向、状态区 250：三个操作仍在竖栏里', (tester) async {
      _useWindow(tester, _outerLandscape);
      await _pumpApp(tester, page, fold: _closed(_outerLandscape, 250));
      for (final String tip in <String>['返回', '收藏', '分享']) {
        final Rect rect = tester.getRect(find.byTooltip(tip));
        expect(rect.left, greaterThanOrEqualTo(_outerLandscape.width - _strip));
        expect(rect.top, greaterThanOrEqualTo(250));
      }
      expect(tester.takeException(), isNull);
    });

    for (final (Size size, double status) in <(Size, double)>[
      (Size(678, 330), 170),
      (Size(678, 330), 250),
      (Size(466, 400), 250),
    ]) {
      _testIos('窗口被压矮到 $size、状态区 $status：操作退回横向顶栏，不溢出', (tester) async {
        _useWindow(tester, size);
        await _pumpApp(tester, page, fold: _closed(size, status));
        expect(tester.takeException(), isNull);
        for (final String tip in <String>['返回', '收藏', '分享']) {
          expect(find.byTooltip(tip), findsOneWidget);
          final Rect rect = tester.getRect(find.byTooltip(tip));
          expect(rect.right, lessThanOrEqualTo(size.width - _strip));
          expect(find.byTooltip(tip).hitTestable(), findsOneWidget);
        }
      });
    }
  });

  group('折痕分栏', () {
    FoldableData halfOpen(List<ReservedRegion> regions) => FoldableData(
      capabilities: const FoldableCapabilities(
        supportLevel: FoldableSupportLevel.available,
        isFoldable: true,
        hingeApiPresent: true,
        regionApiPresent: true,
        angleUnitVerified: false,
        strategy: 'test',
      ),
      status: HingeStatus.partiallyOpen,
      angleDegrees: 95,
      regions: regions,
      displayFeatures: const <DisplayFeature>[],
    );

    Future<DuoFoldSplit?> splitAt(
      WidgetTester tester,
      Size size,
      List<ReservedRegion> regions,
    ) async {
      _useWindow(tester, size);
      DuoFoldSplit? split;
      await tester.pumpWidget(
        DuoMediaQuery(
          data: halfOpen(regions),
          child: MaterialApp(
            home: Builder(
              builder: (BuildContext context) {
                split = duoFoldSplit(context, contentLeft: 16);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      return split;
    }

    _testIos('内屏半折：区域数据未到也按正中 40pt 分栏', (tester) async {
      expect(
        await splitAt(tester, const Size(951, 669), const <ReservedRegion>[]),
        (leading: 439.5, gap: 40.0),
      );
    });

    _testIos('外屏立放（铰链半开但这块屏没有折痕）：不分栏', (tester) async {
      expect(
        await splitAt(tester, _outerLandscape, const <ReservedRegion>[]),
        isNull,
      );
    });

    _testIos('窗口被画中画压矮：有折痕区域数据就照常分栏', (tester) async {
      expect(
        await splitAt(tester, const Size(951, 430), const <ReservedRegion>[
          ReservedRegion(
            kind: ReservedRegionKind.division,
            bounds: Rect.fromLTWH(455.5, 0, 40, 430),
            isActive: true,
          ),
        ]),
        (leading: 439.5, gap: 40.0),
      );
    });
  });
}
