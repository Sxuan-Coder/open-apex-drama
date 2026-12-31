import 'package:apexduanju/widgets/edge_swipe_back.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记下手势层报过来的每一步。
class _RecordingDrag implements SwipeBackDrag {
  double moved = 0;
  double? endVelocity;

  @override
  void update(double fraction) => moved += fraction;

  @override
  void end(double velocity) => endVelocity = velocity;
}

void main() {
  late List<_RecordingDrag> drags;
  late int scrubs;
  late int taps;
  late int verticals;

  setUp(() {
    drags = <_RecordingDrag>[];
    scrubs = 0;
    taps = 0;
    verticals = 0;
  });

  Future<void> pump(
    WidgetTester tester, {
    bool canStart = true,
    EdgeInsets padding = EdgeInsets.zero,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: padding),
            child: EdgeSwipeBack(
              canStart: () => canStart,
              onStart: () {
                final _RecordingDrag drag = _RecordingDrag();
                drags.add(drag);
                return drag;
              },
              // 底下是一块同样认横滑的区域，相当于播放页的拖动调进度。
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
                onHorizontalDragStart: (_) => scrubs++,
                onHorizontalDragUpdate: (_) {},
                onVerticalDragStart: (_) => verticals++,
                onVerticalDragUpdate: (_) {},
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('从左边缘向右拖：开始一次跟手返回，底下的横滑不触发', (WidgetTester tester) async {
    await pump(tester);
    final TestGesture gesture = await tester.startGesture(const Offset(6, 300));
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(drags, hasLength(1));
    final double start = drags.single.moved;
    await gesture.moveBy(const Offset(100, 0));
    await gesture.moveBy(const Offset(150, 0));
    await tester.pump();
    expect(
      drags.single.moved - start,
      moreOrLessEquals(0.25),
      reason: '位移按页面宽度的比例报：250 / 1000',
    );
    expect(drags.single.endVelocity, isNull, reason: '手还没抬');
    await gesture.up();
    await tester.pump();
    expect(drags.single.endVelocity, isNotNull);
    expect(scrubs, 0);
  });

  testWidgets('往回拖时位移是负的', (WidgetTester tester) async {
    await pump(tester);
    final TestGesture gesture = await tester.startGesture(const Offset(6, 300));
    await gesture.moveBy(const Offset(30, 0));
    await gesture.moveBy(const Offset(200, 0));
    final double far = drags.single.moved;
    await gesture.moveBy(const Offset(-120, 0));
    expect(drags.single.moved - far, moreOrLessEquals(-0.12));
    await gesture.up();
  });

  testWidgets('松手时把甩的速度按页宽比例报出去', (WidgetTester tester) async {
    await pump(tester);
    await tester.flingFrom(const Offset(6, 300), const Offset(300, 0), 2000);
    await tester.pump();
    expect(drags.single.endVelocity, greaterThan(1.0), reason: '2000pt/s ÷ 1000pt');
  });

  testWidgets('离开边缘起手的横滑归底下', (WidgetTester tester) async {
    await pump(tester);
    await tester.dragFrom(const Offset(60, 300), const Offset(140, 0));
    await tester.pump();
    expect(drags, isEmpty);
    expect(scrubs, 1);
  });

  testWidgets('边缘上的点按与竖滑照常落到底下', (WidgetTester tester) async {
    await pump(tester);
    await tester.tapAt(const Offset(6, 300));
    await tester.pump();
    expect(taps, 1);
    await tester.dragFrom(const Offset(6, 300), const Offset(0, 140));
    await tester.pump();
    expect(verticals, 1);
    expect(drags, isEmpty);
  });

  testWidgets('此刻不能返回时不占手势，边缘横滑归底下', (WidgetTester tester) async {
    await pump(tester, canStart: false);
    await tester.dragFrom(const Offset(6, 300), const Offset(140, 0));
    await tester.pump();
    expect(drags, isEmpty);
    expect(scrubs, 1);
  });

  testWidgets('左侧有安全区（竖栏在左）时，边缘区域跟着加宽', (WidgetTester tester) async {
    await pump(tester, padding: const EdgeInsets.only(left: 84));
    await tester.dragFrom(const Offset(70, 300), const Offset(140, 0));
    await tester.pump();
    expect(drags, hasLength(1));
    await tester.dragFrom(const Offset(100, 300), const Offset(140, 0));
    await tester.pump();
    expect(drags, hasLength(1));
    expect(scrubs, 1);
  });

  testWidgets('拖到一半被拿掉：仍会收尾', (WidgetTester tester) async {
    await pump(tester);
    final TestGesture gesture = await tester.startGesture(const Offset(6, 300));
    await gesture.moveBy(const Offset(30, 0));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(drags.single.endVelocity, 0);
    await gesture.up();
  });
}
