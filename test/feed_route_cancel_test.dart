import 'package:apexduanju/app_state/route_observer.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/sleep_timer.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// 生产同构的「看剧」测试：MaterialApp 必须挂 [routeObserver]。
///
/// 信息流靠 RouteAware 的 didPushNext / didPopNext 做取消与恢复；原 sleep
/// 测试的宿主没挂 observer，路由覆盖这条链路根本没被跑到，也就漏掉了
/// 「释放时 _loading 不复位」和「开流回包后仍在后台起播」两个问题。
void main() {
  late FakeClock clock;
  late List<FakePlatformPlayer> created;
  late GlobalKey<_FeedHostState> hostKey;

  setUp(() {
    clock = FakeClock();
    created = <FakePlatformPlayer>[];
    hostKey = GlobalKey<_FeedHostState>();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  PlayerEnvironment environment() {
    return PlayerEnvironment(
      now: clock.now,
      platformPlayerFactory: () {
        final FakePlatformPlayer player = FakePlatformPlayer();
        created.add(player);
        return player;
      },
    );
  }

  Future<void> pumpFeed(WidgetTester tester, {bool active = true}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          navigatorObservers: <NavigatorObserver>[routeObserver],
          home: _FeedHost(
            key: hostKey,
            active: active,
            environment: environment(),
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester, [int rounds = 12]) async {
    for (int i = 0; i < rounds; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// 此刻真正在出声的播放器。
  List<FakePlatformPlayer> audible() => created
      .where((FakePlatformPlayer p) => p.state.playing && !p.disposed)
      .toList(growable: false);

  testWidgets('定时关闭返回后，点画面仍能重新开始（取消链不卡死加载态）', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    // 只推进 0.5s：信息流还在解析，播放页盖上来时 _loading 仍是 true。
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(created, isEmpty, reason: '预览还在解析，没有播放器');

    await tester.tap(find.text('看全集'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);

    // 定时关闭：到点退页，信息流保持安静。
    await tester.tapAt(tester.getCenter(find.byType(PlayerScreen)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('定时关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15分钟'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    clock.advance(const Duration(minutes: 15));
    await tester.pump(SleepTimer.tickInterval);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(audible(), isEmpty, reason: '定时关闭后信息流不能自己接着出声');

    // 用户点画面：必须能重新起播。_loading 没在释放时复位就永远点不动。
    created.clear();
    await tester.tap(find.byType(WatchFeedScreen));
    await settle(tester);
    expect(audible(), isNotEmpty, reason: '返回后点画面应能重新播放');
    expect(tester.takeException(), isNull);
  });

  testWidgets('开流回包时应用已在后台：不会在后台自己起播', (WidgetTester tester) async {
    await pumpFeed(tester);
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(created, isEmpty, reason: '预览还在解析');

    // inactive：paused 会停掉帧调度，开流会卡在 endOfFrame 上测不到真实路径。
    // inactive 同样是「不在前台」，产物不应起播。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    // 解析 + 开流在「不在前台」期间完成：不能自己 play。
    await settle(tester);
    expect(created, isNotEmpty, reason: '播放器确实是在离开前台期间建出来的');
    expect(audible(), isEmpty, reason: '不在前台不能自动出声');
    expect(tester.takeException(), isNull);
  });

  testWidgets('退到后台再回前台：已就绪的预览自动恢复播放', (WidgetTester tester) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1), reason: '预览已就绪并在播');
    final FakePlatformPlayer preview = audible().single;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    expect(preview.state.playing, isFalse, reason: '退到后台必须立即停播');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(preview.state.playing, isTrue, reason: '回前台后应恢复播放');
    expect(audible(), hasLength(1), reason: '恢复不能额外开一路');
    expect(tester.takeException(), isNull);
  });

  testWidgets('解析中退到后台，回前台后只建一路并正常起播', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(created, isEmpty, reason: '预览还在解析');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await settle(tester);
    expect(created, hasLength(1), reason: '不在前台时只建当前这一路，不预加载');
    expect(audible(), isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(audible(), hasLength(1), reason: '回前台后应正常起播');
    expect(created, hasLength(2), reason: '恢复只补预加载，不能重复开当前这一路');
    expect(tester.takeException(), isNull);
  });

  testWidgets('用户手动暂停后回前台不会自己恢复', (WidgetTester tester) async {
    await pumpFeed(tester);
    await settle(tester);
    final FakePlatformPlayer preview = audible().single;

    // 点画面暂停（用户明确停下来的）。
    await tester.tap(find.byType(WatchFeedScreen));
    await settle(tester);
    expect(preview.state.playing, isFalse, reason: '用户已手动暂停');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(preview.state.playing, isFalse, reason: '回前台不能覆盖用户的手动暂停');
    expect(audible(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('非当前 Tab 回前台不会自己起播', (WidgetTester tester) async {
    await pumpFeed(tester, active: false);
    await settle(tester);
    expect(created, isEmpty, reason: 'Tab 不在前台时不解析');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(created, isEmpty, reason: 'Tab 不在前台，回前台也不能起播');
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页盖住时回前台不会给信息流重新开流', (WidgetTester tester) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1));
    final int before = created.length;
    final NavigatorState navigator = tester.state<NavigatorState>(
      find.byType(Navigator),
    );
    navigator.push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) =>
            const Scaffold(body: Text('盖住信息流的页面')),
      ),
    );
    await tester.pumpAndSettle();
    expect(audible(), isEmpty, reason: '被盖住时释放播放器');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(created.length, before, reason: '被盖住时回前台不能重新开流');
    expect(audible(), isEmpty);

    navigator.pop();
    await settle(tester);
    expect(audible(), hasLength(1), reason: '退掉盖住的路由后恢复预览');
    expect(tester.takeException(), isNull);
  });

  testWidgets('定时关闭返回后，父级重建（AppShell 焦点监听）不会自动重开预览', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1));

    await tester.tap(find.text('看全集'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);

    // 定时关闭：到点退页，信息流保持安静。
    await tester.tapAt(tester.getCenter(find.byType(PlayerScreen)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('定时关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15分钟'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    clock.advance(const Duration(minutes: 15));
    await tester.pump(SleepTimer.tickInterval);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(audible(), isEmpty, reason: '定时关闭后信息流不能自己接着出声');
    final int afterClose = created.length;

    // AppShell 的 highlight-mode listener 会 setState 重建整棵子树；宿主
    // 用同样的监听器重建，active 保持不变——这正是「返回后画面不恢复、
    // 但一重建就自己开流」的那条路径。
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });
    await settle(tester);
    expect(created.length, afterClose, reason: '重建不能重新建播放器');
    expect(audible(), isEmpty, reason: '重建不能自动重开预览');

    // 定时关闭的静默也不能被「退后台再回前台」解除。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(created.length, afterClose, reason: '回前台不能重新建播放器');
    expect(audible(), isEmpty, reason: '回前台不能解除定时关闭的静默');

    // 用户主动点画面仍要能恢复。
    await tester.tap(find.byType(WatchFeedScreen));
    await settle(tester);
    expect(audible(), hasLength(1), reason: '用户点画面应能恢复播放');
    expect(tester.takeException(), isNull);
  });

  testWidgets('定时关闭后翻页解除静默，之后的回前台仍能恢复', (
    WidgetTester tester,
  ) async {
    await pumpFeed(tester);
    await settle(tester);
    expect(audible(), hasLength(1));

    await tester.tap(find.text('看全集'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    await tester.tapAt(tester.getCenter(find.byType(PlayerScreen)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('定时关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15分钟'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    clock.advance(const Duration(minutes: 15));
    await tester.pump(SleepTimer.tickInterval);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(audible(), isEmpty);

    // 用户翻到下一部：明确意图，静默解除（否则这个标记会一直留到后面，
    // 把之后的回前台恢复、失败重试都挡掉）。
    await tester.fling(find.byType(PageView), const Offset(0, -720), 1800);
    await settle(tester);
    expect(audible(), hasLength(1), reason: '翻页后新的一部应开始播放');
    final int afterSwipe = created.length;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(audible(), hasLength(1), reason: '残留的定时关闭静默不能挡住回前台恢复');
    expect(created.length, afterSwipe, reason: '恢复不应重复开流');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'macOS 切到后台或窗口失焦时保持播放不自动暂停',
    (WidgetTester tester) async {
      await pumpFeed(tester);
      await settle(tester);
      expect(audible(), hasLength(1), reason: '预览已就绪并在播');
      final FakePlatformPlayer preview = audible().single;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      await tester.pump();
      expect(preview.state.playing, isTrue, reason: 'macOS 失焦不应暂停播放');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(preview.state.playing, isTrue, reason: 'macOS 切到后台不应暂停播放');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

/// 模拟 AppShell：它在焦点输入模式变化时 `setState` 重建整棵子树
/// （`addHighlightModeListener` → `_onHighlightModeChanged`）。
///
/// 这里保持 `active` 不变，只重建父级，等价于生产里返回播放页后
/// AppShell 因输入模式切换而重建 `IndexedStack` 的那一帧。
class _FeedHost extends StatefulWidget {
  const _FeedHost({
    super.key,
    required this.active,
    required this.environment,
  });

  final bool active;
  final PlayerEnvironment environment;

  @override
  State<_FeedHost> createState() => _FeedHostState();
}

class _FeedHostState extends State<_FeedHost> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_onHighlightModeChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightModeChanged);
    super.dispose();
  }

  void _onHighlightModeChanged(FocusHighlightMode mode) {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return WatchFeedScreen(
      active: widget.active,
      environment: widget.environment,
    );
  }
}
