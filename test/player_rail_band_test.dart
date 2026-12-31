import 'package:apexduanju/widgets/player_action_rail.dart';
import 'package:apexduanju/widgets/player_rail_band.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 压在画面上的操作栏怎么摆（[PlayerRailBand]）、放不下怎么收
/// （[PlayerActionRail.fitHeight]）。
void main() {
  const Key sideKey = Key('side');
  const Key bottomKey = Key('bottom');

  /// 一段 [height] 高的骨架：顶栏 [top] 高，其余交给 [PlayerRailBand]。
  Future<void> pumpBand(
    WidgetTester tester, {
    required double height,
    required double top,
    required double bottom,
    required Widget side,
    double width = 600,
    double? center,
    VoidCallback? onBackgroundTap,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onBackgroundTap,
                  ),
                ),
                Column(
                  children: <Widget>[
                    SizedBox(height: top, width: width),
                    Expanded(
                      child: PlayerRailBand(
                        sideCenter: center ?? height / 2,
                        side: KeyedSubtree(key: sideKey, child: side),
                        bottom: SizedBox(
                          key: bottomKey,
                          width: width - 40,
                          height: bottom,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  group('PlayerRailBand', () {
    testWidgets('放得下：靠右、中心落在窗格正中；底部控制列贴底居中', (WidgetTester tester) async {
      await pumpBand(
        tester,
        height: 560,
        top: 52,
        bottom: 110,
        side: const SizedBox(width: 32, height: 224),
      );
      final Rect side = tester.getRect(find.byKey(sideKey));
      expect(side.right, 600 - 10);
      expect(side.center.dy, 560 / 2);
      expect(
        tester.getRect(find.byKey(bottomKey)),
        const Rect.fromLTWH(20, 560 - 110, 560, 110),
      );
    });

    testWidgets('居中会压到顶栏：往下让，停在顶栏以下', (WidgetTester tester) async {
      await pumpBand(
        tester,
        height: 466,
        top: 150,
        bottom: 60,
        side: const SizedBox(width: 32, height: 224),
      );
      final Rect side = tester.getRect(find.byKey(sideKey));
      expect(side.top, 150 + 4);
      expect(side.bottom, lessThanOrEqualTo(466 - 60 - 4));
    });

    testWidgets('居中会压到底部控制列：往上让，停在它以上', (WidgetTester tester) async {
      await pumpBand(
        tester,
        height: 466,
        top: 52,
        bottom: 160,
        side: const SizedBox(width: 32, height: 224),
      );
      final Rect side = tester.getRect(find.byKey(sideKey));
      expect(side.bottom, 466 - 160 - 4);
      expect(side.top, greaterThanOrEqualTo(52 + 4));
    });

    testWidgets('空隙比它矮：高度上限就是空隙，由它自己收拢', (WidgetTester tester) async {
      late BoxConstraints seen;
      await pumpBand(
        tester,
        height: 466,
        top: 100,
        bottom: 166,
        side: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) {
            seen = box;
            return SizedBox(width: 44, height: box.maxHeight);
          },
        ),
      );
      expect(seen.maxHeight, 466 - 100 - 166 - 8);
      final Rect side = tester.getRect(find.byKey(sideKey));
      expect((side.top, side.bottom), (104, 296));
    });

    testWidgets('空白处不拦点击，落到下面的画面手势层；操作栏和底部控制列照常接', (WidgetTester tester) async {
      int background = 0;
      int tapped = 0;
      await pumpBand(
        tester,
        height: 560,
        top: 52,
        bottom: 110,
        onBackgroundTap: () => background++,
        side: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => tapped++,
          child: const SizedBox(width: 32, height: 224),
        ),
      );
      await tester.tapAt(const Offset(200, 300));
      expect((background, tapped), (1, 0));
      await tester.tap(find.byKey(sideKey));
      expect((background, tapped), (1, 1));
    });

    testWidgets('没有操作栏：只剩贴底的控制列', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            height: 400,
            child: PlayerRailBand(
              bottom: SizedBox(key: bottomKey, width: 300, height: 90),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final Rect bottom = tester.getRect(find.byKey(bottomKey));
      expect(bottom.height, 90);
      expect(bottom.bottom, tester.getRect(find.byType(PlayerRailBand)).bottom);
    });
  });

  group('PlayerActionRail.fitHeight', () {
    final List<String> tapped = <String>[];
    final List<PlayerRailItem> items = <PlayerRailItem>[
      for (final (String label, IconData icon, double gap)
          in <(String, IconData, double)>[
            ('弹幕开', Icons.subtitles_rounded, 0),
            ('设置', Icons.tune_rounded, 10),
            ('收藏', Icons.star_border_rounded, 18),
            ('分享', Icons.share_rounded, 20),
          ])
        PlayerRailItem(
          icon: icon,
          label: label,
          gapBefore: gap,
          onTap: () => tapped.add(label),
        ),
    ];

    Future<void> pumpRail(
      WidgetTester tester, {
      required double height,
      double textScale = 1,
      bool fitHeight = true,
    }) async {
      tapped.clear();
      await tester.pumpWidget(
        MaterialApp(
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height),
                child: PlayerActionRail(items: items, fitHeight: fitHeight),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('放得下：带文字的一列，与不设上限时一模一样', (WidgetTester tester) async {
      await pumpRail(tester, height: 600, fitHeight: false);
      final Size natural = tester.getSize(find.byType(PlayerActionRail));
      await pumpRail(tester, height: 600);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(PlayerActionRail)), natural);
      expect(find.text('分享'), findsOneWidget);
      // 高度刚好够也照样带文字。
      await pumpRail(tester, height: natural.height + 4);
      expect(tester.takeException(), isNull);
      expect(find.text('分享'), findsOneWidget);
    });

    for (final double scale in <double>[1.0, 1.3, 2.0]) {
      testWidgets('x$scale 放不下带文字的：只留图标，四项都在、每项 44pt，不溢出', (
        WidgetTester tester,
      ) async {
        await pumpRail(tester, height: 190, textScale: scale);
        expect(tester.takeException(), isNull);
        expect(find.text('分享'), findsNothing);
        expect(
          tester.getSize(find.byType(PlayerActionRail)).height,
          lessThanOrEqualTo(190),
        );
        for (final String tip in <String>['弹幕开', '设置', '收藏', '分享']) {
          expect(tester.getSize(find.byTooltip(tip)), const Size(44, 44));
        }
        await tester.tap(find.byTooltip('收藏'));
        expect(tapped, <String>['收藏']);
      });
    }

    testWidgets('连四个图标都放不下：末尾收进「更多」，功能不减', (WidgetTester tester) async {
      await pumpRail(tester, height: 140);
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('弹幕开'), findsOneWidget);
      expect(find.byTooltip('设置'), findsOneWidget);
      expect(find.byTooltip('收藏'), findsNothing);
      await tester.tap(find.byTooltip('更多'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('分享'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tapped, <String>['分享']);
    });
  });
}
