import 'dart:async';
import 'dart:ui' show DisplayFeature;

import 'package:apexduanju/app.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/player/orientation_policy.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/player_stage_layout.dart';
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
const double _strip = 84;

/// 假播放器也配上 [VideoController]，让真实的 [Video] 挂进树里：要验证的
/// 正是折叠前后它没有被重新挂载。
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

/// 把 mockHero 变成两季剧，第二季借用另一部 mock 剧的分集。
class _TwoSeasonCatalog extends MockCatalogRepository {
  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) async =>
      SeriesDetailData(
        drama: mockHero,
        isMultiSeason: true,
        seasons: <SeasonInfo>[
          SeasonInfo(
            seriesId: mockHero.id,
            title: '第一季',
            index: 1,
            episodeCount: 3,
          ),
          SeasonInfo(
            seriesId: mockDramas.last.id,
            title: '第二季',
            index: 2,
            episodeCount: 3,
          ),
        ],
      );
}

/// 播放页在 iPhone Duo 上的分栏、立放与播放连续性。
///
/// 折叠状态经 ApexApp 同款的 [FoldableScope] 注入，弹层避痕一并生效。
/// 全屏请求的横屏方向：两个都放开，由系统按机身朝向挑，用户把手机转过去
/// 就跟着翻。真机上从竖握进全屏落在机身顶部朝左的那个（音量键朝上）。
const List<Object?> _bothLandscapes = <Object?>[
  'DeviceOrientation.landscapeLeft',
  'DeviceOrientation.landscapeRight',
];

