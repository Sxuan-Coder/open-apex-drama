import 'dart:async';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// Windows 小窗鼠标移出立即渐隐控件回归测试：
/// - 播放中 / 暂停态下，鼠标移出小窗范围后立即开始渐隐（不等 3 秒，也不因暂停常显）；
/// - 鼠标移回小窗后控件重新显示；
/// - 移出后晚到的异步 playing(false) 不会把控件重新弹出来；
/// - 原生通过 apexduanju/mini_player 回传 pointerExited（进小窗/缩放结束光标在外）
///   同样立即收起控件；
/// - 拖动小窗进度条期间移出窗口不提前收起，松手后立即收起；
/// - 拖动小窗（原生 SC_MOVE 吞掉 pointerUp）不会把 _activePointers 卡住；
/// - 退出小窗回到主窗口后，暂停态恢复正常常显语义。
void main() {
  const MethodChannel miniChannel = MethodChannel('apexduanju/mini_player');
  late List<FakePlatformPlayer> created;
  late List<MethodCall> miniCalls;

  setUp(() {
    created = <FakePlatformPlayer>[];
    miniCalls = <MethodCall>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpWindowsPlayer(WidgetTester tester) async {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(miniChannel, (MethodCall call) async {
      miniCalls.add(call);
      if (call.method == 'exit') {
        await Future<void>.value();
        tester.view.physicalSize = const Size(800, 600);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(miniChannel, null));

    tester.view.physicalSize = const Size(800, 600);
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
    created.first.emitVideoSize(1280, 720);
    await tester.pump();
  }

  Future<void> enterMiniPlayer(
    WidgetTester tester, {
    Size size = const Size(480, 270),
  }) async {
    final TestGesture reveal = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await reveal.addPointer(location: const Offset(400, 300));
    await reveal.moveTo(const Offset(404, 304));
    await tester.pump();
    await reveal.removePointer();
    await tester.pump();

    await tester.tap(find.byTooltip('打开小窗'));
    await tester.pump();
    tester.view.physicalSize = size;
    await tester.pump();
    expect(find.byTooltip('返回播放窗口'), findsOneWidget);
  }

  Future<void> sendNativePointerExited(WidgetTester tester) async {
    final ByteData message = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('pointerExited'),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(miniChannel.name, message, (_) {});
    await tester.pump();
  }

  double controlsOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
      .opacity;

  testWidgets('播放中小窗鼠标移出立即开始渐隐，移回后重新显示', (WidgetTester tester) async {
    await pumpWindowsPlayer(tester);
    await enterMiniPlayer(tester);

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(240, 135));
    await mouse.moveTo(const Offset(250, 140));
    await tester.pump();
    expect(controlsOpacity(tester), 1);

    // 鼠标移出小窗（Windows WM_MOUSELEAVE -> PointerRemovedEvent）：不等 3 秒立即开始渐隐。
    await mouse.removePointer();
    await tester.pump();
    expect(controlsOpacity(tester), 0, reason: '鼠标移出小窗应立即开始渐隐控件');

    // 鼠标重新移入小窗：立即重新展示控件。
    await mouse.addPointer(location: const Offset(200, 120));
    await tester.pump();
    expect(controlsOpacity(tester), 1, reason: '鼠标移回小窗应重新显示控件');

    await tester.pump(const Duration(seconds: 4));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('暂停态小窗鼠标移出同样立即渐隐，退回主窗口恢复常显', (WidgetTester tester) async {
    await pumpWindowsPlayer(tester);
    await enterMiniPlayer(tester);

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(240, 135));
    await mouse.moveTo(const Offset(245, 138));
    await tester.pump();

    await created.first.pause();
    await tester.pump();
    expect(created.first.state.playing, isFalse);
    expect(controlsOpacity(tester), 1, reason: '鼠标在小窗内暂停时控件保持可见');

    await mouse.removePointer();
    await tester.pump();
    expect(controlsOpacity(tester), 0, reason: '暂停态鼠标移出小窗也应立即开始渐隐');

    // 鼠标重新移入后点击暂停，但在异步 pause 完成前移出小窗：晚到的 playing(false)
    // 不得把已经渐隐的控件重新弹出来。
    await mouse.addPointer(location: const Offset(200, 120));
    await tester.pump();
    expect(controlsOpacity(tester), 1);
    await created.first.play();
    await tester.pump();

    final Completer<void> pauseGate = Completer<void>();
    created.first.onPause = () => pauseGate.future;
    final Future<void> pauseFuture = created.first.pause();
    await mouse.removePointer();
    await tester.pump();
    expect(controlsOpacity(tester), 0);

    pauseGate.complete();
    await pauseFuture;
    created.first.onPause = null;
    await tester.pump(const Duration(milliseconds: 400));
    expect(controlsOpacity(tester), 0, reason: '鼠标已移出小窗时异步暂停不应重新弹出控件');

    // 鼠标重新移入暂停态小窗：控件恢复可见。
    await mouse.addPointer(location: const Offset(200, 120));
    await tester.pump();
    expect(controlsOpacity(tester), 1);

    // 移出后再按 Esc 退回主窗口：主窗口恢复暂停常显语义。
    await mouse.removePointer();
    await tester.pump();
    expect(controlsOpacity(tester), 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byTooltip('打开小窗'), findsOneWidget);
    expect(controlsOpacity(tester), 1, reason: '退回主窗口后暂停态应恢复常显');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('原生进小窗后回传 pointerExited 时立即渐隐控件', (WidgetTester tester) async {
    await pumpWindowsPlayer(tester);
    await created.first.pause();
    await tester.pump();
    await enterMiniPlayer(tester);
    expect(controlsOpacity(tester), 1);

    // 模拟 Windows Enter() 建窗后发现鼠标不在小窗客户区内，主动回传 pointerExited。
    await sendNativePointerExited(tester);
    expect(controlsOpacity(tester), 0, reason: '开启小窗时鼠标不在小窗范围内应立即渐隐');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('拖动小窗进度条期间移出鼠标延迟到松手后再渐隐', (WidgetTester tester) async {
    await pumpWindowsPlayer(tester);
    await enterMiniPlayer(tester);

    final Offset sliderCenter = tester.getCenter(find.byType(Slider));
    final TestGesture drag = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(drag.removePointer);
    await drag.addPointer(location: sliderCenter);
    await drag.down(sliderCenter);
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(controlsOpacity(tester), 1);

    // 拖动中途收到原生 pointerExited：不应打断拖动中的进度条显示。
    await sendNativePointerExited(tester);
    expect(controlsOpacity(tester), 1, reason: '拖动进度条期间不应提前隐藏控件');

    await drag.up();
    await tester.pump();
    expect(controlsOpacity(tester), 0, reason: '松手结束拖动后应立即开始渐隐');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('原生拖动小窗未回传 pointerUp 时不卡死后续渐隐', (WidgetTester tester) async {
    await pumpWindowsPlayer(tester);
    await enterMiniPlayer(tester);

    // 模拟 Windows SC_MOVE：按下并拖动触发 drag，随后系统吞掉 pointerUp 直接结束。
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(30, 80));
    await mouse.down(const Offset(30, 80));
    await mouse.moveTo(const Offset(80, 95));
    await tester.pump();
    expect(miniCalls.any((MethodCall c) => c.method == 'drag'), isTrue);

    // 不发 mouse.up()，直接收到移出事件：因 drag 时已清理 _activePointers，应能立即渐隐。
    await sendNativePointerExited(tester);
    expect(controlsOpacity(tester), 0, reason: '拖窗未收到 pointerUp 时不应卡住移出渐隐');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('非小窗主窗口暂停态鼠标移出仍保持常显', (WidgetTester tester) async {
    await pumpWindowsPlayer(tester);
    await created.first.pause();
    await tester.pump();

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(400, 300));
    await mouse.moveTo(const Offset(410, 305));
    await tester.pump();
    expect(controlsOpacity(tester), 1);

    await mouse.removePointer();
    await tester.pump();
    expect(controlsOpacity(tester), 1, reason: '主窗口暂停态行为保持不变');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
