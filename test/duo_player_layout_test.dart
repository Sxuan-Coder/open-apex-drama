import 'dart:async';
import 'dart:ui' show DisplayFeature;

import 'package:apexduanju/app.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/orientation_policy.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/video_output.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/player_action_rail.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

const Size _innerLandscape = Size(951, 669);
const Size _innerPortrait = Size(669, 951);
const Size _outerLandscape = Size(678, 466);
const Size _outerPortrait = Size(466, 678);

/// Split View 多任务里的一半内屏。
const Size _splitHalf = Size(475.5, 669);
const double _strip = 84;

/// 状态区的两种高度：平时 170pt，别的应用开着实时活动时 250pt。
const double _clusterMax = 250;

/// 竖栏（状态栏所在的一侧）的位置。
enum _Strip { right, left, top }

class _VideoEnvironment extends PlayerEnvironment {
  const _VideoEnvironment(this.onCreated)
    : super(platformPlayerFactory: FakePlatformPlayer.new);

  final ValueChanged<FakePlatformPlayer> onCreated;

  @override
  PlayerBundle createPlayer(
    VideoControllerConfiguration configuration, {
    PlayerEntry entry = PlayerEntry.playerScreen,
    PlayerRole role = PlayerRole.main,
    VideoOutputMode? outputMode,
  }) {
    final FakePlatformPlayer platform = FakePlatformPlayer();
    onCreated(platform);
    final Player player = Player(platformPlayer: platform);
    return (player: player, controller: VideoController(player), probe: null);
  }
}

