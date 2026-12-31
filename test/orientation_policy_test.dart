import 'package:apexduanju/player/orientation_policy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';

/// 方向锁策略：iOS 大窗口与铰链打开的折叠屏从不加锁，外屏的锁在展开后
/// 放开、合上后恢复；其它平台与小窗口原样下发。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const List<DeviceOrientation> portrait = <DeviceOrientation>[
    DeviceOrientation.portraitUp,
  ];
  const List<DeviceOrientation> landscape = <DeviceOrientation>[
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];
  const Size outer = Size(466, 678);
  const Size inner = Size(951, 669);
  // 内屏上比 600 窄 / 矮的窗口：Split View 半屏、被别的应用的画中画压矮。
  const Size splitHalf = Size(475.5, 669);
  const Size pipShortened = Size(951, 430);
  late List<List<Object?>> calls;
  late OrientationPolicy policy;
  late ValueNotifier<HingeStatus> hinge;

  setUp(() {
    calls = <List<Object?>>[];
    policy = OrientationPolicy();
    hinge = ValueNotifier<HingeStatus>(HingeStatus.unknown);
    addTearDown(hinge.dispose);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (
          MethodCall call,
        ) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            calls.add(call.arguments as List<Object?>);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
  });

  void use(WidgetTester tester, TargetPlatform platform, Size size) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
  }

  /// 铰链状态经 [DuoMediaQuery] 注入，位置与 ApexApp 里的折痕桥接相同。
  Future<void> pumpScope(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      builder: (BuildContext context, Widget? child) =>
          ValueListenableBuilder<HingeStatus>(
            valueListenable: hinge,
            builder: (BuildContext context, HingeStatus status, _) =>
                DuoMediaQuery(
                  data: FoldableData.unsupported.copyWith(status: status),
                  child: OrientationPolicyScope(policy: policy, child: child!),
                ),
          ),
      home: const SizedBox.shrink(),
    ),
  );

  Future<void> move(WidgetTester tester, Size size, HingeStatus status) async {
    tester.view.physicalSize = size * 3;
    hinge.value = status;
    await tester.pump();
  }

  testWidgets('iPhone Duo 内屏只放开、不加锁', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, inner);
    policy.sync(duo: true);
    policy.request(portrait);
    expect(calls, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPad 这样的 iOS 大窗口不是 iPhone Duo：原样下发', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, const Size(1180, 820));
    await pumpScope(tester);
    policy.request(portrait);
    expect(calls, <List<Object?>>[
      <Object?>['DeviceOrientation.portraitUp'],
    ]);
    expect(policy.neverLocksNow, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS 小窗口与安卓大窗口原样下发', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, outer);
    policy.request(portrait);
    use(tester, TargetPlatform.android, const Size(1280, 800));
    policy.request(portrait);
    expect(calls, <List<Object?>>[
      <Object?>['DeviceOrientation.portraitUp'],
      <Object?>['DeviceOrientation.portraitUp'],
    ]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('外屏留下的锁在展开后放开一次，与播放页是否还在无关', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, outer);
    // 外屏的状态区在侧边竖栏里：凭这个姿态认出是 iPhone Duo，铰链数据
    // 还没到也照样放开。
    const FakeViewPadding strip = FakeViewPadding(right: 84 * 3);
    tester.view.padding = strip;
    tester.view.viewPadding = strip;
    await pumpScope(tester);
    policy.request(portrait);
    tester.view.physicalSize = inner * 3;
    await tester.pump();
    expect(calls, hasLength(2));
    expect(calls.last, isEmpty);
    // 再转个方向：已经没有锁，不重复下发。
    tester.view.physicalSize = inner.flipped * 3;
    await tester.pump();
    expect(calls, hasLength(2));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('没锁过方向时展开不产生通道调用', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, outer);
    await pumpScope(tester);
    tester.view.physicalSize = inner * 3;
    await tester.pump();
    expect(calls, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('铰链打开时再窄的内屏窗口也不加锁', (WidgetTester tester) async {
    for (final (Size size, HingeStatus status) in <(Size, HingeStatus)>[
      (splitHalf, HingeStatus.fullyOpen),
      (splitHalf, HingeStatus.partiallyOpen),
      (pipShortened, HingeStatus.fullyOpen),
    ]) {
      use(tester, TargetPlatform.iOS, size);
      hinge.value = status;
      await pumpScope(tester);
      policy.request(landscape);
      expect(calls, isEmpty, reason: '$size $status');
      expect(policy.neverLocksNow, isTrue, reason: '$size $status');
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('判据：铰链合上或未知时 iPhone Duo 看尺寸，安卓不受铰链影响', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(
      OrientationPolicy.neverLocks(outer, hinge: HingeStatus.closed),
      isFalse,
    );
    expect(OrientationPolicy.neverLocks(outer), isFalse);
    expect(
      OrientationPolicy.neverLocks(inner, hinge: HingeStatus.closed, duo: true),
      isTrue,
      reason: '铰链数据滞后时尺寸规则仍然兜底',
    );
    expect(
      OrientationPolicy.neverLocks(inner, hinge: HingeStatus.closed),
      isFalse,
      reason: '没认出是 iPhone Duo（如 iPad）时不看尺寸',
    );
    expect(
      OrientationPolicy.neverLocks(splitHalf, hinge: HingeStatus.fullyOpen),
      isTrue,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(
      OrientationPolicy.neverLocks(splitHalf, hinge: HingeStatus.fullyOpen),
      isFalse,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('外屏的锁在 Split View 半屏里放开', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, outer);
    hinge.value = HingeStatus.closed;
    await pumpScope(tester);
    policy.request(landscape);
    await move(tester, splitHalf, HingeStatus.fullyOpen);
    expect(calls, hasLength(2));
    expect(calls.last, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('外屏退出全屏留下的竖屏锁：展开放开，合上后恢复', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, outer);
    hinge.value = HingeStatus.closed;
    await pumpScope(tester);
    policy.request(portrait);
    await move(tester, inner, HingeStatus.fullyOpen);
    expect(calls.last, isEmpty);
    await move(tester, outer, HingeStatus.closed);
    expect(calls, hasLength(3));
    expect(calls.last, <Object?>['DeviceOrientation.portraitUp']);
    // 已经恢复：再有尺寸变化不重复下发。
    await move(tester, outer.flipped, HingeStatus.closed);
    expect(calls, hasLength(3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('内屏上的请求不下发，合回外屏后才生效；放开的请求不留锁', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, inner);
    hinge.value = HingeStatus.fullyOpen;
    await pumpScope(tester);
    policy.request(landscape);
    expect(calls, isEmpty);
    await move(tester, outer.flipped, HingeStatus.closed);
    expect(calls, <List<Object?>>[
      <Object?>[
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ],
    ]);
    await move(tester, inner, HingeStatus.fullyOpen);
    policy.request(const <DeviceOrientation>[]);
    await move(tester, outer, HingeStatus.closed);
    expect(calls, hasLength(2));
    expect(calls.last, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('铰链先合上、窗口后变小：两者都到位才恢复', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, outer);
    hinge.value = HingeStatus.closed;
    await pumpScope(tester);
    policy.request(portrait);
    await move(tester, inner, HingeStatus.fullyOpen);
    await move(tester, inner, HingeStatus.closed);
    expect(calls, hasLength(2), reason: '窗口还是内屏尺寸');
    await move(tester, outer, HingeStatus.closed);
    expect(calls, hasLength(3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('debugReset 清掉记住的锁与铰链状态', (WidgetTester tester) async {
    use(tester, TargetPlatform.iOS, outer);
    hinge.value = HingeStatus.closed;
    await pumpScope(tester);
    policy.request(portrait);
    await move(tester, inner, HingeStatus.fullyOpen);
    policy.debugReset();
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.physicalSize = outer * 3;
    hinge.value = HingeStatus.unknown;
    await pumpScope(tester);
    expect(calls, hasLength(2), reason: '重置后没有可恢复的锁');
    expect(policy.neverLocksNow, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
