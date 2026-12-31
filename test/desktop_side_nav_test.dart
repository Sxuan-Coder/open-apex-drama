import 'package:apexduanju/app.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/following_screen.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/screens/recent_updates_screen.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/app_side_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 桌面液态玻璃侧边栏与移动底部导航的条目分离：
/// 页索引统一（0 首页 … 6 我的），桌面多榜单 / 最近更新两页，
/// 移动端保持原来的 5 项且映射不错位（追剧是页 5、我的页 6）。
void main() {
  test('底部导航 5 项映射到页索引 0/1/2/5/6，侧边栏 7 项映射 0..6', () {
    expect(
      AppBottomNav.entries.map((AppNavEntry e) => e.tab),
      <int>[0, 1, 2, 5, 6],
    );
    expect(
      AppBottomNav.entries.map((AppNavEntry e) => e.label),
      <String>['首页', '分类', '看剧', '追剧', '我的'],
    );
    expect(AppSideNav.entries.map((AppNavEntry e) => e.tab), <int>[
      0,
      1,
      2,
      3,
      4,
      5,
      6,
    ]);
    expect(
      AppSideNav.entries.map((AppNavEntry e) => e.label),
      <String>['首页', '分类', '看剧', '榜单', '最近更新', '追剧', '我的'],
    );
  });

  Future<void> pumpApp(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: const ApexApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  /// 收尾排空 mock 数据的延迟计时器，避免 pending timer 报错。
  Future<void> drain(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('宽窗：侧边栏有榜单/最近更新，点选切页且无返回箭头', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, const Size(1400, 900));

    expect(find.text('榜单'), findsWidgets);
    expect(find.text('最近更新'), findsWidgets);
    expect(find.byType(AppSideNav), findsOneWidget);
    expect(find.byType(AppBottomNav), findsNothing);

    await tester.tap(find.text('榜单').first);
    await tester.pumpAndSettle();
    expect(find.byType(RankScreen), findsOneWidget);
    expect(
      find.byIcon(Icons.arrow_back_ios_new_rounded),
      findsNothing,
      reason: '一级页签不应显示返回按钮',
    );

    await tester.tap(find.text('最近更新').first);
    await tester.pumpAndSettle();
    expect(find.byType(RecentUpdatesScreen), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsNothing);

    await drain(tester);
  });

  testWidgets('窄窗：底部导航无榜单/最近更新，追剧仍可达', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, const Size(390, 844));

    expect(find.byType(AppBottomNav), findsOneWidget);
    expect(find.byType(AppSideNav), findsNothing);
    expect(find.text('榜单'), findsNothing);
    expect(find.text('最近更新'), findsWidgets, reason: '首页区块标题是有的');

    await tester.tap(find.text('追剧'));
    await tester.pumpAndSettle();
    expect(find.byType(FollowingScreen), findsOneWidget);

    await drain(tester);
    // 桌面窄窗：首页没有轮播，「最近更新」区块才在首屏。
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('宽窗：底部按钮收起侧边栏只剩图标，展开恢复标签', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester, const Size(1400, 900));
    expect(find.byIcon(Icons.keyboard_double_arrow_left_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_double_arrow_left_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.keyboard_double_arrow_right_rounded), findsOneWidget);
    expect(find.text('榜单'), findsNothing, reason: '收起态不显示条目标签');
    expect(find.byTooltip('榜单'), findsWidgets, reason: '标签改走 Tooltip（含首页顶栏原有 Tooltip）');
    // 收起态宽度收窄：侧边栏整体宽度明显小于展开态。
    final AppSideNav nav = tester.widget<AppSideNav>(find.byType(AppSideNav));
    expect(nav.collapsed, isTrue);

    await tester.tap(find.byIcon(Icons.keyboard_double_arrow_right_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('榜单'), findsWidgets);

    await drain(tester);
  });
}
