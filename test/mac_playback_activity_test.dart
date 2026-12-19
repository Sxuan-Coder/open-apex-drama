import 'package:apexduanju/player/mac_playback_activity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<MethodCall> calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    MacPlaybackActivity.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MacPlaybackActivity.channel, (
          MethodCall call,
        ) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    MacPlaybackActivity.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MacPlaybackActivity.channel, null);
  });

  testWidgets(
    'macOS 平台按引用计数去重调用原生保活通道',
    (WidgetTester tester) async {
      final Object ownerA = Object();
      final Object ownerB = Object();

      MacPlaybackActivity.setActive(ownerA, true);
      MacPlaybackActivity.setActive(ownerA, true);
      MacPlaybackActivity.setActive(ownerB, true);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'setActive');
      expect(calls.single.arguments, isTrue);

      MacPlaybackActivity.setActive(ownerA, false);
      expect(calls, hasLength(1), reason: '仍有其他活跃播放者时不能提前释放');

      MacPlaybackActivity.setActive(ownerB, false);
      expect(calls, hasLength(2));
      expect(calls.last.method, 'setActive');
      expect(calls.last.arguments, isFalse);

      MacPlaybackActivity.setActive(ownerB, false);
      expect(calls, hasLength(2), reason: '重复释放应保持幂等');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    '非 macOS 平台不触发原生保活通道',
    (WidgetTester tester) async {
      final Object owner = Object();
      MacPlaybackActivity.setActive(owner, true);
      MacPlaybackActivity.setActive(owner, false);
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
