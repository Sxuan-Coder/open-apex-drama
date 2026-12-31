import 'package:apexduanju/widgets/duo_layout.dart';
import 'package:apexduanju/widgets/page_header.dart';
import 'package:apexduanju/widgets/page_layout.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';

ReservedRegion _camera(Rect bounds) => ReservedRegion(
  kind: ReservedRegionKind.occlusion,
  bounds: bounds,
  isActive: true,
);

void main() {
  group('DuoPose.resolve', () {
    test('单侧安全区且无顶部安全区时为竖栏姿态', () {
      final DuoPose? pose = DuoPose.resolve(
        const EdgeInsets.only(right: 84, bottom: 34),
      );
      expect(pose, const DuoPose(onLeft: false, stripWidth: 84));
    });

    test('左侧安全区时竖栏在左', () {
      expect(
        DuoPose.resolve(const EdgeInsets.only(left: 84)),
        const DuoPose(onLeft: true, stripWidth: 84),
      );
    });

    test('内屏竖向、普通 iPhone 横竖、iPad 都不是竖栏姿态', () {
      for (final EdgeInsets insets in const <EdgeInsets>[
        EdgeInsets.only(top: 82, bottom: 34),
        EdgeInsets.only(top: 59, bottom: 34),
        EdgeInsets.only(left: 59, right: 59, bottom: 21),
        EdgeInsets.only(top: 24, bottom: 20),
        EdgeInsets.zero,
      ]) {
        expect(DuoPose.resolve(insets), isNull, reason: '$insets');
      }
    });
  });

  group('duoStripInsets', () {
    const DuoPose pose = DuoPose(onLeft: false, stripWidth: 84);
    const Size window = Size(951, 669);

    test('还没收到区域数据时按状态区最大高度让位', () {
      expect(
        duoStripInsets(window, pose, const <ReservedRegion>[]),
        (top: 170.0, bottom: 24.0),
      );
    });

    test('状态区在上方时控件从它下沿开始', () {
      expect(
        duoStripInsets(window, pose, <ReservedRegion>[
          _camera(const Rect.fromLTWH(867, 0, 84, 140)),
        ]),
        (top: 140.0, bottom: 24.0),
      );
    });

    test('反向横屏状态区在下方时控件停在它上沿之上', () {
      expect(
        duoStripInsets(window, pose, <ReservedRegion>[
          _camera(const Rect.fromLTWH(867, 529, 84, 140)),
        ]),
        (top: 24.0, bottom: 151.0),
      );
    });

    test('上一姿态残留、落在竖栏外的区域被忽略', () {
      expect(
        duoStripInsets(window, pose, <ReservedRegion>[
          _camera(const Rect.fromLTWH(300, 0, 84, 60)),
        ]),
        (top: 170.0, bottom: 24.0),
      );
    });
  });

  group('AdaptivePage', () {
    late double contentWidth;
    late double pagePadding;

    Future<void> pump(
      WidgetTester tester,
      Size size,
      FakeViewPadding insets, {
      bool showBack = true,
    }) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size
        ..padding = insets
        ..viewPadding = insets;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdaptivePage(
              showBack: showBack,
              child: Column(
                children: <Widget>[
                  PageHeader(title: '标题', showBack: showBack),
                  Expanded(
                    child: SafeArea(
                      child: Builder(
                        builder: (BuildContext context) {
                          contentWidth = pageContentWidth(context);
                          pagePadding = horizontalPagePadding(context);
                          return const SizedBox.expand(key: Key('body'));
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('竖栏姿态：内容让开竖栏，返回键移进竖栏且只有一个', (tester) async {
      await pump(
        tester,
        const Size(951, 669),
        const FakeViewPadding(right: 84, bottom: 34),
      );
      expect(tester.getRect(find.byKey(const Key('body'))).right, 867);
      expect(contentWidth, 867 - 32);
      expect(pagePadding, 16);
      expect(find.byTooltip('返回'), findsOneWidget);
      final Rect back = tester.getRect(find.byTooltip('返回'));
      expect(back.left, greaterThanOrEqualTo(867));
      expect(back.right, lessThanOrEqualTo(951));
      expect(back.top, greaterThanOrEqualTo(170));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('不需要返回键时竖栏里不放', (tester) async {
      await pump(
        tester,
        const Size(951, 669),
        const FakeViewPadding(right: 84, bottom: 34),
        showBack: false,
      );
      expect(find.byTooltip('返回'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('内屏竖向：保持横向标题栏，返回键在左上', (tester) async {
      await pump(
        tester,
        const Size(669, 951),
        const FakeViewPadding(top: 82, bottom: 34),
      );
      expect(contentWidth, 669 - 32);
      expect(tester.getRect(find.byTooltip('返回')).left, lessThan(60));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('普通 iPhone 横屏：两侧刘海都让开', (tester) async {
      await pump(
        tester,
        const Size(874, 402),
        const FakeViewPadding(left: 59, right: 59, bottom: 21),
      );
      final Rect body = tester.getRect(find.byKey(const Key('body')));
      expect(body.left, 59);
      expect(body.right, 874 - 59);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
