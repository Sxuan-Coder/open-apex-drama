import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/player/playback_recovery.dart';

StreamInfo _stream({String backup = ''}) => StreamInfo(
      definition: '720p',
      url: 'https://cdn.example/main.m3u8',
      backupUrl: backup,
    );

void main() {
  late PlaybackRecovery recovery;

  setUp(() => recovery = PlaybackRecovery());

  test('有备用地址时先走 backup，再 refresh，最后 stop', () {
    final StreamInfo stream = _stream(backup: 'https://cdn.example/b.m3u8');
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
    expect(recovery.next(stream), PlaybackRecoveryAction.refresh);
    expect(recovery.next(stream), PlaybackRecoveryAction.stop);
  });

  test('没有备用地址时直接 refresh', () {
    final StreamInfo stream = _stream();
    expect(recovery.next(stream), PlaybackRecoveryAction.refresh);
    expect(recovery.next(stream), PlaybackRecoveryAction.stop);
  });

  test('备用地址只尝试一次', () {
    final StreamInfo stream = _stream(backup: 'https://cdn.example/b.m3u8');
    recovery.next(stream);
    recovery.next(stream);
    recovery.next(stream);
    recovery.reset();
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
  });

  test('reset 后重新从 backup 开始', () {
    final StreamInfo stream = _stream(backup: 'https://cdn.example/b.m3u8');
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
    recovery.reset();
    expect(recovery.next(stream), PlaybackRecoveryAction.backup);
  });
}
