import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

/// 全屏播放右上角北京时间（issue #202）在真实播放页上的接线与位置避让。
void main() {
  late List<FakePlatformPlayer> created;
  DateTime currentUtc = DateTime.utc(2026, 11, 26, 12, 34);

  setUp(() {
    created = <FakePlatformPlayer>[];
    currentUtc = DateTime.utc(2026, 11, 26, 12, 34);
    fullscreenClockNotifier.value = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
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
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            drama: mockHero,
            environment: PlayerEnvironment(
              now: () => currentUtc,
              platformPlayerFactory: () {
                final FakePlatformPlayer player = FakePlatformPlayer();
                created.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  final Finder badge = find.byKey(const Key('fullscreen-clock'));

  testWidgets('默认关闭时全屏也不显示时钟', (tester) async {
    await pumpPlayer(tester, const Size(844, 390));
    expect(badge, findsNothing);
  });

  testWidgets('开关开启后横屏全屏常显北京时间，控制层收起后仍在并随分钟刷新', (
    tester,
  ) async {
    fullscreenClockNotifier.value = true;
    await pumpPlayer(tester, const Size(844, 390));
    expect(badge, findsOneWidget);
    expect(find.text('20:34'), findsOneWidget);

    // 控制层自动隐藏（播放中 2 秒档位）：时钟不随控制层消失。
    await created.last.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
          .opacity,
      0,
      reason: '控制层应已自动收起',
    );
    expect(badge, findsOneWidget);

    // 越过整分自动刷新成下一年度/下一分钟。
    currentUtc = currentUtc.add(const Duration(minutes: 1, seconds: 30));
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('20:35'), findsOneWidget);

    // 关掉开关立即隐藏，不需要退出播放页。
    fullscreenClockNotifier.value = false;
    await tester.pump();
    expect(badge, findsNothing);
  });

  testWidgets('竖屏非全屏不显示，进入全屏显示、退出全屏隐藏', (tester) async {
    fullscreenClockNotifier.value = true;
    await pumpPlayer(tester, const Size(390, 844));
    created.last.emitVideoSize(1280, 720);
    await tester.pumpAndSettle();
    expect(badge, findsNothing, reason: '竖屏非全屏有系统状态栏，不显示角标');

    await tester.tap(find.byKey(const Key('portrait-fullscreen-hint')));
    tester.view.physicalSize = const Size(844, 390);
    await settle(tester);
    expect(badge, findsOneWidget, reason: '进入全屏后显示角标');

    final Finder controls = find.byKey(const Key('player-controls'));
    if (tester.widget<AnimatedOpacity>(controls).opacity == 0) {
      await tester.tapAt(const Offset(420, 180));
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(controls).opacity, 1, reason: '控制层已唤出');
    await tester.tap(find.byIcon(Icons.fullscreen_exit_rounded).first);
    tester.view.physicalSize = const Size(390, 844);
    await settle(tester);
    expect(badge, findsNothing, reason: '退出全屏回到竖屏后收起角标');
    expect(tester.takeException(), isNull);
  });

  testWidgets('位置避开挖孔安全区、顶栏按钮、清晰度与全屏按钮和右侧操作栏', (
    tester,
  ) async {
    fullscreenClockNotifier.value = true;
    // 模拟沉浸态系统栏隐藏：padding 为 0，但物理挖孔/刘海仍在 viewPadding 里。
    tester.view.viewPadding = const FakeViewPadding(top: 28, right: 32);
    addTearDown(tester.view.reset);
    await pumpPlayer(tester, const Size(844, 390));

    Rect clockRect() => tester.getRect(badge);
    void expectClearOf(Finder other, String what) {
      final Rect target = clockRect();
      for (final Element element in other.evaluate()) {
        final RenderObject? renderObject = element.renderObject;
        if (renderObject is! RenderBox || !renderObject.hasSize) continue;
        final Rect rect =
            renderObject.localToGlobal(Offset.zero) & renderObject.size;
        if (rect.isEmpty) continue;
        expect(
          target.overlaps(rect),
          isFalse,
          reason: '时钟区域 $target 不应压住$what $rect',
        );
      }
    }

    final Finder expandedOpacity = find.byKey(const Key('player-controls'));
    if (tester.widget<AnimatedOpacity>(expandedOpacity).opacity == 0) {
      await tester.tapAt(const Offset(420, 180));
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester.widget<AnimatedOpacity>(expandedOpacity).opacity,
      1,
      reason: '控制层展开态才校验顶栏与操作栏避让',
    );

    final Rect expanded = clockRect();
    expect(expanded.top, greaterThanOrEqualTo(28), reason: '避开顶部刘海 viewPadding');
    expect(
      expanded.right,
      lessThanOrEqualTo(844 - 32),
      reason: '避开右侧挖孔 viewPadding',
    );
    expectClearOf(find.byIcon(Icons.arrow_back_ios_new_rounded), '返回按钮');
    expectClearOf(find.byIcon(Icons.cast_rounded), '投屏按钮');
    expectClearOf(find.byIcon(Icons.fullscreen_rounded), '顶栏全屏按钮');
    expectClearOf(find.byIcon(Icons.fullscreen_exit_rounded), '退出全屏按钮');
    expectClearOf(find.byIcon(Icons.high_quality_rounded), '清晰度按钮');
    expectClearOf(find.byIcon(Icons.subtitles_rounded), '弹幕操作栏按钮');
    expectClearOf(find.byIcon(Icons.tune_rounded), '设置操作栏按钮');
    expectClearOf(find.byIcon(Icons.star_border_rounded), '收藏操作栏按钮');

    // 控制层收起后回到更贴右上角的沉浸式位置，仍让开右侧挖孔。
    await created.last.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 200));
    expect(expanded != clockRect(), isTrue, reason: '控制层收起后时钟位置应变化');
    final Rect immersive = clockRect();
    expect(immersive.top, greaterThanOrEqualTo(28));
    expect(immersive.right, lessThanOrEqualTo(844 - 32));
    expect(immersive.right, greaterThan(expanded.right), reason: '沉浸态更靠右上角');
  });
}
