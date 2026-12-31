import 'package:apexduanju/widgets/duo_reflow.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// [ReflowList]：两栏只给 iPhone Duo，且两种排法都按需加载。
void main() {
  const int total = 400;

  Future<Set<int>> pump(
    WidgetTester tester, {
    required TargetPlatform platform,
    required Size size,
    FakeViewPadding insets = FakeViewPadding.zero,
    bool stackColumns = true,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = insets
      ..viewPadding = insets;
    final Set<int> built = <int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReflowList(
            itemCount: total,
            stackColumns: stackColumns,
            itemBuilder: (BuildContext context, int index) {
              built.add(index);
              return SizedBox(
                key: ValueKey<int>(index),
                height: 120,
                child: Text('item $index'),
              );
            },
          ),
        ),
      ),
    );
    return built;
  }

  Rect item(WidgetTester tester, int index) =>
      tester.getRect(find.byKey(ValueKey<int>(index)));

  for (final (String name, TargetPlatform platform, Size size)
      in <(String, TargetPlatform, Size)>[
        ('Windows 1200 宽', TargetPlatform.windows, const Size(1200, 800)),
        ('安卓平板横屏', TargetPlatform.android, const Size(1280, 800)),
        ('iPad 横屏', TargetPlatform.iOS, const Size(1180, 820)),
      ]) {
    testWidgets('$name：不是 iPhone Duo，够宽也只有一列，按需加载', (
      WidgetTester tester,
    ) async {
      final Set<int> built = await pump(tester, platform: platform, size: size);
      expect(item(tester, 1).top, item(tester, 0).bottom, reason: '上下排');
      expect(item(tester, 1).left, item(tester, 0).left);
      expect(built.length, lessThan(30), reason: '只建视口附近的条目');
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final bool stackColumns in <bool>[true, false]) {
    testWidgets('iPhone Duo 内屏横向：两栏（stackColumns: $stackColumns），'
        '只建视口附近的条目', (WidgetTester tester) async {
      final Set<int> built = await pump(
        tester,
        platform: TargetPlatform.iOS,
        size: const Size(951, 669),
        insets: const FakeViewPadding(right: 84, bottom: 34),
        stackColumns: stackColumns,
      );
      // 0 在左、1 在右，同一行；2 回到左栏、接在 0 下面。
      expect(item(tester, 1).top, item(tester, 0).top);
      expect(item(tester, 1).left, greaterThan(item(tester, 0).right));
      expect(item(tester, 2).left, item(tester, 0).left);
      expect(item(tester, 2).top, item(tester, 0).bottom);
      expect(built.length, lessThan(40));
      expect(built.contains(total - 1), isFalse);

      final double leftColumn = item(tester, 0).left;
      final double rightColumn = item(tester, 1).left;

      // 滚到底，末尾两项也在各自的栏里（开头的条目此时已被回收）。
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -30000));
      await tester.pumpAndSettle();
      for (int i = 0; i < 12; i++) {
        if (find.byKey(const ValueKey<int>(total - 1)).evaluate().isNotEmpty) {
          break;
        }
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -30000),
        );
        await tester.pumpAndSettle();
      }
      expect(item(tester, total - 1).left, rightColumn);
      expect(item(tester, total - 2).left, leftColumn);
      expect(find.byKey(const ValueKey<int>(0)), findsNothing);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
