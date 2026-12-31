import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// 手机横屏竖滑调亮度/音量（issue #175，默认档）：
/// - 左半屏上下滑调窗口亮度（走 apexduanju/screen 通道，mock 回 0.5）；
/// - 右半屏上下滑调播放器音量（与底部滑杆同一份 _setVolume）；
/// - 两种都不切集；锁定态不调。
/// 「上下切集」偏好档的旧行为由 player_landscape_swipe_test.dart 锁定。
void main() {
  const MethodChannel screenChannel = MethodChannel('apexduanju/screen');
  late List<FakePlatformPlayer> created;
  late List<double> brightnessSets;
  late double brightness;

  setUp(() {
    created = <FakePlatformPlayer>[];
    brightnessSets = <double>[];
    brightness = 0.5;
    landscapeVerticalGestureNotifier.value = kDefaultLandscapeVerticalGesture;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(screenChannel, (call) async {
          switch (call.method) {
            case 'getBrightness':
              return brightness;
            case 'setBrightness':
              final Map<dynamic, dynamic> args =
                  call.arguments as Map<dynamic, dynamic>;
              brightnessSets.add((args['value'] as num).toDouble());
              return null;
            case 'resetBrightness':
              return null;
            default:
              return null;
          }
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(screenChannel, null),
    );
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 400);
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
              now: FakeClock().now,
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

  /// 从 [start] 分步竖滑 [dy]（单次大跳会被识别器当作越界抖动）。
  Future<void> verticalDrag(
    WidgetTester tester,
    Offset start,
    double dy,
  ) async {
    final TestGesture gesture = await tester.startGesture(start);
    const int steps = 10;
    for (int i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(0, dy / steps));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();
  }

  int openCount() =>
      created.single.calls.where((String c) => c.startsWith('open:')).length;

  testWidgets('横屏左半屏上滑调高亮度且不切集', (WidgetTester tester) async {
    await pumpPlayer(tester);
    expect(openCount(), 1);

    // 起点亮度 mock 为 0.5，上滑 300 应越过 1.0 并钳制（手势库首步
    // 会吃掉一个触摸滑动阈值，行程留足余量）。
    await verticalDrag(tester, const Offset(200, 200), -300);
    await tester.pump(const Duration(milliseconds: 100));

    expect(brightnessSets, isNotEmpty);
    expect(brightnessSets.last, closeTo(1.0, 0.001));
    expect(find.text('亮度'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await settle(tester);
    expect(openCount(), 1, reason: '亮度调节不应切集');
  });

  testWidgets('横屏右半屏下滑调低播放器音量且不切集', (WidgetTester tester) async {
    await pumpPlayer(tester);

    // 起点音量 1.0，下滑 200（半个屏高）应到 0.5 附近 → setVolume(≈50)；
    // 首步位移被手势阈值吃掉一截（实测 180），故按容差断言末值。
    await verticalDrag(tester, const Offset(600, 200), 200);
    await tester.pump(const Duration(milliseconds: 100));

    final List<double> volumes = created.single.calls
        .where((String c) => c.startsWith('volume:'))
        .map((String c) => double.parse(c.substring('volume:'.length)))
        .toList();
    expect(volumes.last, closeTo(55, 5));
    expect(find.text('音量'), findsWidgets);

    await settle(tester);
    expect(openCount(), 1, reason: '音量调节不应切集');
  });

  testWidgets('锁定后横屏竖滑不调亮度也不切集', (WidgetTester tester) async {
    await pumpPlayer(tester);

    await tester.tap(find.byTooltip('锁定控制层'));
    await tester.pump(const Duration(milliseconds: 400));
    await verticalDrag(tester, const Offset(200, 200), -200);
    await settle(tester);

    expect(brightnessSets, isEmpty);
    expect(openCount(), 1);
  });

  testWidgets('iOS：亮度是整块屏的系统值，每次拖动都重新读起点', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pumpPlayer(tester);
      await verticalDrag(tester, const Offset(200, 200), -40);
      await settle(tester);
      expect(brightnessSets.last, greaterThan(0.5));

      // 应用之外把亮度调暗了（控制中心、自动亮度，或 iPhone Duo 开合后
      // 换到了另一块屏）：下一次拖动要从新的系统值起步，不能从缓存起跳。
      brightnessSets.clear();
      brightness = 0.2;
      await verticalDrag(tester, const Offset(200, 200), -40);
      await tester.pump(const Duration(milliseconds: 100));
      expect(brightnessSets, isNotEmpty);
      expect(brightnessSets.first, lessThan(0.35));
      await settle(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Android：亮度是本窗口的覆盖值，沿用上次拖动的结果', (WidgetTester tester) async {
    await pumpPlayer(tester);
    await verticalDrag(tester, const Offset(200, 200), -40);
    await settle(tester);
    final double reached = brightnessSets.last;

    brightnessSets.clear();
    brightness = 0.2;
    await verticalDrag(tester, const Offset(200, 200), -40);
    await tester.pump(const Duration(milliseconds: 100));
    expect(brightnessSets.first, greaterThanOrEqualTo(reached));
    await settle(tester);
  });

  group('竖滑换算纯函数', () {
    test('左半屏归亮度、右半屏归音量，正中归音量侧', () {
      expect(adjustZoneIsBrightness(0, 800), isTrue);
      expect(adjustZoneIsBrightness(399, 800), isTrue);
      expect(adjustZoneIsBrightness(400, 800), isFalse);
      expect(adjustZoneIsBrightness(799, 800), isFalse);
      expect(adjustZoneIsBrightness(100, 0), isTrue);
    });

    test('上滑增大、下滑减小，钳制在 0..1', () {
      expect(adjustValue(start: 0.5, dy: -200, extent: 400), 1.0);
      expect(adjustValue(start: 0.5, dy: 200, extent: 400), 0.0);
      expect(adjustValue(start: 0.5, dy: -100, extent: 400), 0.75);
      expect(adjustValue(start: 0.9, dy: -400, extent: 400), 1.0);
      expect(adjustValue(start: 0.1, dy: 400, extent: 400), 0.0);
      expect(adjustValue(start: 0.3, dy: -100, extent: 0), 0.3);
    });
  });
}
