import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/fullscreen_clock.dart';
import 'package:apexduanju/widgets/setting_tile.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    fullscreenClockNotifier.value = false;
  });

  group('beijingTimeLabel', () {
    test('按 UTC+8 换算并两位补零，不受输入时区影响', () {
      expect(beijingTimeLabel(DateTime.utc(2026, 11, 26, 12, 5)), '20:05');
      expect(beijingTimeLabel(DateTime.utc(2026, 11, 26, 4, 7)), '12:07');
      expect(beijingTimeLabel(DateTime.utc(2026, 11, 26, 0, 3)), '08:03');
    });

    test('跨日零点与单数字时分都正确补零', () {
      // UTC 16:00 恰好是北京时间次日 00:00。
      expect(beijingTimeLabel(DateTime.utc(2026, 12, 31, 16)), '00:00');
      expect(beijingTimeLabel(DateTime.utc(2026, 11, 26, 15, 59)), '23:59');
      expect(beijingTimeLabel(DateTime.utc(2026, 11, 26, 1, 9)), '09:09');
    });
  });

  group('全屏北京时间偏好', () {
    test('默认关闭，saveFullscreenClock 更新内存并落盘', () async {
      await loadPlaybackPrefs();
      expect(fullscreenClockNotifier.value, isFalse);

      await saveFullscreenClock(true);
      expect(fullscreenClockNotifier.value, isTrue);
      SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('playback.fullscreenClock.v1'), isTrue);

      // 重启恢复（清空内存后重新 load）。
      fullscreenClockNotifier.value = false;
      await loadPlaybackPrefs();
      expect(fullscreenClockNotifier.value, isTrue);

      await saveFullscreenClock(false);
      prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('playback.fullscreenClock.v1'), isFalse);
    });

    test('未存过键时保持默认关闭', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'playback.rate.v1': 1.5,
      });
      await loadPlaybackPrefs();
      expect(fullscreenClockNotifier.value, isFalse);
    });

    testWidgets('Android 设置页展示开关并可点按切换落盘', (tester) async {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const PlaybackSettingsScreen()),
      );
      await tester.pumpAndSettle();

      final Finder tile = find.widgetWithText(SettingTile, '全屏显示北京时间');
      expect(tile, findsOneWidget);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();

      Switch switchWidget() => tester.widget<Switch>(
        find.descendant(of: tile, matching: find.byType(Switch)),
      );
      expect(switchWidget().value, isFalse);

      await tester.tap(find.descendant(of: tile, matching: find.byType(Switch)));
      await tester.pumpAndSettle();
      expect(switchWidget().value, isTrue);
      expect(fullscreenClockNotifier.value, isTrue);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('playback.fullscreenClock.v1'), isTrue);
    });

    testWidgets('非 Android 平台设置页不展示全屏北京时间开关', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const PlaybackSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('全屏显示北京时间'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('FullscreenClockBadge', () {
    Future<void> pumpBadge(
      WidgetTester tester,
      DateTime Function() now,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Align(
              alignment: Alignment.topRight,
              child: FullscreenClockBadge(now: now),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('对齐整分边界自动刷新，未到边界不提前跳字', (tester) async {
      DateTime current = DateTime.utc(2026, 11, 26, 12, 34, 30);
      await pumpBadge(tester, () => current);
      expect(find.text('20:34'), findsOneWidget);

      // 距整分还有 30 秒：推 29 秒仍显示 20:34。
      current = current.add(const Duration(seconds: 29));
      await tester.pump(const Duration(seconds: 29));
      expect(find.text('20:34'), findsOneWidget);
      expect(find.text('20:35'), findsNothing);

      // 推过整分后刷新成 20:35，再推 60 秒继续每分钟刷新。
      current = current.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('20:35'), findsOneWidget);

      current = current.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('20:36'), findsOneWidget);
    });

    testWidgets('后台停留后回前台立即校准并释放旧计时器', (tester) async {
      DateTime current = DateTime.utc(2026, 11, 26, 12, 0);
      await pumpBadge(tester, () => current);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      current = current.add(const Duration(minutes: 7, seconds: 12));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(find.text('20:07'), findsOneWidget);
      // 新旧计时器没有叠加：再推一分钟只前进一分钟。
      current = current.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1, seconds: 1));
      expect(find.text('20:08'), findsOneWidget);
    });
  });
}
