import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/player/playback_health.dart';

import 'support/fake_clock.dart';

void main() {
  late FakeClock clock;
  late PlaybackHealth health;

  setUp(() {
    clock = FakeClock();
    health = PlaybackHealth();
  });

  bool check({
    required Duration position,
    bool playing = true,
    bool foreground = true,
  }) {
    return health.stalled(
      position: position,
      playing: playing,
      foreground: foreground,
      now: clock.now(),
    );
  }

  test('首次调用只记录基线，不判定停滞', () {
    expect(check(position: const Duration(seconds: 5)), isFalse);
  });

  test('进度推进会重置计时', () {
    expect(check(position: Duration.zero), isFalse);
    clock.advance(const Duration(seconds: 19));
    expect(check(position: const Duration(seconds: 1)), isFalse);
    clock.advance(const Duration(seconds: 19));
    expect(check(position: const Duration(seconds: 1)), isFalse);
  });

  test('播放中且前台，进度 20 秒不动判定停滞', () {
    expect(check(position: Duration.zero), isFalse);
    clock.advance(PlaybackHealth.stallTimeout - const Duration(seconds: 1));
    expect(check(position: Duration.zero), isFalse);
    clock.advance(const Duration(seconds: 1));
    expect(check(position: Duration.zero), isTrue);
  });

  test('暂停或后台不判定停滞', () {
    expect(check(position: Duration.zero, playing: false), isFalse);
    clock.advance(const Duration(seconds: 30));
    expect(check(position: Duration.zero, playing: false), isFalse);

    health.reset();
    expect(check(position: Duration.zero, foreground: false), isFalse);
    clock.advance(const Duration(seconds: 30));
    expect(check(position: Duration.zero, foreground: false), isFalse);
  });

  test('reset 清除基线', () {
    expect(check(position: Duration.zero), isFalse);
    clock.advance(const Duration(seconds: 30));
    health.reset();
    expect(check(position: Duration.zero), isFalse);
  });
}
