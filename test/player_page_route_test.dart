import 'package:apexduanju/player/player_page_route.dart';
import 'package:apexduanju/widgets/edge_swipe_back.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 播放页路由的跟手返回，用一张普通页面代替播放页。
void main() {
  const Key page = Key('page');
  late int popInvoked;

  setUp(() => popInvoked = 0);

  Future<bool?> Function() resultOf = () async => null;

  Future<void> open(WidgetTester tester, {bool canPop = true}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () {
                  final Future<bool?> result = Navigator.of(context).push<bool>(
                    PlayerPageRoute(
                      builder: (BuildContext context) => PopScope(
                        canPop: canPop,
                        onPopInvokedWithResult: (bool didPop, _) {
                          if (didPop) {
                            popInvoked++;
                          }
                        },
                        child: Builder(
                          builder: (BuildContext context) {
                            final PlayerPageRoute route =
                                ModalRoute.of(context)! as PlayerPageRoute;
                            return EdgeSwipeBack(
                              canStart: () => route.popGestureEnabled,
                              onStart: route.startSwipeBack,
                              child: const ColoredBox(
                                key: page,
                                color: Colors.black,
                                child: SizedBox.expand(),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  );
                  resultOf = () => result;
                },
                child: const Text('首页'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(find.byKey(page), findsOneWidget);
  }

  double left(WidgetTester tester) => tester.getTopLeft(find.byKey(page)).dx;

  /// 从左边缘慢慢拖出 [distance]（不算起步的判定距离）。
  Future<TestGesture> dragOut(WidgetTester tester, double distance) async {
    final TestGesture gesture = await tester.startGesture(const Offset(6, 300));
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 100));
    final double start = left(tester);
    const int steps = 10;
    for (int i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(distance / steps, 0));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(left(tester), moreOrLessEquals(start + distance, epsilon: 0.5));
    return gesture;
  }

  testWidgets('进场与点返回键退场仍是淡入淡出，页面不平移', (WidgetTester tester) async {
    await open(tester);
    Navigator.of(tester.element(find.byKey(page))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(left(tester), 0);
    final FadeTransition fade = tester.widget(
      find.ancestor(of: find.byKey(page), matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(find.byKey(page), findsNothing);
  });

  testWidgets('跟手：页面随手指平移、不变淡，底下那一页露出来', (WidgetTester tester) async {
    await open(tester);
    expect(find.text('首页'), findsNothing, reason: '平时底下那一页被盖住，不参与绘制');
    final TestGesture gesture = await dragOut(tester, 300);
    expect(find.text('首页'), findsOneWidget);
    final FadeTransition fade = tester.widget(
      find.ancestor(of: find.byKey(page), matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, 1);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('停住后在半屏以内松手：弹回原位，没有出栈', (WidgetTester tester) async {
    await open(tester);
    final TestGesture gesture = await dragOut(tester, 300);
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(left(tester), inExclusiveRange(0, 330), reason: '弹回有过程');
    await tester.pumpAndSettle();
    expect(left(tester), 0);
    expect(popInvoked, 0);
    expect(find.text('首页'), findsNothing);
    expect(
      Navigator.of(tester.element(find.byKey(page))).userGestureInProgress,
      isFalse,
    );
    // 弹回后还能再来一次。
    final TestGesture again = await dragOut(tester, 100);
    await again.up();
    await tester.pumpAndSettle();
    expect(left(tester), 0);
  });

  testWidgets('拖过半屏松手：从当前位置继续滑出去，出栈且返回值为空', (WidgetTester tester) async {
    await open(tester);
    final TestGesture gesture = await dragOut(tester, 600);
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(left(tester), greaterThan(630), reason: '接着往外滑，不跳回原位重来');
    await tester.pumpAndSettle();
    expect(find.byKey(page), findsNothing);
    expect(find.text('首页'), findsOneWidget);
    expect(popInvoked, 1, reason: '走的是正常出栈，PopScope 收到通知');
    expect(await resultOf(), isNull);
    expect(
      Navigator.of(tester.element(find.text('首页'))).userGestureInProgress,
      isFalse,
    );
  });

  testWidgets('拖得不远但向右一甩：返回', (WidgetTester tester) async {
    await open(tester);
    await tester.flingFrom(const Offset(6, 300), const Offset(200, 0), 2500);
    await tester.pumpAndSettle();
    expect(find.byKey(page), findsNothing);
    expect(popInvoked, 1);
  });

  testWidgets('拖过半屏但往回一甩：弹回', (WidgetTester tester) async {
    await open(tester);
    // 速度按事件自带的时间戳估，所以每一步都带上。
    Duration at = Duration.zero;
    final TestGesture gesture = await tester.startGesture(const Offset(6, 300));
    at += const Duration(milliseconds: 16);
    await gesture.moveBy(const Offset(30, 0), timeStamp: at);
    at += const Duration(milliseconds: 16);
    await gesture.moveBy(const Offset(700, 0), timeStamp: at);
    await tester.pump();
    expect(left(tester), greaterThan(500));
    at += const Duration(milliseconds: 500);
    for (int i = 0; i < 5; i++) {
      at += const Duration(milliseconds: 10);
      await gesture.moveBy(const Offset(-30, 0), timeStamp: at);
    }
    await tester.pump();
    expect(left(tester), greaterThan(500), reason: '松手时仍在半屏以外');
    await gesture.up(timeStamp: at);
    await tester.pumpAndSettle();
    expect(find.byKey(page), findsOneWidget);
    expect(left(tester), 0);
    expect(popInvoked, 0);
  });

  testWidgets('被 PopScope 拦住时不认边缘返回', (WidgetTester tester) async {
    await open(tester, canPop: false);
    await tester.dragFrom(const Offset(6, 300), const Offset(700, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(page), findsOneWidget);
    expect(left(tester), 0);
  });
}