void main() {
  late List<FakePlatformPlayer> created;
  late StreamController<FoldableData> fold;
  late List<List<Object?>> orientationCalls;

  setUp(() {
    created = <FakePlatformPlayer>[];
    orientationCalls = <List<Object?>>[];
    orientationPolicy.debugReset();
    fold = StreamController<FoldableData>.broadcast();
    addTearDown(() => unawaited(fold.close()));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        orientationCalls.add(call.arguments as List<Object?>);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  });

  void resize(WidgetTester tester, Size size, {bool strip = true}) {
    final FakeViewPadding insets = !strip
        ? const FakeViewPadding(top: 24 * 3, bottom: 20 * 3)
        : size == _innerPortrait
        ? const FakeViewPadding(top: 82 * 3, bottom: 34 * 3)
        : const FakeViewPadding(right: _strip * 3, bottom: 34 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
  }

  Future<void> setFold(
    WidgetTester tester,
    HingeStatus status, {
    Size size = _innerLandscape,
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
        angleDegrees: status == HingeStatus.partiallyOpen ? 95 : 180,
        regions: <ReservedRegion>[
          ReservedRegion(
            kind: ReservedRegionKind.division,
            bounds: size.width > size.height
                ? Rect.fromLTWH(size.width / 2 - 20, 0, 40, size.height)
                : Rect.fromLTWH(0, size.height / 2 - 20, size.width, 40),
            isActive: status == HingeStatus.partiallyOpen,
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
    bool strip = true,
    MockCatalogRepository? catalog,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    resize(tester, size, strip: strip);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(
            catalog ?? MockCatalogRepository(),
          ),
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

  int opens() => created
      .expand((FakePlatformPlayer p) => p.calls)
      .where((String call) => call.startsWith('open:'))
      .length;

  final Finder panel = find.byKey(const Key('player-episode-panel'));
  Finder episode(int number) =>
      find.descendant(of: panel, matching: find.text('$number'));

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

  group('分栏', () {
    testWidgets('半折：画面在左、面板在右，互不越过折痕与竖栏', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      expect(panel, findsOneWidget, reason: '分栏不等片源尺寸');
      await videoSize(tester, 1080, 1920);
      expect(panel, findsOneWidget);

      await setFold(tester, HingeStatus.partiallyOpen);
      final Map<String, Rect> rects = targets(tester);
      expect(rects.length, greaterThan(15));
      for (final MapEntry<String, Rect> entry in rects.entries) {
        final Rect r = entry.value;
        expect(
          r.right <= 951 / 2 - 20 || r.left >= 951 / 2 + 20,
          isTrue,
          reason: '${entry.key} 压在折痕上：$r',
        );
      }
      expect(tester.getRect(panelColumn).right, 951, reason: '面板一直到窗口外沿');
      final Rect share = tester.getRect(find.text('分享'));
      expect(
        share.left,
        greaterThanOrEqualTo(951 / 2 - 20 - _strip),
        reason: '分栏时操作栏压在画面右端',
      );
      expect(share.right, lessThanOrEqualTo(951 / 2 - 20), reason: '不进折痕');
      await close(tester);
    });

    testWidgets('折起与展平之间只改两栏宽度，控件一个不多一个不少', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await videoSize(tester, 1080, 1920);
      await setFold(tester, HingeStatus.fullyOpen);
      final List<Rect> flat = targets(tester).values.toList();
      final Set<String> tips = _tooltips(tester);
      await setFold(tester, HingeStatus.partiallyOpen);
      // 半折时画面窄，底部控制行收起音量条（Slider），按键一个不少。
      expect(targets(tester), hasLength(flat.length - 1));
      expect(_tooltips(tester), tips);
      await close(tester);
    });

    testWidgets('全屏时不分栏；分栏不看片源横竖', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await videoSize(tester, 1920, 1080);
      expect(panel, findsOneWidget);
      await videoSize(tester, 1080, 1920);
      expect(panel, findsOneWidget);
      await tester.tap(find.byTooltip('全屏'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(panel, findsNothing);
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(panel, findsOneWidget);
      expect(orientationCalls, isEmpty);
      await close(tester);
    });

    testWidgets('面板里选集直接换集，面板与页面都还在', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await videoSize(tester, 1080, 1920);
      await tester.tap(episode(3));
      await tester.pump();
      // 开流时尺寸先归零：面板不能跟着闪掉。
      await videoSize(tester, 0, 0);
      expect(panel, findsOneWidget);
      await settle(tester);
      expect(opens(), 2);
      expect(created, hasLength(1));
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.textContaining('第3集'), findsWidgets);
      await close(tester);
    });

    testWidgets('面板里换季：点季只换列表，选集后才换播', (WidgetTester tester) async {
      expect(mockDramas.last.id, isNot(mockHero.id));
      await pumpPlayer(tester, _innerLandscape, catalog: _TwoSeasonCatalog());
      await videoSize(tester, 1080, 1920);
      await settle(tester); // 季列表在面板首次出现时才请求
      await tester.tap(find.text('第2季'));
      await settle(tester);
      expect(opens(), 1);
      await tester.tap(episode(2));
      await settle(tester);
      expect(opens(), 2);
      expect(created, hasLength(1));
      expect(find.text('第二季'), findsNWidgets(2), reason: '顶栏与面板的标题都换成新季');
      expect(episode(2), findsOneWidget);
      await close(tester);
    });

    testWidgets('面板里竖滑只滚列表，不切集', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await videoSize(tester, 1080, 1920);
      await tester.drag(panelColumn, const Offset(0, -300));
      await settle(tester);
      expect(opens(), 1);
      await close(tester);
    });

    testWidgets('「选集」展开 / 收起面板，弹层仍按整窗居中', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerLandscape);
      await videoSize(tester, 1080, 1920);
      await tester.tap(find.byTooltip('选集'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(panel, findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.byTooltip('选集'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(panel, findsOneWidget);
      await tester.tap(find.byTooltip('收起面板'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(panel, findsNothing);
      await tester.tap(find.byTooltip('选集'));
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byTooltip('清晰度'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.getCenter(find.byType(BottomSheet)).dx, 951 / 2);
      await close(tester);
    });

    testWidgets('iPad 横屏保持单画面，全屏按钮与原来一样看窗口形状', (WidgetTester tester) async {
      await pumpPlayer(tester, const Size(1180, 820), strip: false);
      await videoSize(tester, 1080, 1920);
      expect(panel, findsNothing);
      // iPad 不是 iPhone Duo：横着的窗口就算全屏态，按钮是「退出全屏」。
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      await close(tester);
    });
  });

  group('立放', () {
    testWidgets('画面在折痕以上，控件全部在折痕以下且互不重叠', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await videoSize(tester, 1080, 1920);
      // 内屏竖向没有竖栏，要等折痕插件报告有铰链才认得出是 Duo。
      await setFold(tester, HingeStatus.fullyOpen, size: _innerPortrait);
      // 展平时控制层会自动收起，操作栏随之不在树里；先唤出来再比。
      await tester.pump(const Duration(seconds: 3));
      await tester.tapAt(const Offset(334, 475));
      await tester.pump(const Duration(milliseconds: 400));
      final Set<String> before = _tooltips(tester);
      expect(before, contains('播放设置'));
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerPortrait);
      expect(
        tester.getRect(find.byType(Video)).bottom,
        lessThanOrEqualTo(951 / 2 - 20),
      );
      final Map<String, Rect> rects = targets(tester);
      expect(rects.length, greaterThan(10));
      for (final MapEntry<String, Rect> entry in rects.entries) {
        expect(
          entry.value.top,
          greaterThanOrEqualTo(951 / 2 + 20),
          reason: entry.key,
        );
      }
      final Rect rail = tester.getRect(find.byType(PlayerActionRail));
      expect(
        rail.top,
        greaterThan(tester.getRect(find.byTooltip('返回')).bottom),
      );
      expect(rail.bottom, lessThan(tester.getRect(find.byType(Slider)).top));
      expect(_tooltips(tester), before, reason: '各姿态控件一致');
      await close(tester);
    });

    testWidgets('播放中控件常显，单击不收起；放平后恢复自动隐藏', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await videoSize(tester, 1080, 1920);
      double opacity() => tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
          .opacity;
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerPortrait);
      expect(created.single.state.playing, isTrue);
      await tester.pump(const Duration(seconds: 8));
      expect(opacity(), 1);
      await tester.tapAt(const Offset(334, 200));
      await tester.pump(const Duration(milliseconds: 400));
      expect(opacity(), 1);
      expect(created.single.state.playing, isTrue);

      await setFold(tester, HingeStatus.fullyOpen, size: _innerPortrait);
      expect(tester.getSize(find.byType(Video)).height, greaterThan(600));
      await tester.pump(const Duration(seconds: 4));
      expect(opacity(), 0);
      await close(tester);
    });

    testWidgets('底部弹层落在折痕以下', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerPortrait);
      await tester.tap(find.byTooltip('选集'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        tester.getRect(find.byType(BottomSheet)).top,
        greaterThanOrEqualTo(951 / 2 + 20),
      );
      await close(tester);
    });
  });

  testWidgets('折叠、展开、旋转、全屏、收放面板都不重建播放器', (WidgetTester tester) async {
    await pumpPlayer(tester, _outerPortrait);
    await videoSize(tester, 1080, 1920);
    final State<Video> video = tester.state(find.byType(Video));
    void same0(String step) {
      expect(tester.takeException(), isNull, reason: step);
      expect(tester.state(find.byType(Video)), same(video), reason: step);
      expect(created, hasLength(1), reason: step);
      expect(opens(), 1, reason: step);
      expect(created.single.state.playing, isTrue, reason: step);
    }

    same0('外屏竖向');
    for (final (String step, Size size, HingeStatus status)
        in <(String, Size, HingeStatus)>[
          ('展开', _innerLandscape, HingeStatus.fullyOpen),
          ('半折书本', _innerLandscape, HingeStatus.partiallyOpen),
          ('立放', _innerPortrait, HingeStatus.partiallyOpen),
          ('放平', _innerPortrait, HingeStatus.fullyOpen),
          ('合上', _outerLandscape, HingeStatus.closed),
          ('再展开', _innerLandscape, HingeStatus.fullyOpen),
        ]) {
      resize(tester, size);
      await setFold(tester, status, size: size);
      same0(step);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    same0('进全屏');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    same0('退全屏');
    await tester.tap(find.byTooltip('选集'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(panel, findsNothing);
    same0('收起面板');
    await close(tester);
  });

  testWidgets('内屏全屏后合回外屏，补上横屏锁', (WidgetTester tester) async {
    await pumpPlayer(tester, _innerLandscape);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    expect(orientationCalls, isEmpty);
    resize(tester, _outerLandscape);
    await tester.pump(const Duration(milliseconds: 500));
    expect(orientationCalls.last, _bothLandscapes);
    await close(tester);
  });

  testWidgets('普通 iPhone（没有竖栏和铰链）全屏仍放开两个横屏方向', (WidgetTester tester) async {
    await pumpPlayer(tester, const Size(402, 874), strip: false);
    // 全屏会锁横屏，窗口跟着转。
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    resize(tester, const Size(874, 402), strip: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(orientationCalls.last, const <Object?>[
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    resize(tester, const Size(402, 874), strip: false);
    await tester.pump(const Duration(milliseconds: 500));
    await close(tester);
  });

  testWidgets('外屏进出全屏留下的竖屏锁：展开放开，合上后恢复', (WidgetTester tester) async {
    await pumpPlayer(tester, _outerPortrait);
    await setFold(tester, HingeStatus.closed, size: _outerPortrait);
    // 外屏全屏会锁横屏，窗口跟着转；退出后转回竖向。
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    resize(tester, _outerLandscape);
    await tester.pump(const Duration(milliseconds: 500));
    // 两个横屏方向都放开。曾经只放开机身顶部朝右的那个，为的是让竖栏里的
    // 操作栏落在右边；真机上那个方向音量键朝下、不好按。现在全屏时操作栏
    // 叠在画面上、恒在右侧，与竖栏在哪边无关，不必再限定方向。
    expect(orientationCalls.last, _bothLandscapes);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    resize(tester, _outerPortrait);
    await tester.pump(const Duration(milliseconds: 500));
    const List<Object?> portraitLock = <Object?>[
      'DeviceOrientation.portraitUp',
    ];
    expect(orientationCalls.last, portraitLock, reason: '上游行为：退出全屏后锁竖屏');
    resize(tester, _innerLandscape);
    await setFold(tester, HingeStatus.fullyOpen);
    expect(orientationCalls.last, isEmpty, reason: '内屏不锁');
    resize(tester, _outerPortrait);
    await setFold(tester, HingeStatus.closed, size: _outerPortrait);
    expect(orientationCalls.last, portraitLock, reason: '外屏与没展开过一样');
    await close(tester);
  });

  testWidgets('Split View 半屏（475.5pt 宽）进出全屏不锁方向', (WidgetTester tester) async {
    const Size half = Size(475.5, 669);
    await pumpPlayer(tester, half);
    await setFold(tester, HingeStatus.fullyOpen, size: half);
    expect(find.byTooltip('全屏'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      orientationCalls.where((List<Object?> c) => c.isNotEmpty),
      isEmpty,
      reason: '铰链打开就是内屏，窗口再窄也不遵守方向锁',
    );
    await close(tester);
  });

  testWidgets('上滑切集途中展开：滑动作废，松手不切集', (WidgetTester tester) async {
    await pumpPlayer(tester, _outerPortrait);
    final TestGesture gesture = await tester.startGesture(
      const Offset(150, 450),
    );
    for (int i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -15));
      await tester.pump(const Duration(milliseconds: 16));
    }
    resize(tester, _innerLandscape);
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.moveBy(const Offset(0, -60));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.up();
    await settle(tester);
    expect(opens(), 1);
    expect(find.textContaining('第1集'), findsWidgets);
    // 作废只管这一次：之后的滑动照常。
    await setFold(tester, HingeStatus.fullyOpen);
    resize(tester, _outerPortrait);
    await setFold(tester, HingeStatus.closed, size: _outerPortrait);
    final TestGesture again = await tester.startGesture(const Offset(150, 450));
    for (int i = 0; i < 10; i++) {
      await again.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await again.up();
    await settle(tester);
    expect(opens(), 2);
    await close(tester);
  });

  testWidgets('长按倍速途中展开，倍速复原', (WidgetTester tester) async {
    await pumpPlayer(tester, _outerPortrait);
    final TestGesture gesture = await tester.startGesture(
      const Offset(40, 330),
    );
    await tester.pump(const Duration(milliseconds: 700));
    expect(created.single.state.rate, 2);
    resize(tester, _innerLandscape);
    await tester.pump(const Duration(milliseconds: 300));
    expect(created.single.state.rate, 1);
    await gesture.up();
    await close(tester);
  });

  group('竖栏操作栏', () {
    // 内屏横向未全屏时信息面板盖住了竖栏，操作栏压在画面上（见
    // duo_player_info_panel_test）；收起面板、竖栏露出来，它才在竖栏里。
    for (final (String name, Size size, bool collapse)
        in <(String, Size, bool)>[
          ('外屏竖向', _outerPortrait, false),
          ('外屏横向', _outerLandscape, false),
          ('内屏横向收起面板', _innerLandscape, true),
        ]) {
      testWidgets('$name：全部条目在竖栏内、状态区下方', (WidgetTester tester) async {
        await pumpPlayer(tester, size);
        if (collapse) {
          await tester.tap(find.byTooltip('收起面板'));
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(find.byType(PlayerActionRail), findsNothing);
        final Finder items = find.descendant(
          of: find.byType(PlayerStripRail),
          matching: find.byWidgetPredicate((Widget w) => w is InkResponse),
        );
        // 各姿态同一组条目；外屏横向只放得下四格，后两项在「更多」里。
        final bool tight = size == _outerLandscape;
        expect(items, findsNWidgets(tight ? 4 : 5));
        expect(find.byTooltip('更多'), tight ? findsOneWidget : findsNothing);
        for (int i = 0; i < items.evaluate().length; i++) {
          final Rect r = tester.getRect(items.at(i));
          expect(r.left, greaterThanOrEqualTo(size.width - _strip));
          expect(r.right, lessThanOrEqualTo(size.width));
          expect(r.top, greaterThanOrEqualTo(170));
          expect(r.bottom, lessThanOrEqualTo(size.height));
        }
        await close(tester);
      });
    }

    testWidgets('放不下时末尾条目收进「更多」，不溢出也不丢功能', (WidgetTester tester) async {
      final List<String> tapped = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 84,
                height: 150,
                child: PlayerStripRail(
                  items: <PlayerRailItem>[
                    for (final String label in <String>['a', 'b', 'c', 'd'])
                      PlayerRailItem(
                        icon: Icons.abc,
                        label: label,
                        onTap: () => tapped.add(label),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('a'), findsOneWidget);
      expect(find.byTooltip('c'), findsNothing);
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('d'));
      await tester.pumpAndSettle();
      expect(tapped, <String>['d']);
    });
  });

  testWidgets('普通 iPhone 横屏：操作栏卡片留在画面右侧，位置与原来一样', (WidgetTester tester) async {
    await pumpPlayer(tester, const Size(874, 402), strip: false);
    const FakeViewPadding notch = FakeViewPadding(left: 177, right: 177);
    tester.view.padding = notch;
    tester.view.viewPadding = notch;
    await tester.pump();
    expect(find.byType(PlayerStripRail), findsNothing);
    // 两侧对称的安全区不是竖栏姿态：只有 iPhone Duo 才让开，这里不动。
    // 卡片外缘仍贴 right: 10；内层按钮列右缘另含卡片内边距 9（描边不占布局）。
    final Rect cardRect = tester.getRect(
      find.ancestor(
        of: find.byType(PlayerActionRail),
        matching: find.byType(BackdropFilter),
      ),
    );
    expect(cardRect.right, closeTo(874 - 10, 0.5));
    expect(tester.getRect(find.byType(PlayerActionRail)).right, closeTo(874 - 19, 0.5));
    await close(tester);
  });

  test('分区几何', () {
    PlayerStageLayout resolve({
      Size window = _innerLandscape,
      bool duo = true,
      bool folded = false,
    }) => PlayerStageLayout.resolve(
      window: window,
      duo: duo,
      partiallyFolded: folded,
      fullscreen: false,
      panelOpen: true,
    );
    expect(resolve().split, isTrue);
    expect(resolve(duo: false).split, isFalse);
    expect(resolve(window: _outerLandscape).split, isFalse);
    expect(resolve(window: _innerPortrait, folded: true).tabletop, isTrue);
    expect(resolve(window: _innerPortrait).tabletop, isFalse);
    expect(resolve(window: _outerPortrait, folded: true).tabletop, isFalse);
  });

  test('分区几何：竖栏在左时左右互换', () {
    PlayerStageLayout resolve({required bool left}) =>
        PlayerStageLayout.resolve(
          window: _innerLandscape,
          duo: true,
          partiallyFolded: true,
          fullscreen: false,
          panelOpen: true,
          stripOnLeft: left,
        );
    final PlayerStageLayout right = resolve(left: false);
    final PlayerStageLayout left = resolve(left: true);
    expect((right.stageLeft, right.stageRight), (0, 951 / 2 + 20));
    expect((left.stageLeft, left.stageRight), (951 / 2 + 20, 0));
    expect(left.stage, right.stage);
    expect(left.creaseWidth, 40);
  });

  test('分区几何：折痕区域只加宽、不收窄，偏离正中或方向不符的不用', () {
    PlayerStageLayout resolve(Size window, Rect fold) =>
        PlayerStageLayout.resolve(
          window: window,
          duo: true,
          partiallyFolded: true,
          fullscreen: false,
          panelOpen: true,
          foldRegions: <Rect>[fold],
        );
    const double cx = 951 / 2;
    // 更宽且不对称：两侧各自让到区域边缘。
    PlayerStageLayout layout = resolve(
      _innerLandscape,
      const Rect.fromLTRB(cx - 36, 0, cx + 28, 669),
    );
    expect(layout.stage.width, cx - 36);
    expect(layout.creaseWidth, 64);
    // 比默认窄：仍按 40pt 让位。
    layout = resolve(
      _innerLandscape,
      const Rect.fromLTRB(cx - 5, 0, cx + 5, 669),
    );
    expect((layout.stage.width, layout.creaseWidth), (cx - 20, 40));
    // 旋转前残留的横向折痕、不过正中的区域：不用。
    for (final Rect stale in const <Rect>[
      Rect.fromLTRB(0, 300, 951, 360),
      Rect.fromLTRB(100, 0, 180, 669),
    ]) {
      layout = resolve(_innerLandscape, stale);
      expect((layout.stage.width, layout.creaseWidth), (cx - 20, 40));
    }
    // 立放：折痕横穿，上下各让到区域之外。
    const double cy = 951 / 2;
    layout = resolve(
      _innerPortrait,
      const Rect.fromLTRB(0, cy - 32, 669, cy + 32),
    );
    expect(layout.tabletop, isTrue);
    expect(layout.videoArea.height, cy - 32);
    expect(layout.controlsTop, cy + 32);
    layout = resolve(
      _innerPortrait,
      const Rect.fromLTRB(cx - 32, 0, cx + 32, 951),
    );
    expect((layout.videoArea.height, layout.controlsTop), (cy - 20, cy + 20));
  });
}

Set<String> _tooltips(WidgetTester tester) => <String>{
  for (final Element e in find.byType(Tooltip).evaluate())
    (e.widget as Tooltip).message ?? '',
};
