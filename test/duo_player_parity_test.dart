import 'dart:async';
import 'dart:ui' show DisplayFeature;

import 'package:apexduanju/app.dart';
import 'package:apexduanju/app_state/cast_prefs.dart';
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

/// 一种设备姿态：窗口尺寸 + 铰链状态。
class _Pose {
  const _Pose(
    this.name,
    this.size,
    this.hinge, {
    this.collapsed = false,
    this.fullscreen = false,
    this.bare = false,
  });

  final String name;
  final Size size;
  final HingeStatus hinge;

  /// 打开后先收起信息面板 / 先进全屏（内屏横向才有区别）。
  final bool collapsed;
  final bool fullscreen;

  /// 进全屏后系统不再报竖栏（真机内屏全屏：状态栏收起，侧向安全区归零）。
  final bool bare;

  bool get landscape => size.width > size.height;
  bool get tabletop => !landscape && hinge == HingeStatus.partiallyOpen;

  /// 竖屏剧在内屏横向分栏，画面窗格只占折痕左侧。
  double get stageWidth =>
      landscape && size.shortestSide >= 600 ? size.width / 2 - 20 : size.width;

  /// 画面上的一点：[fraction] 是在画面窗格里的横向位置。
  Offset at(double fraction) =>
      Offset(stageWidth * fraction, tabletop ? 230 : size.height / 2);

  @override
  String toString() => name;
}

const _Pose _outerPortrait = _Pose(
  '外屏竖向 466x678',
  Size(466, 678),
  HingeStatus.closed,
);
const _Pose _outerLandscape = _Pose(
  '外屏横向 678x466',
  Size(678, 466),
  HingeStatus.closed,
);
const _Pose _innerFlat = _Pose(
  '内屏横向展平 951x669',
  Size(951, 669),
  HingeStatus.fullyOpen,
);
const _Pose _innerBook = _Pose(
  '内屏横向半折 951x669',
  Size(951, 669),
  HingeStatus.partiallyOpen,
);
const _Pose _innerPortraitFlat = _Pose(
  '内屏竖向展平 669x951',
  Size(669, 951),
  HingeStatus.fullyOpen,
);
const _Pose _tabletop = _Pose(
  '立放 669x951',
  Size(669, 951),
  HingeStatus.partiallyOpen,
);

const List<_Pose> _poses = <_Pose>[
  _outerPortrait,
  _outerLandscape,
  _innerFlat,
  _innerBook,
  _innerPortraitFlat,
  _tabletop,
];

/// 操作栏换地方的几种状态：内屏横向带面板、全屏时它压在画面上，收起
/// 面板回到竖栏；外屏横向全屏也压在画面上。入口相关的探针把它们都算上。
const _Pose _innerCollapsed = _Pose(
  '内屏横向收起面板 951x669',
  Size(951, 669),
  HingeStatus.fullyOpen,
  collapsed: true,
);
const _Pose _innerFullscreen = _Pose(
  '内屏横向全屏 951x669',
  Size(951, 669),
  HingeStatus.fullyOpen,
  fullscreen: true,
);
const _Pose _innerFullscreenBare = _Pose(
  '内屏横向全屏（系统不报竖栏） 951x669',
  Size(951, 669),
  HingeStatus.fullyOpen,
  fullscreen: true,
  bare: true,
);
const _Pose _outerFullscreen = _Pose(
  '外屏横向全屏 678x466',
  Size(678, 466),
  HingeStatus.closed,
  fullscreen: true,
);
const List<_Pose> _entryPoses = <_Pose>[
  ..._poses,
  _innerCollapsed,
  _innerFullscreen,
  _innerFullscreenBare,
  _outerFullscreen,
];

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

/// 播放设置里的全部行。
const List<String> _settingRows = <String>[
  '清晰度',
  '弹幕设置',
  '下载本集',
  '自动播放',
  '竖屏控制栏',
  '横屏上下滑动',
  '控制栏自动隐藏',
  '音量',
];