/// 播放页在 iPhone Duo 上的排版细节：竖栏在左、画面让开竖栏、操作栏贴底、
/// 折痕区域加宽、立放时的字号与键盘。
void main() {
  late List<FakePlatformPlayer> created;
  late StreamController<FoldableData> fold;

  setUp(() {
    created = <FakePlatformPlayer>[];
    fold = StreamController<FoldableData>.broadcast();
    addTearDown(() => unawaited(fold.close()));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
    landscapeVerticalGestureNotifier.value = kDefaultLandscapeVerticalGesture;
    orientationPolicy.debugReset();
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  });

  void resize(WidgetTester tester, Size size, _Strip strip) {
    final FakeViewPadding insets = switch (strip) {
      _Strip.right => const FakeViewPadding(right: _strip * 3, bottom: 34 * 3),
      _Strip.left => const FakeViewPadding(left: _strip * 3, bottom: 34 * 3),
      _Strip.top => const FakeViewPadding(top: 82 * 3, bottom: 34 * 3),
    };
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
  }

  /// 折痕默认 40pt 宽，穿过窗口正中；[foldWidth] 模拟系统报告更宽的折痕，
  /// [cluster] 是竖栏顶部状态区的高度（不传表示这块区域的数据没到）。
  Future<void> setFold(
    WidgetTester tester,
    HingeStatus status,
    Size size, {
    double foldWidth = 40,
    double? cluster,
    _Strip strip = _Strip.right,
  }) async {
    fold.add(
      FoldableData(
        capabilities: const FoldableCapabilities(
          supportLevel: FoldableSupportLevel.available,
          isFoldable: true,
          hingeApiPresent: true,
          regionApiPresent: true,
          angleUnitVerified: false,
          strategy: 'test',
        ),
        status: status,
        angleDegrees: switch (status) {
          HingeStatus.closed => 0,
          HingeStatus.partiallyOpen => 95,
          _ => 180,
        },
        regions: <ReservedRegion>[
          if (status != HingeStatus.closed)
            ReservedRegion(
              kind: ReservedRegionKind.division,
              bounds: size.width > size.height
                  ? Rect.fromLTWH(
                      (size.width - foldWidth) / 2,
                      0,
                      foldWidth,
                      size.height,
                    )
                  : Rect.fromLTWH(
                      0,
                      (size.height - foldWidth) / 2,
                      size.width,
                      foldWidth,
                    ),
              isActive: status == HingeStatus.partiallyOpen,
            ),
          if (cluster != null)
            ReservedRegion(
              kind: ReservedRegionKind.occlusion,
              bounds: Rect.fromLTWH(
                strip == _Strip.left ? 0 : size.width - _strip,
                0,
                _strip,
                cluster,
              ),
              isActive: true,
            ),
        ],
        displayFeatures: const <DisplayFeature>[],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> pumpPlayer(
    WidgetTester tester,
    Size size, {
    _Strip strip = _Strip.right,
    TargetPlatform platform = TargetPlatform.iOS,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    resize(tester, size, strip);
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
          builder: (BuildContext context, Widget? child) =>
              FoldableScope(debugData: fold.stream, child: child!),
          home: PlayerScreen(
            drama: mockHero,
            environment: _VideoEnvironment(created.add),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> videoSize(WidgetTester tester, int width, int height) async {
    created.single.emitVideoSize(width, height);
    await tester.pump();
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    debugDefaultTargetPlatformOverride = null;
  }

  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
      .opacity;

  /// 控制层收起了就单击画面唤出（[point] 要落在画面上）。
  Future<void> showControls(WidgetTester tester, Offset point) async {
    if (opacity(tester) == 0) {
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(opacity(tester), 1);
  }

  Future<void> toggleFullscreen(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
  }

  final Finder panel = find.byKey(const Key('player-episode-panel'));
  final Finder video = find.byType(Video);

  /// 面板里整列可滚动的内容（剧集信息 + 选集）。
  final Finder panelColumn = find.descendant(
    of: panel,
    matching: find.byType(CustomScrollView),
  );

  /// 页面上全部可点控件（整页手势层与焦点容器除外）的矩形。
  Map<String, Rect> targets(WidgetTester tester) => <String, Rect>{
    for (final Element e
        in find
            .byWidgetPredicate((Widget w) => w is InkResponse || w is Slider)
            .hitTestable()
            .evaluate())
      '${e.widget.runtimeType}#${e.hashCode}': tester.getRect(
        find.byElementPredicate((Element other) => identical(other, e)),
      ),
  };

  /// 操作栏（竖栏里的，或压在画面上的）各条目的矩形，自上而下。
  List<Rect> railRects(WidgetTester tester) => <Rect>[
    for (final Element e
        in find
            .descendant(
              of: find.byWidgetPredicate(
                (Widget w) => w is PlayerStripRail || w is PlayerActionRail,
              ),
              matching: find.byWidgetPredicate((Widget w) => w is InkResponse),
            )
            .evaluate())
      tester.getRect(
        find.byElementPredicate((Element other) => identical(other, e)),
      ),
  ];

  group('竖栏在左（设备倒过来横放、Split View 左半）', () {
    testWidgets('半折分栏左右互换：面板挨着竖栏，画面在折痕另一侧', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape, strip: _Strip.left);
      await videoSize(tester, 1080, 1920);
      await setFold(tester, HingeStatus.partiallyOpen, _innerLandscape);
      await showControls(tester, const Offset(800, 330));
      expect(tester.takeException(), isNull);
      expect(panel, findsOneWidget);

      const double creaseLeft = 951 / 2 - 20;
      const double creaseRight = 951 / 2 + 20;
      final Rect grid = tester.getRect(panelColumn);
      expect(grid.left, 0, reason: '面板一直到窗口外沿，盖住竖栏那一条');
      expect(grid.right, creaseLeft);
      expect(tester.getRect(video).left, creaseRight, reason: '画面用满折痕另一侧');
      expect(tester.getRect(video).right, 951);

      final Map<String, Rect> rects = targets(tester);
      expect(rects.length, greaterThan(15));
      for (final MapEntry<String, Rect> entry in rects.entries) {
        final Rect r = entry.value;
        expect(
          r.right <= creaseLeft || r.left >= creaseRight,
          isTrue,
          reason: '${entry.key} 压在折痕上：$r',
        );
        expect(r.left, greaterThanOrEqualTo(0), reason: entry.key);
        expect(r.right, lessThanOrEqualTo(951), reason: entry.key);
      }
      final Rect fullscreen = tester.getRect(
        find.byTooltip('全屏').hitTestable(),
      );
      expect(fullscreen.left, greaterThanOrEqualTo(creaseRight));
      expect(fullscreen.right, lessThanOrEqualTo(951));
      expect(find.byType(PlayerStripRail), findsNothing);
      expect(railRects(tester), hasLength(5));
      for (final Rect r in railRects(tester)) {
        expect(
          r.left,
          greaterThanOrEqualTo(951 - _strip),
          reason: '面板换到左边，操作栏仍压在画面右端',
        );
        expect(r.right, lessThanOrEqualTo(951));
      }
      await close(tester);
    });

    testWidgets('分栏：左右两种竖栏互为镜像', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await videoSize(tester, 1080, 1920);
      await showControls(tester, const Offset(150, 330));
      final Rect right = tester.getRect(video);
      final Rect rightGrid = tester.getRect(panelColumn);
      resize(tester, _innerLandscape, _Strip.left);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      final Rect left = tester.getRect(video);
      final Rect leftGrid = tester.getRect(panelColumn);
      expect((left.left, left.right), (951 - right.right, 951 - right.left));
      expect(
        (leftGrid.left, leftGrid.right),
        (951 - rightGrid.right, 951 - rightGrid.left),
      );
      expect(created, hasLength(1));
      await close(tester);
    });

    for (final (String name, Size size, int w, int h)
        in <(String, Size, int, int)>[
          ('外屏横向 · 竖屏剧', _outerLandscape, 1080, 1920),
          ('外屏竖向 · 竖屏剧', _outerPortrait, 1080, 1920),
        ]) {
      testWidgets('单画面 $name：控件与画面都让开左侧竖栏', (WidgetTester tester) async {
        await pumpPlayer(tester, size, strip: _Strip.left);
        await videoSize(tester, w, h);
        await showControls(tester, Offset(size.width / 2, size.height / 2));
        expect(tester.takeException(), isNull);
        expect(panel, findsNothing);
        expect(tester.getRect(video).left, _strip);
        expect(tester.getRect(video).right, size.width);
        final List<Rect> rail = railRects(tester);
        expect(rail, isNotEmpty);
        for (final MapEntry<String, Rect> entry in targets(tester).entries) {
          final Rect r = entry.value;
          expect(
            rail.contains(r) || r.left >= _strip,
            isTrue,
            reason: '${entry.key} 压在竖栏上：$r',
          );
          expect(r.right, lessThanOrEqualTo(size.width), reason: entry.key);
        }
        await close(tester);
      });
    }

    testWidgets('立放时窗口带左侧竖栏：控件仍全部在折痕以下', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait, strip: _Strip.left);
      await videoSize(tester, 1080, 1920);
      await setFold(tester, HingeStatus.partiallyOpen, _innerPortrait);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(video).bottom, lessThanOrEqualTo(951 / 2 - 20));
      expect(tester.getRect(video).left, _strip);
      final Map<String, Rect> rects = targets(tester);
      expect(rects.length, greaterThan(10));
      for (final MapEntry<String, Rect> entry in rects.entries) {
        expect(
          entry.value.top,
          greaterThanOrEqualTo(951 / 2 + 20),
          reason: entry.key,
        );
      }
      await close(tester);
    });

    for (final _Strip strip in <_Strip>[_Strip.left, _Strip.right]) {
      testWidgets('Split View 半屏（竖栏在${strip == _Strip.left ? '左' : '右'}）：'
          '竖横片源、进出全屏都不溢出', (WidgetTester tester) async {
        await pumpPlayer(tester, _splitHalf, strip: strip);
        await setFold(tester, HingeStatus.fullyOpen, _splitHalf, strip: strip);
        final double safeLeft = strip == _Strip.left ? _strip : 0;
        final double safeRight = _splitHalf.width - _strip + safeLeft;
        for (final (int w, int h) in <(int, int)>[(1080, 1920), (1920, 1080)]) {
          await videoSize(tester, w, h);
          await showControls(tester, const Offset(240, 330));
          expect(tester.takeException(), isNull, reason: '$w x $h');
          expect(panel, findsNothing, reason: '半屏不够分栏');
          expect(tester.getRect(video).left, safeLeft);
          expect(tester.getRect(video).right, safeRight);
          for (final Rect r in railRects(tester)) {
            expect(r.left >= safeRight || r.right <= safeLeft, isTrue);
          }
          await toggleFullscreen(tester);
          await showControls(tester, const Offset(240, 330));
          expect(tester.takeException(), isNull, reason: '$w x $h 全屏');
          expect(find.byTooltip('退出全屏').hitTestable(), findsOneWidget);
          await toggleFullscreen(tester);
        }
        expect(created, hasLength(1));
        await close(tester);
      });
    }
  });

  testWidgets('分栏时竖滑按画面分左右：左半亮度、右半音量', (WidgetTester tester) async {
    const MethodChannel screen = MethodChannel('apexduanju/screen');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      screen,
      (MethodCall call) async => call.method == 'getBrightness' ? 0.5 : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(screen, null));
    for (final _Strip strip in <_Strip>[_Strip.right, _Strip.left]) {
      await pumpPlayer(tester, _innerLandscape, strip: strip);
      await videoSize(tester, 1080, 1920);
      // 展平时画面用满 599pt 宽的窗格；竖栏在左时面板（352）在它左边。
      final double paneLeft = strip == _Strip.left ? 352 : 0;
      // 中线在画面正中（299.5）。
      for (final (double x, String hud) in <(double, String)>[
        (100, '亮度'),
        (290, '亮度'),
        (310, '音量'),
        (460, '音量'),
      ]) {
        final TestGesture gesture = await tester.startGesture(
          Offset(paneLeft + x, 330),
        );
        for (int i = 0; i < 10; i++) {
          await gesture.moveBy(const Offset(0, -12));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.text(hud), findsOneWidget, reason: '$strip 窗格内 x=$x');
        await gesture.up();
        await tester.pump(const Duration(seconds: 2));
      }
      await close(tester);
      created.clear();
    }
  });

  testWidgets('被画中画压矮的内屏窗口（951x430）：不溢出，全屏不锁方向', (WidgetTester tester) async {
    const Size shortened = Size(951, 430);
    final List<List<Object?>> locks = <List<Object?>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (
          MethodCall call,
        ) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            locks.add(call.arguments as List<Object?>);
          }
          return null;
        });
    await pumpPlayer(tester, shortened);
    await setFold(tester, HingeStatus.fullyOpen, shortened);
    for (final (int w, int h) in <(int, int)>[(1080, 1920), (1920, 1080)]) {
      await videoSize(tester, w, h);
      await showControls(tester, const Offset(300, 215));
      expect(tester.takeException(), isNull, reason: '$w x $h');
      expect(panel, findsNothing);
      // 竖栏只剩 226pt，还要给状态区可能长高的 80pt 留着：两项 + 「更多」。
      expect(railRects(tester), hasLength(3));
      expect(find.byTooltip('更多'), findsOneWidget);
    }
    await toggleFullscreen(tester);
    await toggleFullscreen(tester);
    expect(locks.where((List<Object?> c) => c.isNotEmpty), isEmpty);
    await close(tester);
  });

  testWidgets('竖栏换边、进出 Split View 半屏、立放、全屏：Video 不重挂、不重开流', (
    WidgetTester tester,
  ) async {
    await pumpPlayer(tester, _innerLandscape);
    await setFold(tester, HingeStatus.fullyOpen, _innerLandscape);
    await videoSize(tester, 1080, 1920);
    final State<Video> state = tester.state(video);
    void same0(String step) {
      expect(tester.takeException(), isNull, reason: step);
      expect(tester.state(video), same(state), reason: step);
      expect(created, hasLength(1), reason: step);
      expect(
        created.single.calls.where((String c) => c.startsWith('open:')),
        hasLength(1),
        reason: step,
      );
      expect(created.single.state.playing, isTrue, reason: step);
    }

    for (final (String step, Size size, _Strip strip, HingeStatus hinge)
        in <(String, Size, _Strip, HingeStatus)>[
          ('倒过来横放', _innerLandscape, _Strip.left, HingeStatus.fullyOpen),
          ('左半屏', _splitHalf, _Strip.left, HingeStatus.fullyOpen),
          ('右半屏', _splitHalf, _Strip.right, HingeStatus.fullyOpen),
          ('回到整屏半折', _innerLandscape, _Strip.right, HingeStatus.partiallyOpen),
          ('立放', _innerPortrait, _Strip.top, HingeStatus.partiallyOpen),
          ('合上、竖栏在左', _outerLandscape, _Strip.left, HingeStatus.closed),
          ('外屏竖向', _outerPortrait, _Strip.right, HingeStatus.closed),
        ]) {
      resize(tester, size, strip);
      await setFold(tester, hinge, size, strip: strip);
      same0(step);
      // 外屏竖向进全屏会锁横屏、窗口跟着转，等同于上一步，这里不重复。
      if (hinge == HingeStatus.closed && size.height > size.width) {
        continue;
      }
      await toggleFullscreen(tester);
      same0('$step · 全屏');
      await toggleFullscreen(tester);
      same0('$step · 退出全屏');
    }
    await close(tester);
  });

  group('竖栏操作栏贴底', () {
    // 内屏横向开着信息面板时操作栏压在画面上；收起面板它才在竖栏里。
    for (final (String name, Size size, bool collapse)
        in <(String, Size, bool)>[
          ('外屏竖向', _outerPortrait, false),
          ('外屏横向', _outerLandscape, false),
          ('内屏横向收起面板', _innerLandscape, true),
        ]) {
      for (final _Strip strip in <_Strip>[_Strip.right, _Strip.left]) {
        testWidgets('$name（竖栏在${strip == _Strip.left ? '左' : '右'}）：'
            '状态区长到 250pt 而数据没到，也盖不住任何一项', (WidgetTester tester) async {
          await pumpPlayer(tester, size, strip: strip);
          if (collapse) {
            await tester.tap(find.byTooltip('收起面板'));
            await tester.pump(const Duration(milliseconds: 300));
          }
          await showControls(tester, Offset(size.width / 2, size.height / 2));
          expect(find.byType(PlayerStripRail), findsOneWidget);
          final List<Rect> rail = railRects(tester);
          // 外屏横向只放得下四格：三项 + 「更多」（收着评论与分享）。
          final bool tight = size == _outerLandscape;
          expect(rail, hasLength(tight ? 4 : 5));
          expect(
            find.byTooltip('更多'),
            tight ? findsOneWidget : findsNothing,
          );
          // 竖栏下沿停在主屏幕指示条（底部安全区 34）之上。
          expect(rail.last.bottom, size.height - 34, reason: '贴竖栏底');
          expect(rail.first.top, greaterThanOrEqualTo(_clusterMax));
          for (final Rect r in rail) {
            expect(r.height, greaterThanOrEqualTo(44), reason: '点按区域够大');
          }
          await close(tester);
        });
      }
    }

    testWidgets('状态区数据到了：外屏横向仍是四格，不跳动；再高就多收一项', (WidgetTester tester) async {
      await pumpPlayer(tester, _outerLandscape);
      await setFold(
        tester,
        HingeStatus.closed,
        _outerLandscape,
        cluster: _clusterMax,
      );
      await showControls(tester, const Offset(300, 233));
      List<Rect> rail = railRects(tester);
      expect(rail, hasLength(4));
      expect(rail.first.top, greaterThanOrEqualTo(_clusterMax));
      for (final String tip in <String>['弹幕开', '播放设置', '收藏', '更多']) {
        expect(find.byTooltip(tip), findsOneWidget, reason: tip);
      }

      await setFold(tester, HingeStatus.closed, _outerLandscape, cluster: 300);
      expect(tester.takeException(), isNull);
      rail = railRects(tester);
      expect(rail, hasLength(3));
      expect(rail.first.top, greaterThanOrEqualTo(300));
      expect(rail.last.bottom, 466 - 34);
      await tester.tap(find.byTooltip('更多'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (final String row in <String>['收藏', '查看评论', '分享']) {
        expect(find.text(row), findsOneWidget, reason: '收起的「$row」仍够得着');
      }
      await close(tester);
    });
  });

  group('画面让开竖栏', () {
    testWidgets('外屏竖向：竖屏剧按安全宽度适配，一分不小', (WidgetTester tester) async {
      await pumpPlayer(tester, _outerPortrait);
      await videoSize(tester, 1080, 1920);
      final Rect slot = tester.getRect(video);
      expect(slot, const Rect.fromLTWH(0, 0, 466 - _strip, 678));
      // 9:16 在 678 高时宽 381.4，安全宽度 382 放得下，仍是满高。
      expect(678 * 9 / 16, lessThanOrEqualTo(slot.width));
      await close(tester);
    });

    // 外屏横向：操作栏在竖栏里，画面让开竖栏。内屏横向非全屏时信息面板
    // 占窗口的 37%（352pt）、盖住竖栏：画面用满剩下的窗格。
    for (final (String name, Size size, double right, bool hasPanel)
        in <(String, Size, double, bool)>[
          ('外屏横向', _outerLandscape, 678 - _strip, false),
          ('内屏横向', _innerLandscape, 951 - 352, true),
        ]) {
      testWidgets('$name · 横屏片源：非全屏时画面不进竖栏', (WidgetTester tester) async {
        await pumpPlayer(tester, size);
        await videoSize(tester, 1920, 1080);
        expect(tester.getRect(video).right, right);
        expect(panel, hasPanel ? findsOneWidget : findsNothing);
        await close(tester);
      });
    }

    testWidgets('内屏全屏：画面铺满整窗，摄像头启用也不缩回去', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await setFold(tester, HingeStatus.fullyOpen, _innerLandscape);
      await videoSize(tester, 1920, 1080);
      final State<Video> state = tester.state(video);
      await toggleFullscreen(tester);
      expect(tester.getRect(video), const Rect.fromLTWH(0, 0, 951, 669));
      // 内屏摄像头启用（系统报出遮挡区域）：全屏照样铺满——全屏时竖栏
      // 里不画我们的东西，画面也不为它留一条黑边。
      await setFold(
        tester,
        HingeStatus.fullyOpen,
        _innerLandscape,
        cluster: 170,
      );
      expect(tester.getRect(video), const Rect.fromLTWH(0, 0, 951, 669));
      await showControls(tester, const Offset(300, 330));
      expect(find.byType(PlayerStripRail), findsNothing);
      expect(railRects(tester), hasLength(5));
      await toggleFullscreen(tester);
      expect(tester.getRect(video).right, 951 - 352);
      expect(tester.state(video), same(state), reason: '只改留边，不重挂');
      await close(tester);
    });

    testWidgets('外屏全屏：画面铺满整窗（连竖栏底下），操作栏压在画面上、停在竖栏以内', (
      WidgetTester tester,
    ) async {
      await pumpPlayer(tester, _outerLandscape);
      await setFold(tester, HingeStatus.closed, _outerLandscape);
      await videoSize(tester, 1920, 1080);
      final State<Video> state = tester.state(video);
      expect(tester.getRect(video).right, 678 - _strip, reason: '未全屏让开竖栏');
      await toggleFullscreen(tester);
      expect(tester.getRect(video), const Rect.fromLTWH(0, 0, 678, 466));
      await showControls(tester, const Offset(300, 233));
      expect(find.byType(PlayerStripRail), findsNothing);
      expect(railRects(tester), hasLength(5));
      for (final Rect r in railRects(tester)) {
        expect(r.right, lessThanOrEqualTo(678 - _strip), reason: '不进竖栏');
      }
      await toggleFullscreen(tester);
      expect(tester.getRect(video).right, 678 - _strip);
      expect(tester.state(video), same(state), reason: '只改留边，不重挂');
      await close(tester);
    });

    testWidgets('普通 iPhone 横屏与 iPad：画面照旧铺满窗口', (WidgetTester tester) async {
      await pumpPlayer(tester, const Size(874, 402));
      const FakeViewPadding notch = FakeViewPadding(left: 177, right: 177);
      tester.view.padding = notch;
      tester.view.viewPadding = notch;
      await tester.pump();
      await videoSize(tester, 1920, 1080);
      expect(tester.getRect(video), const Rect.fromLTWH(0, 0, 874, 402));
      await close(tester);
    });

    testWidgets('安卓：Video 外面一层都没多包', (WidgetTester tester) async {
      await pumpPlayer(
        tester,
        const Size(915, 412),
        platform: TargetPlatform.android,
      );
      await videoSize(tester, 1920, 1080);
      final List<Type> chain = <Type>[];
      tester.element(video).visitAncestorElements((Element e) {
        chain.add(e.widget.runtimeType);
        return e.widget is! Stack;
      });
      // mediacodec_embed 的 PlatformView 多包一层 Positioned / Padding /
      // Transform 就黑屏。
      expect(chain, <Type>[Center, IgnorePointer, RepaintBoundary, Stack]);
      expect(tester.getRect(video), const Rect.fromLTWH(0, 0, 915, 412));
      await close(tester);
    });
  });

  group('折痕区域', () {
    testWidgets('系统报的折痕比默认宽：分栏两侧让到它之外', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await videoSize(tester, 1080, 1920);
      await setFold(
        tester,
        HingeStatus.partiallyOpen,
        _innerLandscape,
        foldWidth: 64,
      );
      await showControls(tester, const Offset(150, 330));
      const double left = (951 - 64) / 2;
      const double right = (951 + 64) / 2;
      expect(tester.getRect(video).right, left);
      expect(tester.takeException(), isNull, reason: '窄窗格里控制行不溢出');
      expect(railRects(tester), hasLength(5));
      for (final Rect r in railRects(tester)) {
        expect(r.left, greaterThanOrEqualTo(left - _strip));
        expect(r.right, lessThanOrEqualTo(left), reason: '操作栏不进折痕');
      }
      expect(tester.getRect(panelColumn).left, right);
      for (final MapEntry<String, Rect> entry in targets(tester).entries) {
        final Rect r = entry.value;
        expect(
          r.right <= left || r.left >= right,
          isTrue,
          reason: '${entry.key} 压在折痕上：$r',
        );
      }
      await close(tester);
    });

    testWidgets('立放同理：画面与控件让到更宽的折痕之外', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait, strip: _Strip.top);
      await videoSize(tester, 1080, 1920);
      await setFold(
        tester,
        HingeStatus.partiallyOpen,
        _innerPortrait,
        foldWidth: 64,
      );
      expect(tester.getRect(video).bottom, (951 - 64) / 2);
      for (final MapEntry<String, Rect> entry in targets(tester).entries) {
        expect(
          entry.value.top,
          greaterThanOrEqualTo((951 + 64) / 2),
          reason: entry.key,
        );
      }
      await close(tester);
    });
  });

  group('立放', () {
    Finder topBar() => find.byWidgetPredicate(
      (Widget w) => '${w.runtimeType}' == '_PlayerTopBar',
    );

    testWidgets('系统字号放大：操作栏跟着顶栏往下让，互不重叠', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait, strip: _Strip.top);
      await videoSize(tester, 1080, 1920);
      await setFold(tester, HingeStatus.partiallyOpen, _innerPortrait);
      for (final double scale in <double>[1, 2, 3]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: '字号 x$scale');
        final Rect bar = tester.getRect(topBar());
        final Rect rail = tester.getRect(find.byType(PlayerActionRail));
        final Rect progress = tester.getRect(
          find.byWidgetPredicate(
            (Widget w) => '${w.runtimeType}' == '_PlaybackProgress',
          ),
        );
        expect(bar.top, greaterThanOrEqualTo(951 / 2 + 20));
        expect(
          rail.top,
          greaterThanOrEqualTo(bar.bottom),
          reason: '字号 x$scale',
        );
        // 字号再大，底部控制列也只用操作栏以下的空间（放不下时可滚动）。
        expect(
          progress.top,
          greaterThanOrEqualTo(rail.bottom),
          reason: '字号 x$scale',
        );
        expect(progress.bottom, lessThanOrEqualTo(951), reason: '字号 x$scale');
      }
      await close(tester);
    });

    testWidgets('对话框弹出键盘：页面不跟着缩，控件不溢出、画面不跳', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait, strip: _Strip.top);
      await videoSize(tester, 1080, 1920);
      await setFold(tester, HingeStatus.partiallyOpen, _innerPortrait);
      final Rect before = tester.getRect(video);
      final Map<String, Rect> controls = targets(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320 * 3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(tester.getRect(video), before);
      expect(targets(tester).values.toList(), controls.values.toList());
      await close(tester);
    });

    testWidgets('上滑切集：过渡封面只在画面那半屏里滑', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait, strip: _Strip.top);
      await videoSize(tester, 1080, 1920);
      await setFold(tester, HingeStatus.partiallyOpen, _innerPortrait);
      final TestGesture gesture = await tester.startGesture(
        const Offset(334, 300),
      );
      for (int i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final Finder clip = find.ancestor(
        of: find.byWidgetPredicate(
          (Widget w) => '${w.runtimeType}' == 'PosterArtwork',
        ),
        matching: find.byType(ClipRect),
      );
      expect(clip, findsWidgets);
      expect(tester.getRect(clip.first).bottom, 951 / 2 - 20);
      await gesture.up();
      await settle(tester);
      expect(
        created.single.calls.where((String c) => c.startsWith('open:')),
        hasLength(2),
      );
      await close(tester);
    });
  });

  group('播放设置放不下时可滚动', () {
    for (final (String name, Size size, _Strip strip, HingeStatus hinge)
        in <(String, Size, _Strip, HingeStatus)>[
          ('外屏横向', _outerLandscape, _Strip.right, HingeStatus.closed),
          ('立放', _innerPortrait, _Strip.top, HingeStatus.partiallyOpen),
        ]) {
      testWidgets(name, (WidgetTester tester) async {
        await pumpPlayer(tester, size, strip: strip);
        await setFold(tester, hinge, size);
        await showControls(tester, Offset(size.width / 3, 200));
        await tester.tap(find.byTooltip('播放设置'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        final Rect sheet = tester.getRect(find.byType(BottomSheet));
        expect(sheet.bottom, lessThanOrEqualTo(size.height));
        expect(
          sheet.top,
          greaterThanOrEqualTo(strip == _Strip.top ? 951 / 2 + 20 : 0),
        );
        expect(tester.getRect(find.text('播放设置')).top, greaterThan(sheet.top));
        await tester.scrollUntilVisible(
          find.text('音量'),
          80,
          scrollable: find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          ),
        );
        final Rect volume = tester.getRect(find.text('音量'));
        expect(volume.top, greaterThanOrEqualTo(sheet.top));
        expect(volume.bottom, lessThanOrEqualTo(sheet.bottom));
        await close(tester);
      });
    }
  });
}
