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

import 'support/fake_platform_player.dart';

const Size _innerLandscape = Size(951, 669);
const Size _outerPortrait = Size(466, 678);
const Size _outerLandscape = Size(678, 466);

/// 播放页的左边缘右滑返回。
///
/// 播放页用淡入路由，没有系统的边缘返回；整个画面的横滑又是拖动调进度，
/// 真机上从最左边右滑也在调时间轴。非全屏时这一下应当是返回上一页；全屏
/// 时仍是调进度。
void main() {
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// 首页上点一下进播放页，播放页之下有一页可以回。
  Future<void> openFromHome(
    WidgetTester tester,
    Size size, {
    TargetPlatform platform = TargetPlatform.iOS,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(tester.view.reset);
    const FakeViewPadding insets = FakeViewPadding(
      right: 84 * 3,
      bottom: 34 * 3,
    );
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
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
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => openPlayer(
                    context,
                    mockHero,
                    environment: PlayerEnvironment(
                      platformPlayerFactory: () {
                        final FakePlatformPlayer player = FakePlatformPlayer();
                        created.add(player);
                        return player;
                      },
                    ),
                  ),
                  child: const Text('打开播放页'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开播放页'));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    debugDefaultTargetPlatformOverride = null;
  }

  int seeks() => created.single.calls
      .where((String call) => call.startsWith('seek:'))
      .length;

  /// 从 [start] 向右快速一划 [distance]，像手指那样分几步走。每一步都带
  /// 时间戳：松手时的速度是按事件的时间戳估的。
  Future<void> swipeRight(
    WidgetTester tester,
    Offset start, {
    double distance = 160,
  }) async {
    Duration at = Duration.zero;
    final TestGesture gesture = await tester.startGesture(start);
    for (int i = 0; i < 8; i++) {
      at += const Duration(milliseconds: 16);
      await gesture.moveBy(Offset(distance / 8, 0), timeStamp: at);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up(timeStamp: at);
    await settle(tester);
  }

  testWidgets('跟手：页面随手指右移，露出底下那一页；松手没过半就弹回', (WidgetTester tester) async {
    await openFromHome(tester, _innerLandscape);
    final int before = seeks();
    expect(tester.getTopLeft(find.byType(PlayerScreen)).dx, 0);
    final TestGesture gesture = await tester.startGesture(const Offset(6, 330));
    // 慢慢拖：先过手势判定的起步距离，再走 200。
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 100));
    final double start = tester.getTopLeft(find.byType(PlayerScreen)).dx;
    for (int i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      tester.getTopLeft(find.byType(PlayerScreen)).dx,
      moreOrLessEquals(start + 200, epsilon: 0.5),
      reason: '页面左缘跟着手指走了 200',
    );
    expect(find.text('打开播放页'), findsOneWidget, reason: '底下那一页露出来了');
    // 停住再松手：没过半、也没甩，页面弹回原位，播放页还在。
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(tester.getTopLeft(find.byType(PlayerScreen)).dx, 0);
    expect(find.text('打开播放页'), findsNothing, reason: '弹回后底下那一页重新被盖住');
    expect(seeks(), before);
    // 弹回后页面照常可用：画面中间的横滑仍是调进度。
    await swipeRight(tester, const Offset(300, 330));
    expect(seeks(), before + 1);
    await close(tester);
  });

  testWidgets('跟手：慢慢拖过半屏再松手，返回上一页', (WidgetTester tester) async {
    await openFromHome(tester, _innerLandscape);
    final TestGesture gesture = await tester.startGesture(const Offset(6, 330));
    for (int i = 0; i < 26; i++) {
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PlayerScreen), findsOneWidget, reason: '松手前还没返回');
    await gesture.up();
    await settle(tester);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text('打开播放页'), findsOneWidget);
    await close(tester);
  });

  testWidgets('内屏横向、非全屏：左边缘右滑返回上一页，不调进度', (WidgetTester tester) async {
    await openFromHome(tester, _innerLandscape);
    final int before = seeks();
    await swipeRight(tester, const Offset(6, 330));
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text('打开播放页'), findsOneWidget);
    expect(seeks(), before, reason: '边缘右滑不该动时间轴');
    await close(tester);
  });

  testWidgets('外屏竖向：左边缘右滑同样返回', (WidgetTester tester) async {
    await openFromHome(tester, _outerPortrait);
    await swipeRight(tester, const Offset(6, 340));
    expect(find.byType(PlayerScreen), findsNothing);
    await close(tester);
  });

  testWidgets('离开边缘的横滑仍是拖动调进度，不返回', (WidgetTester tester) async {
    await openFromHome(tester, _innerLandscape);
    final int before = seeks();
    await swipeRight(tester, const Offset(120, 330));
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(seeks(), before + 1, reason: '画面中间的横滑照常调进度');
    await close(tester);
  });

  testWidgets('全屏时左边缘右滑仍是调进度，不返回', (WidgetTester tester) async {
    await openFromHome(tester, _innerLandscape);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    final int before = seeks();
    await swipeRight(tester, const Offset(6, 330));
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(seeks(), before + 1);
    await close(tester);
  });

  testWidgets('外屏全屏（横向）时左边缘右滑同样不返回', (WidgetTester tester) async {
    await openFromHome(tester, _outerPortrait);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    tester.view.physicalSize = _outerLandscape * 3;
    await tester.pump(const Duration(milliseconds: 500));
    await swipeRight(tester, const Offset(6, 230));
    expect(find.byType(PlayerScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('锁定时左边缘右滑不返回', (WidgetTester tester) async {
    await openFromHome(tester, _innerLandscape);
    await tester.tap(find.byTooltip('锁定控制层').hitTestable());
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('解除锁定'), findsOneWidget);
    await swipeRight(tester, const Offset(6, 330));
    expect(find.byType(PlayerScreen), findsOneWidget);
    await close(tester);
  });

  testWidgets('Android 不加这条边缘手势（系统自己有返回手势）', (WidgetTester tester) async {
    await openFromHome(
      tester,
      const Size(412, 915),
      platform: TargetPlatform.android,
    );
    await swipeRight(tester, const Offset(6, 400));
    expect(find.byType(PlayerScreen), findsOneWidget);
    await close(tester);
  });
}
