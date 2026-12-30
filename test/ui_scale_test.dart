import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/ui_scale.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/ui_scale_scope.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    uiScaleOptionNotifier.value = UiScaleOption.system;
  });

  test('界面缩放档位解析、默认值与倍数', () {
    expect(UiScaleOption.parse(null), UiScaleOption.system);
    expect(UiScaleOption.parse('bogus'), UiScaleOption.system);
    expect(UiScaleOption.parse('115'), UiScaleOption.scale115);
    expect(UiScaleOption.parse('150'), UiScaleOption.scale150);
    expect(UiScaleOption.scale100.factor, 1.0);
    expect(UiScaleOption.scale115.factor, 1.15);
    expect(UiScaleOption.scale130.factor, 1.30);
    expect(UiScaleOption.scale150.factor, 1.50);
  });

  test('loadUiScale 恢复落盘档位，saveUiScale 写入并立即生效', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ui.scale.v1': '115',
    });
    await loadUiScale();
    expect(uiScaleOptionNotifier.value, UiScaleOption.scale115);

    await saveUiScale(UiScaleOption.scale150);
    expect(uiScaleOptionNotifier.value, UiScaleOption.scale150);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ui.scale.v1'), '150');
  });

  testWidgets('UiScaleScope 缩小逻辑视口、放大绘制并保持点击命中', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Size? seenSize;
    double? seenDpr;
    int taps = 0;
    const Key boxKey = Key('ui-scale-tap-target');
    await tester.pumpWidget(
      MaterialApp(
        builder: (BuildContext context, Widget? child) =>
            UiScaleScope(scale: 1.3, child: child!),
        home: Builder(
          builder: (BuildContext context) {
            seenSize = MediaQuery.sizeOf(context);
            seenDpr = MediaQuery.devicePixelRatioOf(context);
            return Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: GestureDetector(
                  key: boxKey,
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps += 1,
                  child: const SizedBox(width: 200, height: 100),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();

    expect(seenSize!.width, closeTo(1300 / 1.3, 0.01));
    expect(seenSize!.height, closeTo(900 / 1.3, 0.01));
    expect(seenDpr, closeTo(1.3, 0.001));

    // 200×100 的控件经 1.3 倍缩放后，绘制边界应为 260×130。
    final RenderBox control = tester.renderObject<RenderBox>(
      find.byKey(boxKey),
    );
    final Rect drawn = Rect.fromPoints(
      control.localToGlobal(Offset.zero),
      control.localToGlobal(control.size.bottomRight(Offset.zero)),
    );
    expect(drawn.left, closeTo(0, 0.01));
    expect(drawn.top, closeTo(0, 0.01));
    expect(drawn.width, closeTo(260, 0.01));
    expect(drawn.height, closeTo(130, 0.01));

    // 落在放大后的区域（如 240,120）命中；该点在未缩放控件 200×100 之外，
    // 若只改 MediaQuery 而未真正放大绘制，这里不会触发点击。
    await tester.tapAt(const Offset(240, 120));
    expect(taps, 1);
    // 超出放大后的边界（260×130）则不应命中。
    await tester.tapAt(const Offset(280, 150));
    expect(taps, 1);
  });

  testWidgets('设置页可选界面缩放档位并落盘', (WidgetTester tester) async {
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
          darkTheme: AppTheme.dark,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('界面缩放'), findsOneWidget);
    await tester.tap(find.text('界面缩放'));
    await tester.pumpAndSettle();

    expect(find.text('130%'), findsOneWidget);
    await tester.tap(find.text('130%'));
    await tester.pumpAndSettle();

    expect(uiScaleOptionNotifier.value, UiScaleOption.scale130);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ui.scale.v1'), '130');
  }, skip: !uiScaleSupported);
}