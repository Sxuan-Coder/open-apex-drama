import 'dart:async';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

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
import 'package:apexduanju/services/dlna/cast_controller.dart';
import 'package:apexduanju/services/dlna/dlna_device.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/cast_control_sheet.dart';
import 'package:apexduanju/widgets/cast_device_sheet.dart';
import 'package:apexduanju/widgets/episode_comments_sheet.dart';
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

/// 折痕带下沿：立放时弹层必须整体落在它以下。
const double _creaseBottom = 951 / 2 + 20;

class _VideoEnvironment extends PlayerEnvironment {
  const _VideoEnvironment()
    : super(platformPlayerFactory: FakePlatformPlayer.new);

  @override
  PlayerBundle createPlayer(
    VideoControllerConfiguration configuration, {
    PlayerEntry entry = PlayerEntry.playerScreen,
    PlayerRole role = PlayerRole.main,
    VideoOutputMode? outputMode,
  }) {
    final Player player = Player(platformPlayer: FakePlatformPlayer());
    return (player: player, controller: VideoController(player), probe: null);
  }
}

/// 播放页的各个弹层 / 对话框在 iPhone Duo 立放姿态下的落点。
///
/// 折叠状态经 ApexApp 同款的 [FoldableScope] 注入（同 duo_player_test）。
void main() {
  late StreamController<FoldableData> fold;

  setUp(() {
    fold = StreamController<FoldableData>.broadcast();
    addTearDown(() => unawaited(fold.close()));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    orientationPolicy.debugReset();
    portraitControlsModeNotifier.value = kDefaultPortraitControlsMode;
    landscapeVerticalGestureNotifier.value = kDefaultLandscapeVerticalGesture;
    iosCastEnabledNotifier.value = false;
    savedCastDevicesNotifier.value = const <SavedCastDevice>[];
    addTearDown(() => iosCastEnabledNotifier.value = false);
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

  void useWindow(
    WidgetTester tester,
    Size size, {
    TargetPlatform platform = TargetPlatform.iOS,
  }) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    final FakeViewPadding insets = size.height > size.width
        ? const FakeViewPadding(top: 82 * 3, bottom: 34 * 3)
        : const FakeViewPadding(right: 84 * 3, bottom: 34 * 3);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
  }

  /// 窗口正中 40pt 宽的折痕带：窗口竖向时横穿，横向时竖穿。
  Rect crease(Size size) => size.width > size.height
      ? Rect.fromLTWH(size.width / 2 - 20, 0, 40, size.height)
      : Rect.fromLTWH(0, size.height / 2 - 20, size.width, 40);

  FoldableData foldData(HingeStatus status, Size size) => FoldableData(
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
        bounds: crease(size),
        isActive: status == HingeStatus.partiallyOpen,
      ),
    ],
    displayFeatures: const <DisplayFeature>[],
  );

  Future<void> setFold(
    WidgetTester tester,
    HingeStatus status, {
    Size size = _innerPortrait,
  }) async {
    fold.add(foldData(status, size));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Widget app(Widget home, {TransitionBuilder? builder}) => MaterialApp(
    theme: AppTheme.light,
    builder:
        builder ??
        (BuildContext context, Widget? child) =>
            FoldableScope(debugData: fold.stream, child: child!),
    home: home,
  );

  Future<void> pumpPlayer(WidgetTester tester, Size size) async {
    useWindow(tester, size);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
          commentRepositoryProvider.overrideWithValue(MockCommentRepository()),
        ],
        child: app(
          PlayerScreen(drama: mockHero, environment: const _VideoEnvironment()),
        ),
      ),
    );
    await settle(tester);
  }

  /// 投屏控制面板要先连上设备才会从播放页弹出（起本地代理、连电视），
  /// 测试里直接调它的入口函数，折叠环境与播放页相同。
  ///
  /// [androidHinge]：安卓没有折痕桥接，改为手工注入「半折 + 横向铰链」。
  Future<void> pumpCastControls(
    WidgetTester tester,
    Size size, {
    bool androidHinge = false,
  }) async {
    useWindow(
      tester,
      size,
      platform: androidHinge ? TargetPlatform.android : TargetPlatform.iOS,
    );
    final CastController controller = CastController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                onPressed: () => showCastControlSheet(
                  context,
                  controller,
                  onStop: () async {},
                ),
                child: const Text('面板'),
              ),
            ),
          ),
        ),
        builder: !androidHinge
            ? null
            : (BuildContext context, Widget? child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  displayFeatures: <DisplayFeature>[
                    DisplayFeature(
                      bounds: crease(size),
                      type: DisplayFeatureType.hinge,
                      state: DisplayFeatureState.postureHalfOpened,
                    ),
                  ],
                ),
                child: DuoMediaQuery(
                  data: foldData(HingeStatus.partiallyOpen, size),
                  child: child!,
                ),
              ),
      ),
    );
  }

  /// 选设备弹层的直调桩：播放页入口读不到注入的设备解析，设备列表与
  /// 「手动添加」对话框用它验证。
  Future<void> pumpCastPicker(WidgetTester tester, Size size) async {
    useWindow(tester, size);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                onPressed: () => showCastDevicePicker(
                  context,
                  fetchDevice: (Uri location) async => DlnaDevice(
                    name: '电视 ${location.host.split('.').last}',
                    location: location,
                    avTransportUrl: location.resolve('/av'),
                  ),
                ),
                child: const Text('面板'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 点一下 [target] 并等弹层进场。
  Future<void> open(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    debugDefaultTargetPlatformOverride = null;
  }

  /// 最上层那张底部弹层的矩形。
  Rect sheet(WidgetTester tester) =>
      tester.getRect(find.byType(BottomSheet).last);

  /// [rect] 整体在折痕带以下、窗口以内；[minHeight] 防止弹层被压扁也算过。
  void expectBelowCrease(Rect rect, {String? reason, double minHeight = 80}) {
    expect(rect.top, greaterThanOrEqualTo(_creaseBottom), reason: reason);
    expect(rect.bottom, lessThanOrEqualTo(951), reason: reason);
    expect(rect.height, greaterThan(minHeight), reason: reason);
  }

  group('立放：弹层整体落在折痕以下', () {
    testWidgets('弹幕设置', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      // Duo 上操作栏的设置项统一开「播放设置」，弹幕设置在它里面。
      await open(tester, find.byTooltip('播放设置'));
      await open(tester, find.text('弹幕设置'));
      expect(find.text('出现位置'), findsOneWidget);
      expectBelowCrease(sheet(tester));
      await close(tester);
    });

    testWidgets('投屏选设备', (WidgetTester tester) async {
      iosCastEnabledNotifier.value = true;
      await pumpPlayer(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      await open(tester, find.byTooltip('投屏'));
      expect(find.text('手动添加'), findsOneWidget);
      expectBelowCrease(sheet(tester));
      await close(tester);
    });

    testWidgets('投屏设备很多时列表在下半屏内滚动', (WidgetTester tester) async {
      savedCastDevicesNotifier.value = <SavedCastDevice>[
        for (int i = 1; i <= 12; i++)
          SavedCastDevice(
            name: '电视 $i',
            location: Uri.parse('http://192.168.1.$i:8080/desc.xml'),
          ),
      ];
      // 设备行的 ListTile 外层是带底色的 Container，debug 下每行都会报一条
      // 「ink splashes may be invisible」；与落点无关的既有问题，只滤掉这一条。
      final FlutterExceptionHandler? report = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        if (!details.exceptionAsString().startsWith('ListTile background')) {
          report?.call(details);
        }
      };
      addTearDown(() => FlutterError.onError = report);
      await pumpCastPicker(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      await open(tester, find.text('面板'));
      expectBelowCrease(sheet(tester));
      expect(find.text('电视 12'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('电视 12'),
        120,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
      );
      expectBelowCrease(tester.getRect(find.text('电视 12')), minHeight: 0);
      expectBelowCrease(sheet(tester));
      await close(tester);
      FlutterError.onError = report;
    });

    testWidgets('「手动添加」要打字：对话框留在折痕以上，键盘弹出也不被挤压', (WidgetTester tester) async {
      await pumpCastPicker(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      await open(tester, find.text('面板'));
      await open(tester, find.text('手动添加'));
      Rect dialog() => tester.getRect(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Material),
            )
            .first,
      );
      final Rect before = dialog();
      expect(before.bottom, lessThanOrEqualTo(951 / 2 - 20));
      // 键盘从窗口底边升起，占的是下半屏。
      tester.view.viewInsets = const FakeViewPadding(bottom: 320 * 3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(dialog(), before);
      await close(tester);
    });

    testWidgets('投屏控制面板', (WidgetTester tester) async {
      await pumpCastControls(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      await open(tester, find.text('面板'));
      expect(find.text('结束投屏'), findsOneWidget);
      expectBelowCrease(sheet(tester));
      await close(tester);
    });

    testWidgets('播放设置，及其上叠的三个选择层', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      await open(tester, find.byTooltip('播放设置'));
      expectBelowCrease(sheet(tester), reason: '播放设置');
      // 可选行全开时末行（音量）仍在弹层内，没有被裁掉。
      expect(
        tester.getRect(find.text('音量')).bottom,
        lessThan(sheet(tester).bottom),
      );

      for (final String row in <String>['竖屏控制栏', '横屏上下滑动', '控制栏自动隐藏']) {
        await open(tester, find.text(row));
        expect(find.byType(BottomSheet), findsNWidgets(2), reason: row);
        expectBelowCrease(sheet(tester), reason: row);
        Navigator.of(tester.element(find.byType(BottomSheet).last)).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }
      await close(tester);
    });

    testWidgets('定时关闭', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      await open(tester, find.byTooltip('定时关闭'));
      expectBelowCrease(sheet(tester));
      await close(tester);
    });

    testWidgets('评论：面板限在下半屏，页签与列表都在里面', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen);
      await open(tester, find.byTooltip('查看评论'));
      expect(find.byType(EpisodeCommentsSheet), findsOneWidget);
      expectBelowCrease(sheet(tester), minHeight: 320);
      for (final String tab in <String>['本集评论', '整剧剧评']) {
        final Rect r = tester.getRect(find.text(tab).hitTestable());
        expect(r.top, greaterThan(sheet(tester).top), reason: tab);
      }
      // 列表吃掉页签以下的高度，自己滚动，不把面板顶过折痕。
      final Rect list = tester.getRect(
        find
            .descendant(
              of: find.byType(EpisodeCommentsSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(list.top, greaterThan(_creaseBottom));
      expect(list.bottom, lessThanOrEqualTo(951 - 34));
      await close(tester);
    });
  });

  group('其余姿态与平台维持原样', () {
    testWidgets('内屏竖向展平：弹层仍贴窗口底边', (WidgetTester tester) async {
      await pumpPlayer(tester, _innerPortrait);
      await setFold(tester, HingeStatus.fullyOpen);
      await open(tester, find.byTooltip('播放设置'));
      await open(tester, find.text('弹幕设置'));
      final Rect rect = sheet(tester);
      expect((rect.left, rect.right, rect.bottom), (0, 669, 951));
      await close(tester);
    });

    testWidgets('内屏横向半折：弹层仍在折痕左侧', (WidgetTester tester) async {
      await pumpCastControls(tester, _innerLandscape);
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerLandscape);
      await open(tester, find.text('面板'));
      final Rect rect = sheet(tester);
      expect((rect.left, rect.right, rect.bottom), (0, 951 / 2 - 20, 669));
      await close(tester);
    });

    testWidgets('安卓折叠屏的横向铰链：沿用框架默认落点', (WidgetTester tester) async {
      await pumpCastControls(tester, _innerPortrait, androidHinge: true);
      await open(tester, find.text('面板'));
      final Rect rect = sheet(tester);
      expect((rect.left, rect.right, rect.bottom), (0, 669, 951 / 2 - 20));
      await close(tester);
    });
  });
}
