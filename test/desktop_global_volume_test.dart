import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// 桌面三端（Windows / macOS / Linux）全局统一音量：
/// - 在播放页调音量/静音后，退出该剧换新剧、重启应用、切到「看剧」流全部沿用；
/// - 取消静音恢复到「上次非零音量」（含拖到 0 静音后恢复），仅无有效历史值时兜底 50%；
/// - 移动端（Android / iOS）不读写该偏好，保持原有每页独立行为。
void main() {
  final Drama firstDrama = mockFeatured[0];
  final Drama secondDrama = mockFeatured[1];

  const List<TargetPlatform> desktopPlatforms = <TargetPlatform>[
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  ];

  const List<TargetPlatform> mobilePlatforms = <TargetPlatform>[
    TargetPlatform.android,
    TargetPlatform.iOS,
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    desktopAudioNotifier.value = const DesktopAudioState();
  });

  tearDown(() {
    desktopAudioNotifier.value = const DesktopAudioState();
  });

  Future<void> withPlatform(
    TargetPlatform platform,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// 底部控制栏里有两个 Slider：进度条（第一个）与音量条（第二个，宽度 90）。
  Finder volumeSliderFinder() => find.byType(Slider).last;

  Future<void> settlePlayer(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.pumpAndSettle();
  }

  Future<void> drainTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  Future<void> openDramaPlayer(
    WidgetTester tester, {
    required Drama drama,
    required List<FakePlatformPlayer> created,
    required FakeClock clock,
  }) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            key: ValueKey<String>('player-${drama.id}-${created.length}'),
            drama: drama,
            environment: PlayerEnvironment(
              now: clock.now,
              platformPlayerFactory: () {
                final FakePlatformPlayer player = FakePlatformPlayer();
                created.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    await settlePlayer(tester);
  }

  List<double> volumeCallsOf(FakePlatformPlayer player) {
    return player.calls
        .where((String c) => c.startsWith('volume:'))
        .map((String c) => double.parse(c.substring('volume:'.length)))
        .toList();
  }

  group('桌面三端全局音量偏好持久化', () {
    test('Windows / macOS / Linux 写入后均可启动恢复，高频更新尾合并落盘最终值', () async {
      for (final TargetPlatform platform in desktopPlatforms) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        desktopAudioNotifier.value = const DesktopAudioState();

        await withPlatform(platform, () async {
          final List<Future<void>> writes = <Future<void>>[
            saveDesktopAudioState(volume: 0.8, muted: false),
            saveDesktopAudioState(volume: 0.55, muted: false),
            saveDesktopAudioState(volume: 0.35, muted: false),
          ];
          expect(desktopAudioNotifier.value.volume, closeTo(0.35, 0.0001));
          expect(
            desktopAudioNotifier.value.lastNonZeroVolume,
            closeTo(0.35, 0.0001),
          );
          expect(desktopAudioNotifier.value.muted, isFalse);
          await Future.wait<void>(writes);

          final SharedPreferences prefs = await SharedPreferences.getInstance();
          expect(
            prefs.getDouble('playback.desktopVolume.v1'),
            closeTo(0.35, 0.0001),
          );
          expect(prefs.getBool('playback.desktopMuted.v1'), isFalse);
          expect(
            prefs.getDouble('playback.desktopLastNonZeroVolume.v1'),
            closeTo(0.35, 0.0001),
          );

          // 模拟重启：清空内存态后调用 loadPlaybackPrefs() 恢复。
          desktopAudioNotifier.value = const DesktopAudioState();
          await loadPlaybackPrefs();
          expect(desktopAudioNotifier.value.volume, closeTo(0.35, 0.0001));
          expect(
            desktopAudioNotifier.value.lastNonZeroVolume,
            closeTo(0.35, 0.0001),
          );
          expect(desktopAudioNotifier.value.muted, isFalse);
        });
      }
    });

    test('兼容读取旧 playback.windowsVolume.v1 / playback.windowsMuted.v1', () async {
      await withPlatform(TargetPlatform.windows, () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.windowsVolume.v1': 0.28,
          'playback.windowsMuted.v1': true,
        });
        await loadPlaybackPrefs();
        expect(desktopAudioNotifier.value.volume, closeTo(0.28, 0.0001));
        expect(desktopAudioNotifier.value.muted, isTrue);
        expect(
          desktopAudioNotifier.value.lastNonZeroVolume,
          closeTo(0.28, 0.0001),
        );

        // 旧 key 存的是 0 音量且无历史非零值时，取消静音兜底为 50%。
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.windowsVolume.v1': 0.0,
          'playback.windowsMuted.v1': true,
        });
        await loadPlaybackPrefs();
        expect(desktopAudioNotifier.value.volume, 0.0);
        expect(desktopAudioNotifier.value.muted, isTrue);
        expect(
          desktopAudioNotifier.value.lastNonZeroVolume,
          kDesktopUnmuteFallbackVolume,
        );
      });
    });

    test('静音态、lastNonZeroVolume 与脏值回落不影响其他偏好', () async {
      await withPlatform(TargetPlatform.linux, () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.rate.v1': 1.5,
          'playback.desktopVolume.v1': 'invalid-type',
          'playback.desktopMuted.v1': 'not-a-bool',
          'playback.desktopLastNonZeroVolume.v1': 'bad',
        });
        await loadPlaybackPrefs();
        expect(playbackRateNotifier.value, 1.5);
        expect(desktopAudioNotifier.value.volume, kDefaultDesktopVolume);
        expect(desktopAudioNotifier.value.muted, isFalse);
        expect(
          desktopAudioNotifier.value.lastNonZeroVolume,
          kDefaultDesktopVolume,
        );

        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.desktopVolume.v1': 0.0,
          'playback.desktopMuted.v1': true,
          'playback.desktopLastNonZeroVolume.v1': 0.32,
        });
        await loadPlaybackPrefs();
        expect(desktopAudioNotifier.value.volume, 0.0);
        expect(desktopAudioNotifier.value.muted, isTrue);
        expect(
          desktopAudioNotifier.value.lastNonZeroVolume,
          closeTo(0.32, 0.0001),
        );

        // 无有效历史非零值且当前为 0 时，回落到 50% 兜底。
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback.desktopVolume.v1': 0.0,
          'playback.desktopMuted.v1': false,
          'playback.desktopLastNonZeroVolume.v1': 0.0,
        });
        await loadPlaybackPrefs();
        expect(desktopAudioNotifier.value.volume, 0.0);
        expect(desktopAudioNotifier.value.muted, isTrue);
        expect(
          desktopAudioNotifier.value.lastNonZeroVolume,
          kDesktopUnmuteFallbackVolume,
        );

        playbackRateNotifier.value = kDefaultPlaybackRate;
      });
    });

    test('移动端（Android / iOS）不读写桌面全局音量', () async {
      for (final TargetPlatform platform in mobilePlatforms) {
        await withPlatform(platform, () async {
          SharedPreferences.setMockInitialValues(<String, Object>{
            'playback.desktopVolume.v1': 0.25,
            'playback.desktopMuted.v1': true,
            'playback.desktopLastNonZeroVolume.v1': 0.25,
          });
          await loadPlaybackPrefs();
          expect(desktopAudioNotifier.value.volume, kDefaultDesktopVolume);
          expect(desktopAudioNotifier.value.muted, isFalse);

          await saveDesktopAudioState(volume: 0.4, muted: true);
          expect(desktopAudioNotifier.value.volume, kDefaultDesktopVolume);
          expect(desktopAudioNotifier.value.muted, isFalse);

          await toggleDesktopMute();
          expect(desktopAudioNotifier.value.muted, isFalse);
        });
      }
    });
  });

  group('桌面三端播放页跨剧与恢复上次非零音量', () {
    testWidgets(
      'Windows / macOS / Linux 调音量后退出该剧再开新剧，均沿用全局音量而非重置 100%',
      (WidgetTester tester) async {
        final List<FakePlatformPlayer> created = <FakePlatformPlayer>[];
        final FakeClock clock = FakeClock();

        await openDramaPlayer(
          tester,
          drama: firstDrama,
          created: created,
          clock: clock,
        );
        expect(created, hasLength(1));
        expect(created.first.state.volume, closeTo(100, 0.01));

        final Slider firstSlider = tester.widget<Slider>(volumeSliderFinder());
        firstSlider.onChangeStart?.call(1.0);
        firstSlider.onChanged!(0.35);
        firstSlider.onChangeEnd?.call(0.35);
        await tester.pumpAndSettle();

        expect(created.first.state.volume, closeTo(35, 0.01));
        expect(desktopAudioNotifier.value.volume, closeTo(0.35, 0.0001));
        expect(
          desktopAudioNotifier.value.lastNonZeroVolume,
          closeTo(0.35, 0.0001),
        );
        expect(desktopAudioNotifier.value.muted, isFalse);

        // 退出该剧并彻底销毁当前 PlayerScreen。
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        // 打开另一部新剧：首次下发音量就应为 35%，滑块同步停在 35%。
        await openDramaPlayer(
          tester,
          drama: secondDrama,
          created: created,
          clock: clock,
        );
        expect(created, hasLength(2));
        expect(created.last.state.volume, closeTo(35, 0.01));
        expect(
          volumeCallsOf(created.last).first,
          closeTo(35, 0.01),
          reason: '新剧开流后首次下发音量就应是全局值，不能先设 100 再改',
        );
        final Slider secondSlider = tester.widget<Slider>(volumeSliderFinder());
        expect(secondSlider.value, closeTo(0.35, 0.001));

        await drainTimers(tester);
      },
      variant: TargetPlatformVariant(desktopPlatforms.toSet()),
    );

    testWidgets(
      '取消静音精准恢复上次非零音量（含连续拖到 0、重启恢复、无历史值兜底 50% 与静音拖动不闪响）',
      (WidgetTester tester) async {
        await withPlatform(TargetPlatform.windows, () async {
          final List<FakePlatformPlayer> created = <FakePlatformPlayer>[];
          final FakeClock clock = FakeClock();

          await openDramaPlayer(
            tester,
            drama: firstDrama,
            created: created,
            clock: clock,
          );
          final Slider firstSlider = tester.widget<Slider>(volumeSliderFinder());
          firstSlider.onChangeStart?.call(1.0);
          firstSlider.onChanged!(0.30);
          firstSlider.onChangeEnd?.call(0.30);
          await tester.pump();

          // 1) 30% 点静音 -> 换剧保持静音 -> 取消静音恢复 30%。
          await tester.tap(find.byTooltip('静音'));
          await tester.pumpAndSettle();
          expect(created.first.state.volume, 0);
          expect(desktopAudioNotifier.value.muted, isTrue);
          expect(desktopAudioNotifier.value.lastNonZeroVolume, closeTo(0.30, 0.0001));

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await openDramaPlayer(
            tester,
            drama: secondDrama,
            created: created,
            clock: clock,
          );
          final FakePlatformPlayer secondPlayer = created.last;
          expect(secondPlayer.state.volume, 0);
          expect(find.byTooltip('取消静音'), findsOneWidget);

          await tester.tap(find.byTooltip('取消静音'));
          await tester.pump();
          expect(secondPlayer.state.volume, closeTo(30, 0.01));
          expect(
            tester.widget<Slider>(volumeSliderFinder()).value,
            closeTo(0.30, 0.001),
          );

          // 2) 从 30% 连续拖动经极小非零帧一路归零松手 -> 取消静音仍恢复 30%（不被 2% 覆盖，也不拉到 50%）。
          final Slider dragSlider = tester.widget<Slider>(volumeSliderFinder());
          dragSlider.onChangeStart?.call(0.30);
          dragSlider.onChanged!(0.18);
          dragSlider.onChanged!(0.05);
          dragSlider.onChanged!(0.02);
          dragSlider.onChanged!(0.0);
          dragSlider.onChangeEnd?.call(0.0);
          await tester.pump();
          expect(secondPlayer.state.volume, 0);
          expect(find.byTooltip('取消静音'), findsOneWidget);
          expect(
            desktopAudioNotifier.value.lastNonZeroVolume,
            closeTo(0.30, 0.0001),
          );

          await tester.tap(find.byTooltip('取消静音'));
          await tester.pump();
          expect(secondPlayer.state.volume, closeTo(30, 0.01));
          expect(
            tester.widget<Slider>(volumeSliderFinder()).value,
            closeTo(0.30, 0.001),
          );

          // 3) 静音态下直接拖动滑杆到 25%：不能中间先闪响旧音量 30%。
          await tester.tap(find.byTooltip('静音'));
          await tester.pump();
          secondPlayer.calls.clear();
          final Slider unmuteDrag = tester.widget<Slider>(volumeSliderFinder());
          unmuteDrag.onChangeStart?.call(0.0);
          unmuteDrag.onChanged!(0.25);
          unmuteDrag.onChangeEnd?.call(0.25);
          await tester.pump();
          expect(volumeCallsOf(secondPlayer), <double>[25.0]);
          expect(desktopAudioNotifier.value.muted, isFalse);
          expect(
            desktopAudioNotifier.value.lastNonZeroVolume,
            closeTo(0.25, 0.0001),
          );

          // 4) 仅当历史无有效非零值（如磁盘直接为 0 且无记录）时，取消静音兜底 50%。
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          SharedPreferences.setMockInitialValues(<String, Object>{
            'playback.desktopVolume.v1': 0.0,
            'playback.desktopMuted.v1': true,
          });
          await loadPlaybackPrefs();
          await openDramaPlayer(
            tester,
            drama: firstDrama,
            created: created,
            clock: clock,
          );
          final FakePlatformPlayer thirdPlayer = created.last;
          expect(thirdPlayer.state.volume, 0);
          await tester.tap(find.byTooltip('取消静音'));
          await tester.pump();
          expect(
            thirdPlayer.state.volume,
            closeTo(kDesktopUnmuteFallbackVolume * 100, 0.01),
          );

          await drainTimers(tester);
        });
      },
    );

    testWidgets(
      '移动端（Android / iOS）不启用桌面全局音量，换剧维持原行为',
      (WidgetTester tester) async {
        final List<FakePlatformPlayer> created = <FakePlatformPlayer>[];
        final FakeClock clock = FakeClock();

        // 1280×720 下平板形态展示底部音量滑杆，可直接检验移动端不读写全局桌面音量。
        await openDramaPlayer(
          tester,
          drama: firstDrama,
          created: created,
          clock: clock,
        );
        tester.widget<Slider>(volumeSliderFinder()).onChanged!(0.3);
        await tester.pump();
        expect(created.first.state.volume, closeTo(30, 0.01));
        expect(desktopAudioNotifier.value.volume, kDefaultDesktopVolume);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await openDramaPlayer(
          tester,
          drama: secondDrama,
          created: created,
          clock: clock,
        );
        expect(created.last.state.volume, closeTo(100, 0.01));

        await drainTimers(tester);
      },
      variant: TargetPlatformVariant(mobilePlatforms.toSet()),
    );
  });

  group('桌面三端看剧信息流与播放页音量统一', () {
    testWidgets(
      '看剧流沿用桌面全局音量，拖归零后在看剧流取消静音也恢复上次非零音量',
      (WidgetTester tester) async {
        // 先模拟在播放页将 30% 拖到 0 静音：volume = 0, muted = true, lastNonZero = 0.30。
        await saveDesktopAudioState(volume: 0.30, muted: false);
        await saveDesktopAudioState(
          volume: 0.0,
          muted: true,
          rememberNonZero: false,
        );
        final List<FakePlatformPlayer> players = <FakePlatformPlayer>[];
        final FakeClock clock = FakeClock();

        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              catalogRepositoryProvider.overrideWithValue(
                MockCatalogRepository(),
              ),
              playbackRepositoryProvider.overrideWithValue(
                MockPlaybackRepository(),
              ),
              rankRepositoryProvider.overrideWithValue(MockRankRepository()),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              home: WatchFeedScreen(
                environment: PlayerEnvironment(
                  now: clock.now,
                  platformPlayerFactory: () {
                    final FakePlatformPlayer p = FakePlatformPlayer();
                    players.add(p);
                    return p;
                  },
                ),
              ),
            ),
          ),
        );
        for (int i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        await tester.pumpAndSettle();

        expect(players, isNotEmpty);
        expect(players.first.state.volume, 0);
        expect(find.byTooltip('取消静音'), findsOneWidget);

        // 在看剧流点击取消静音：应恢复到播放页归零前的 30%（而不是写死 50% 或 100%）。
        await tester.tap(find.byTooltip('取消静音'));
        await tester.pumpAndSettle();
        expect(desktopAudioNotifier.value.muted, isFalse);
        expect(desktopAudioNotifier.value.volume, closeTo(0.30, 0.0001));
        expect(players.first.state.volume, closeTo(30, 0.01));
        expect(find.byTooltip('静音'), findsOneWidget);

        // 外部全局音量变化（如播放页调整到 65%）时，看剧流实时同步。
        await saveDesktopAudioState(volume: 0.65, muted: false);
        await tester.pumpAndSettle();
        expect(players.first.state.volume, closeTo(65, 0.01));

        await drainTimers(tester);
      },
      variant: TargetPlatformVariant(desktopPlatforms.toSet()),
    );
  });
}
