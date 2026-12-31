import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/screens/recent_updates_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';

Future<void> _pump(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: home),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('普通 iPhone 竖屏：首页榜单与最近更新走 push 且可返回，不切换底栏页签', (
    WidgetTester tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844)
      ..padding = const FakeViewPadding(top: 47, bottom: 34)
      ..viewPadding = const FakeViewPadding(top: 47, bottom: 34);

    try {
      await _pump(tester, const AppShell());

      await tester.tap(find.byTooltip('榜单'));
      await tester.pumpAndSettle();

      final Finder rank = find.byType(RankScreen);
      expect(rank, findsOneWidget);
      expect(tester.widget<RankScreen>(rank).showBack, isTrue);
      final Finder rankBack = find.descendant(
        of: rank,
        matching: find.byTooltip('返回'),
      );
      expect(rankBack, findsOneWidget);
      expect(
        tester
            .widget<AppBottomNav>(
              find.byType(AppBottomNav, skipOffstage: false),
            )
            .index,
        0,
      );

      await tester.tap(rankBack);
      await tester.pumpAndSettle();
      expect(find.byType(RankScreen), findsNothing);

      await tester.scrollUntilVisible(
        find.text('查看更多'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(HomeScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看更多'));
      await tester.pumpAndSettle();

      final Finder updates = find.byType(RecentUpdatesScreen);
      expect(updates, findsOneWidget);
      expect(tester.widget<RecentUpdatesScreen>(updates).showBack, isTrue);
      expect(
        find.descendant(of: updates, matching: find.byTooltip('返回')),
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
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final (String name, Size size, FakeViewPadding insets)
      in <(String, Size, FakeViewPadding)>[
        (
          '普通 iPhone 横屏',
          Size(844, 390),
          FakeViewPadding(left: 44, right: 44, bottom: 21),
        ),
        ('普通 iPad 竖屏', Size(768, 1024), FakeViewPadding(top: 24, bottom: 20)),
      ]) {
    testWidgets('$name：非 Duo 首页轮播高度仍封顶 380', (WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(tester.view.reset);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size
        ..padding = insets
        ..viewPadding = insets;

      try {
        await _pump(tester, const Scaffold(body: HomeScreen()));
        expect(
          tester.getSize(find.byType(PageView).first).height,
          closeTo(380, 0.01),
        );
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