/// 功能对等：Apple 要求「一个姿态下够得着的，所有姿态都够得着」。
///
/// 每个探针在六种姿态下各做一遍同样的手势 / 打开同样的入口，把结果记成
/// 文字；同一探针各姿态的结果按下面的规则比对：
/// - 与朝向无关的手势和全部入口：六种姿态完全一致；
/// - 上游手机本来就随横竖屏变的手势（竖滑、长按中间）：内屏与外屏同朝向
///   时一致，即「不随哪块屏变」。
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
    iosCastEnabledNotifier.value = false;
    orientationPolicy.debugReset();
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async => null,
    );
    const MethodChannel screen = MethodChannel('apexduanju/screen');
    messenger.setMockMethodCallHandler(
      screen,
      (MethodCall call) async => call.method == 'getBrightness' ? 0.5 : null,
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(screen, null);
      portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
      landscapeVerticalGestureNotifier.value = kDefaultLandscapeVerticalGesture;
    });
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// 以 [pose] 打开播放页，片源是竖屏剧。
  Future<void> pumpPlayer(WidgetTester tester, _Pose pose) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final Size size = pose.size;
    // 内屏竖向状态栏在顶部，其余姿态在右侧竖栏。
    final FakeViewPadding insets = size == _tabletop.size
        ? const FakeViewPadding(top: 82 * 3, bottom: 34 * 3)
        : const FakeViewPadding(right: 84 * 3, bottom: 34 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    created.clear();
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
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
        status: pose.hinge,
        angleDegrees: switch (pose.hinge) {
          HingeStatus.closed => 0,
          HingeStatus.partiallyOpen => 95,
          _ => 180,
        },
        regions: const <ReservedRegion>[],
        displayFeatures: const <DisplayFeature>[],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    created.single.emitVideoSize(1080, 1920);
    await tester.pump();
    await tester.pump();
    if (pose.collapsed) {
      await tester.tap(find.byTooltip('收起面板'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('player-episode-panel')), findsNothing);
    }
    if (pose.fullscreen) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('player-episode-panel')), findsNothing);
      if (pose.bare) {
        const FakeViewPadding bare = FakeViewPadding(bottom: 34 * 3);
        tester.view.padding = bare;
        tester.view.viewPadding = bare;
        await tester.pump(const Duration(milliseconds: 300));
      }
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  }

  int opens() => created
      .expand((FakePlatformPlayer p) => p.calls)
      .where((String call) => call.startsWith('open:'))
      .length;

  bool playing() => created.single.state.playing;

  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
      .opacity;

  /// 单击画面并等过双击判定窗口。
  Future<void> tap(WidgetTester tester, Offset point) async {
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 让控制层处于显示态（已隐藏就单击一次唤出）。
  Future<void> showControls(WidgetTester tester, _Pose pose) async {
    if (opacity(tester) == 0) {
      await tap(tester, pose.at(0.12));
    }
    expect(opacity(tester), 1, reason: '$pose 控制层唤不出来');
  }

  /// 分步拖动（单次大跳会被识别器当作越界抖动）。
  Future<TestGesture> drag(
    WidgetTester tester,
    Offset start,
    Offset delta, {
    bool release = true,
  }) async {
    final TestGesture gesture = await tester.startGesture(start);
    for (int i = 0; i < 10; i++) {
      await gesture.moveBy(delta / 10);
      await tester.pump(const Duration(milliseconds: 16));
    }
    if (release) {
      await gesture.up();
      await tester.pump();
    }
    return gesture;
  }

  /// 操作栏的条目（竖栏里放不下的在「更多」里，同样算数）。任何姿态下
  /// 操作栏有且只有一个。
  List<PlayerRailItem> railItems(WidgetTester tester) {
    final Finder strip = find.byType(PlayerStripRail);
    expect(
      strip.evaluate().length + find.byType(PlayerActionRail).evaluate().length,
      1,
      reason: '操作栏不止一个，或者一个都没有',
    );
    return strip.evaluate().isNotEmpty
        ? tester.widget<PlayerStripRail>(strip).items
        : tester.widget<PlayerActionRail>(find.byType(PlayerActionRail)).items;
  }

  String railLabel(PlayerRailItem item) => switch (item.tooltip ?? item.label) {
    '弹幕开' || '弹幕关' => '弹幕',
    '已收藏' => '收藏',
    final String other => other,
  };

  /// 点操作栏里的一项；被收进「更多」时先展开菜单。
  Future<bool> tapRail(WidgetTester tester, String tooltip) async {
    Finder target = find.byTooltip(tooltip).hitTestable();
    if (target.evaluate().isEmpty) {
      final Finder more = find.byTooltip('更多').hitTestable();
      if (more.evaluate().isEmpty) {
        return false;
      }
      await tester.tap(more);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      target = find.text(tooltip).hitTestable();
      if (target.evaluate().isEmpty) {
        return false;
      }
    }
    await tester.tap(target.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    return true;
  }

  // ---- 探针：每个在给定姿态下做一件事，返回观察到的结果 ----

  Future<String> swipeUp(WidgetTester tester, _Pose pose) async {
    final TestGesture gesture = await drag(
      tester,
      pose.at(0.3),
      const Offset(0, -300),
      release: false,
    );
    // 亮度 / 音量的浮层只在拖动中与松手后片刻显示。
    final String? hud = find.text('亮度').evaluate().isNotEmpty
        ? '调亮度'
        : find.text('音量').evaluate().isNotEmpty
        ? '调音量'
        : null;
    await gesture.up();
    await settle(tester);
    return opens() == 2 ? '切到下一集' : hud ?? '无反应';
  }

  Future<String> swipeUpEpisodePref(WidgetTester tester, _Pose pose) {
    landscapeVerticalGestureNotifier.value =
        LandscapeVerticalGesture.swipeEpisode;
    return swipeUp(tester, pose);
  }

  Future<String> longPress(WidgetTester tester, Offset point) async {
    final TestGesture gesture = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 700));
    final String result = created.single.state.rate == 2
        ? '临时 2 倍速'
        : find.text('播放设置').evaluate().isNotEmpty
        ? '打开播放设置'
        : '无反应';
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    return result;
  }

  Future<String> singleTap(WidgetTester tester, _Pose pose) async {
    await showControls(tester, pose);
    await tap(tester, pose.at(0.12));
    if (!playing()) {
      return '暂停';
    }
    return opacity(tester) == 0 ? '收起控制栏' : '控制栏不动';
  }

  Future<String> doubleTap(WidgetTester tester, _Pose pose) async {
    await tester.tapAt(pose.at(0.12));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(pose.at(0.12));
    await tester.pump(const Duration(milliseconds: 400));
    return playing() ? '无反应' : '暂停';
  }

  Future<String> autoHide(WidgetTester tester, _Pose pose) async {
    await showControls(tester, pose);
    // 先收起再唤出，计时起点才确定；立放时控件不挡画面，本来就收不起。
    if (!pose.tabletop) {
      await tap(tester, pose.at(0.12));
      if (opacity(tester) == 1) {
        return '收不起来';
      }
      await tester.tapAt(pose.at(0.12));
      await tester.pump(const Duration(milliseconds: 330));
    }
    for (int ms = 0; ms <= 5000; ms += 100) {
      if (opacity(tester) == 0) {
        return '${(ms / 1000).round()} 秒后收起';
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
    return '常显';
  }

  Future<String> lock(WidgetTester tester, _Pose pose) async {
    await showControls(tester, pose);
    final Finder button = find.byTooltip('锁定控制层').hitTestable();
    if (button.evaluate().isEmpty) {
      return '无入口';
    }
    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 300));
    return find.byTooltip('解除锁定').evaluate().isNotEmpty ? '可锁定' : '点了没锁上';
  }

  Future<String> scrub(WidgetTester tester, _Pose pose) async {
    final TestGesture gesture = await drag(
      tester,
      pose.at(0.3),
      const Offset(120, 0),
      release: false,
    );
    final String result = find.text('松手跳转').evaluate().isNotEmpty
        ? '拖动进度'
        : '无反应';
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    return result;
  }

  Future<String> rail(WidgetTester tester, _Pose pose) async {
    await showControls(tester, pose);
    return railItems(tester).map(railLabel).join(' / ');
  }

  Future<String> settings(WidgetTester tester, _Pose pose) async {
    await showControls(tester, pose);
    if (!await tapRail(tester, '播放设置')) {
      return '无入口';
    }
    return <String>[
      for (final String row in _settingRows)
        if (find
            .descendant(of: find.byType(BottomSheet), matching: find.text(row))
            .evaluate()
            .isNotEmpty)
          row,
    ].join(' / ');
  }

  /// 页面上直接点得到的控件（tooltip），加上操作栏与播放设置里的条目。
  Future<String> reachable(WidgetTester tester, _Pose pose) async {
    await showControls(tester, pose);
    final Set<String> found = <String>{
      for (final Element e in find.byType(Tooltip).hitTestable().evaluate())
        (e.widget as Tooltip).message ?? '',
      ...railItems(tester).map(railLabel),
      // 没有 tooltip 的入口：倍速文字钮、竖屏的选集条、常驻选集面板。
      if (find.text('倍速').hitTestable().evaluate().isNotEmpty) '倍速',
      if (find
              .byWidgetPredicate(
                (Widget w) => '${w.runtimeType}' == '_CompactEpisodeBar',
              )
              .hitTestable()
              .evaluate()
              .isNotEmpty ||
          find.byKey(const Key('player-episode-panel')).evaluate().isNotEmpty)
        '选集',
    };
    if (await tapRail(tester, '播放设置')) {
      for (final String row in _settingRows) {
        if (find.text(row).evaluate().isNotEmpty) {
          found.add(row);
        }
      }
    }
    const Map<String, List<String>> functions = <String, List<String>>{
      '返回': <String>['返回'],
      // 外屏横向锁了方向，按钮显示的是「退出全屏」，同一个入口。
      '全屏': <String>['全屏', '退出全屏'],
      '倍速': <String>['倍速'],
      '选集': <String>['选集'],
      '定时关闭': <String>['定时关闭'],
      '投屏': <String>['投屏'],
      '锁定': <String>['锁定控制层'],
      '清晰度': <String>['清晰度'],
      '下载': <String>['下载本集'],
      '弹幕开关': <String>['弹幕'],
      '弹幕设置': <String>['弹幕设置'],
      '收藏': <String>['收藏'],
      '评论': <String>['查看评论'],
      '分享': <String>['分享'],
      '播放设置': <String>['播放设置'],
      '自动播放': <String>['自动播放'],
      '音量': <String>['音量', '静音'],
      '竖屏控制栏': <String>['竖屏控制栏'],
      '横屏上下滑动': <String>['横屏上下滑动'],
    };
    return <String>[
      for (final MapEntry<String, List<String>> f in functions.entries)
        if (!f.value.any(found.contains)) f.key,
    ].join('、').replaceFirst(RegExp(r'^$'), '（全部可达）');
  }

  Future<String> pauseOnTapPref(WidgetTester tester, _Pose pose) async {
    portraitControlsModeNotifier.value = PortraitControlsMode.pauseWithControls;
    await tester.pump();
    await tap(tester, pose.at(0.12));
    return playing() ? '不暂停' : '暂停';
  }

  Future<String> alwaysVisiblePref(WidgetTester tester, _Pose pose) async {
    portraitControlsModeNotifier.value = PortraitControlsMode.alwaysVisible;
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    return opacity(tester) == 1 ? '常显' : '照常收起';
  }

  /// 跑一个探针，返回各姿态的结果。
  Future<Map<_Pose, String>> run(
    WidgetTester tester,
    String name,
    Future<String> Function(WidgetTester, _Pose) probe, {
    List<_Pose> poses = _poses,
  }) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    final Map<_Pose, String> results = <_Pose, String>{};
    for (final _Pose pose in poses) {
      portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
      landscapeVerticalGestureNotifier.value = kDefaultLandscapeVerticalGesture;
      iosCastEnabledNotifier.value = true;
      await pumpPlayer(tester, pose);
      results[pose] = await probe(tester, pose);
      expect(tester.takeException(), isNull, reason: '$name @ $pose');
      await close(tester);
    }
    debugDefaultTargetPlatformOverride = null;
    // 对照表：改动前后各跑一遍即可比出差异。
    debugPrint('PARITY | $name | ${poses.map((p) => results[p]).join(' | ')}');
    return results;
  }

  /// 跑过的姿态完全一致。
  void expectSame(Map<_Pose, String> results, String expected) {
    expect(results.length, greaterThanOrEqualTo(_poses.length));
    for (final MapEntry<_Pose, String> entry in results.entries) {
      expect(entry.value, expected, reason: '${entry.key}');
    }
  }

  /// 只随横竖屏变、不随哪块屏变。
  void expectByOrientation(
    Map<_Pose, String> results, {
    required String portrait,
    required String landscape,
  }) {
    for (final _Pose pose in _poses) {
      expect(
        results[pose],
        pose.landscape ? landscape : portrait,
        reason: '$pose',
      );
    }
  }

  testWidgets('竖滑（默认偏好）：竖向切集，横向调亮度', (WidgetTester tester) async {
    expectByOrientation(
      await run(tester, '竖滑·默认偏好', swipeUp),
      portrait: '切到下一集',
      landscape: '调亮度',
    );
  });

  testWidgets('竖滑（横屏偏好选上下切集）：所有姿态都能滑动切集', (WidgetTester tester) async {
    expectSame(await run(tester, '竖滑·横屏偏好=上下切集', swipeUpEpisodePref), '切到下一集');
  });

  testWidgets('长按画面侧边：临时倍速', (WidgetTester tester) async {
    expectSame(
      await run(
        tester,
        '长按侧边',
        (WidgetTester t, _Pose pose) => longPress(t, pose.at(0.12)),
      ),
      '临时 2 倍速',
    );
  });

  testWidgets('长按画面中间：竖向开播放设置，横向临时倍速', (WidgetTester tester) async {
    expectByOrientation(
      await run(
        tester,
        '长按中间',
        (WidgetTester t, _Pose pose) => longPress(t, pose.at(0.5)),
      ),
      portrait: '打开播放设置',
      landscape: '临时 2 倍速',
    );
  });

  testWidgets('单击：显隐控制栏（立放时控件不挡画面，常显）', (WidgetTester tester) async {
    final Map<_Pose, String> results = await run(tester, '单击', singleTap);
    for (final _Pose pose in _poses) {
      expect(results[pose], pose.tabletop ? '控制栏不动' : '收起控制栏', reason: '$pose');
    }
  });

  testWidgets('双击：播放 / 暂停', (WidgetTester tester) async {
    expectSame(await run(tester, '双击', doubleTap), '暂停');
  });

  testWidgets('控制栏自动收起的时长一致', (WidgetTester tester) async {
    final Map<_Pose, String> results = await run(tester, '自动收起', autoHide);
    for (final _Pose pose in _poses) {
      expect(results[pose], pose.tabletop ? '常显' : '2 秒后收起', reason: '$pose');
    }
  });

  testWidgets('锁定控制层', (WidgetTester tester) async {
    expectSame(await run(tester, '锁定', lock), '可锁定');
  });

  testWidgets('左右滑：拖动进度', (WidgetTester tester) async {
    expectSame(await run(tester, '左右滑', scrub), '拖动进度');
  });

  testWidgets('操作栏条目与顺序一致', (WidgetTester tester) async {
    expectSame(
      await run(tester, '操作栏', rail, poses: _entryPoses),
      '弹幕 / 播放设置 / 收藏 / 查看评论 / 分享',
    );
  });

  testWidgets('播放设置：每个姿态都有入口，行也一样', (WidgetTester tester) async {
    expectSame(
      await run(tester, '播放设置', settings, poses: _entryPoses),
      _settingRows.join(' / '),
    );
  });

  testWidgets('全部功能在每个姿态都够得着', (WidgetTester tester) async {
    expectSame(
      await run(tester, '够不着的功能', reachable, poses: _entryPoses),
      '（全部可达）',
    );
  });

  testWidgets('偏好「单击暂停并出现」：只管竖向，与哪块屏无关', (WidgetTester tester) async {
    expectByOrientation(
      await run(tester, '单击·偏好=单击暂停', pauseOnTapPref),
      portrait: '暂停',
      landscape: '不暂停',
    );
  });

  testWidgets('偏好「常显」：只管竖向，与哪块屏无关', (WidgetTester tester) async {
    expectByOrientation(
      await run(tester, '5 秒无操作·偏好=常显', alwaysVisiblePref),
      portrait: '常显',
      landscape: '照常收起',
    );
  });
}
