import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/danmaku_cue.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/playback_health.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// 测试专用仓库：返回一条带备用地址的流，其余接口复用 Mock 实现。
class _BackupPlaybackRepository implements PlaybackRepository {
  _BackupPlaybackRepository(this._bundle);

  final PlaybackBundle _bundle;
  final MockPlaybackRepository _base = MockPlaybackRepository();

  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) =>
      _base.episodes(seriesId);

  @override
  Future<PlaybackBundle> resolve(String episodeId) async => _bundle;

  @override
  Future<PlaybackBundle> resolveForPlayback(String episodeId) =>
      resolve(episodeId);

  @override
  void invalidate(String episodeId) {}

  @override
  Future<List<DanmakuCue>> danmaku(String seriesId, String episodeId) =>
      _base.danmaku(seriesId, episodeId);
}

void main() {
  late FakeClock clock;
  late List<FakePlatformPlayer> created;

  setUp(() {
    clock = FakeClock();
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  PlayerEnvironment environment() => PlayerEnvironment(
    now: clock.now,
    platformPlayerFactory: () {
      final FakePlatformPlayer player = FakePlatformPlayer();
      created.add(player);
      return player;
    },
  );

  testWidgets('进度停滞 20 秒后用备用地址重开', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // widget 测试默认 lifecycleState 为 null，而停滞检测只在前台触发。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    const String backup = 'https://cdn.example/backup.m3u8';
    final PlaybackBundle bundle = PlaybackBundle(
      episodeId: 'mock-hero-ep1',
      streams: <StreamInfo>[
        StreamInfo(
          definition: '720p',
          url: 'https://cdn.example/main.m3u8',
          backupUrl: backup,
          height: 720,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            _BackupPlaybackRepository(bundle),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(drama: mockHero, environment: environment()),
        ),
      ),
    );
    // 仓库有 300ms 延迟，开流前还要等一帧再等 350ms。
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();

    expect(
      created.single.calls.any((String call) => call.startsWith('open:')),
      isTrue,
      reason: '首播应已开流',
    );

    // 定时器首次触发只记录基线；墙钟推进 20 秒后再触发才判定停滞。
    // position 始终是 Duration.zero，FakePlatformPlayer 不会自行推进。
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    clock.advance(PlaybackHealth.stallTimeout);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(
      created.single.calls.contains('open:$backup'),
      isTrue,
      reason: '停滞恢复应改用备用地址',
    );
  });
}
