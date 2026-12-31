// 看剧流在 iPhone Duo 上的双窗格：内屏横向左画面右信息、立放上画面下
// 信息；外屏与其它平台维持单页叠层。折叠、展开、旋转不重建播放器。
import 'dart:async';
import 'dart:ui' show DisplayFeature;

import 'package:apexduanju/app.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/player/feed_stage_layout.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/video_output.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/app_pill_button.dart';
import 'package:apexduanju/widgets/duo_layout.dart';
import 'package:apexduanju/widgets/duo_tab_bar.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';
import 'package:apexduanju/widgets/watch_feed_page.dart';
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

/// 折痕带：内屏正中 40pt。
const double _creaseStart = 951 / 2 - 20;
const double _creaseEnd = 951 / 2 + 20;

/// 假播放器没有原生视频输出，首帧永远等不到；直接视为已出帧，让真实的
/// [Video] 留在树里。
class _ReadyVideoController extends VideoController {
  _ReadyVideoController(super.player);

  @override
  Future<void> get waitUntilFirstFrameRendered async {}
}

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
    return (
      player: player,
      controller: _ReadyVideoController(player),
      probe: null,
    );
  }
}

/// 外壳的最小替身：竖栏姿态下看剧页铺满窗口，内屏竖向底部是标签栏。
class _Host extends StatelessWidget {
  const _Host({required this.environment, this.textScale = 1});

  final PlayerEnvironment environment;

  /// 只放大看剧页：底部标签栏在 ×2 以上自己会溢出 1px，与本页无关。
  final double textScale;

  @override
  Widget build(BuildContext context) {
    final bool bottomBar =
        defaultTargetPlatform == TargetPlatform.iOS &&
        DuoPose.of(context) == null;
    return Scaffold(
      backgroundColor: Colors.black,
      // Scaffold 会改写 body 的安全区，放大倍数要叠在它给的数据上。
      body: Builder(
        builder: (BuildContext context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: WatchFeedScreen(environment: environment),
        ),
      ),
      bottomNavigationBar: bottomBar
          ? AppBottomNav(index: 2, onChanged: (int _) {})
          : null,
    );
  }
}

void main() {
  late List<FakePlatformPlayer> created;
  late StreamController<FoldableData> fold;

  setUp(() {
    created = <FakePlatformPlayer>[];
    fold = StreamController<FoldableData>.broadcast();
    addTearDown(() => unawaited(fold.close()));
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  void resize(WidgetTester tester, Size size, {bool duo = true}) {
    final FakeViewPadding insets = !duo
        ? const FakeViewPadding(top: 47, bottom: 34)
        : size == _innerPortrait
        ? const FakeViewPadding(top: 82, bottom: 34)
        : const FakeViewPadding(right: _strip, bottom: 34);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = insets
      ..viewPadding = insets;
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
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

  Future<void> pumpApp(
    WidgetTester tester,
    Size size, {
    Widget? home,
    TargetPlatform platform = TargetPlatform.iOS,
    bool duo = true,
    double textScale = 1,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    addTearDown(tester.view.reset);
    resize(tester, size, duo: duo);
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
          home:
              home ??
              _Host(
                environment: _VideoEnvironment(created.add),
                textScale: textScale,
              ),
        ),
      ),
    );
    await settle(tester);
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

  FakePlatformPlayer playing() =>
      created.singleWhere((FakePlatformPlayer p) => p.state.playing);

  Drama current(WidgetTester tester) =>
      tester.widget<WatchFeedPage>(find.byType(WatchFeedPage)).drama;

  final Finder feed = find.byType(WatchFeedScreen);

  /// 看剧页里的全部文字。封面图的水印字、播放器自带的字幕层属于画面，
  /// 不算。
  Map<String, Rect> texts(WidgetTester tester) => <String, Rect>{
    for (final Element e
        in find.descendant(of: feed, matching: find.byType(Text)).evaluate())
      if (find
          .ancestor(
            of: find.byElementPredicate((Element o) => identical(o, e)),
            matching: find.byWidgetPredicate(
              (Widget w) => w is PosterArtwork || w is Video,
            ),
          )
          .evaluate()
          .isEmpty)
        '${(e.widget as Text).data}': tester.getRect(
          find.byElementPredicate((Element o) => identical(o, e)),
        ),
  };

  /// 看剧页里的全部可点控件（整块画面的点按层除外）。
  Map<String, Rect> targets(WidgetTester tester) => <String, Rect>{
    for (final Element e
        in find
            .descendant(
              of: feed,
              matching: find.byWidgetPredicate((Widget w) => w is InkResponse),
            )
            .evaluate())
      '${e.widget.runtimeType}#${e.hashCode}': tester.getRect(
        find.byElementPredicate((Element o) => identical(o, e)),
      ),
  };

  Map<String, Rect> chrome(WidgetTester tester) => <String, Rect>{
    ...texts(tester),
    ...targets(tester),
  };

  /// 今天的单页叠层：信息压在画面左下，标题栏在顶部居中。
  ///
  /// [duo] 为 false（普通手机、平板、安卓）：底部是原来的固定留白 22，不看
  /// 安全区。
  void expectOverlay(
    WidgetTester tester,
    Size size, {
    double safeTop = 0,
    double safeRight = 0,
    bool duo = true,
  }) {
    final Rect page = tester.getRect(find.byType(WatchFeedPage));
    expect(page.topLeft, Offset.zero);
    expect(page.width, size.width);
    // 底部有标签栏时安全区已被它吃掉。
    final double safeBottom = !duo || page.height < size.height ? 0 : 34;
    final double bottom =
        page.height - (safeBottom + 8 > 22 ? safeBottom + 8 : 22);
    final Drama drama = current(tester);
    expect(tester.getRect(find.byType(AppPillButton)).left, 20);
    expect(tester.getRect(find.byType(AppPillButton)).bottom, bottom);
    expect(tester.getRect(find.text(drama.title)).left, 20);
    final Text synopsis = tester.widget(find.text(drama.description));
    expect(synopsis.maxLines, 2);
    expect(
      tester.getRect(find.text(drama.description)).right,
      lessThanOrEqualTo(size.width - safeRight - 20),
    );
    final Rect title = tester.getRect(find.text('推荐'));
    expect(title.center.dx, (size.width - safeRight) / 2);
    expect(title.top, greaterThanOrEqualTo(safeTop));
    expect(title.bottom, lessThanOrEqualTo(safeTop + 44));
    expect(
      tester.getRect(find.byTooltip('换一批')).right,
      size.width - safeRight - 8,
    );
    expect(tester.getRect(find.byTooltip('静音')).top, lessThan(safeTop + 44));
  }

  group('内屏横向：左画面、右信息', () {
    for (final HingeStatus status in <HingeStatus>[
      HingeStatus.fullyOpen,
      HingeStatus.partiallyOpen,
    ]) {
      testWidgets('$status：画面在左半，文字与按钮在右半且不进折痕与竖栏', (
        WidgetTester tester,
      ) async {
        await pumpApp(tester, _innerLandscape);
        await setFold(tester, status);
        created.first.emitVideoSize(1080, 1920);
        await tester.pump();

        final Rect video = tester.getRect(find.byType(Video));
        expect(video.left, 0);
        expect(video.right, _creaseStart);
        expect(video.top, 0);
        expect(video.bottom, 669);

        final Map<String, Rect> rects = chrome(tester);
        final Drama drama = current(tester);
        expect(
          rects.keys,
          containsAll(<String>[
            '推荐',
            drama.title,
            drama.description,
            '看全集',
            '上滑看下一部',
          ]),
        );
        expect(targets(tester), hasLength(3), reason: '静音、换一批、看全集');
        for (final MapEntry<String, Rect> entry in rects.entries) {
          expect(
            entry.value.left,
            greaterThanOrEqualTo(_creaseEnd),
            reason: '${entry.key} 越过折痕：${entry.value}',
          );
          expect(
            entry.value.right,
            lessThanOrEqualTo(951 - _strip),
            reason: '${entry.key} 进了竖栏：${entry.value}',
          );
          expect(entry.value.top, greaterThanOrEqualTo(0), reason: entry.key);
          expect(
            entry.value.bottom,
            lessThanOrEqualTo(669 - 34),
            reason: entry.key,
          );
        }
        // 标题栏在信息之上，互不重叠。
        expect(rects['推荐']!.bottom, lessThanOrEqualTo(rects[drama.title]!.top));
        expect(
          rects[drama.description]!.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(AppPillButton)).top),
        );
        final Text synopsis = tester.widget(find.text(drama.description));
        expect(synopsis.maxLines, greaterThan(2), reason: '右半有地方多放几行简介');
        await close(tester);
      });
    }

    testWidgets('折起与展平之间没有元素移动', (WidgetTester tester) async {
      await pumpApp(tester, _innerLandscape);
      await setFold(tester, HingeStatus.fullyOpen);
      final List<Rect> flat = chrome(tester).values.toList();
      final Rect video = tester.getRect(find.byType(Video));
      await setFold(tester, HingeStatus.partiallyOpen);
      expect(chrome(tester).values.toList(), flat);
      expect(tester.getRect(find.byType(Video)), video);
      await close(tester);
    });

    testWidgets('点画面播放 / 暂停，暂停图标在画面上；折痕与信息栏不响应', (WidgetTester tester) async {
      await pumpApp(tester, _innerLandscape);
      await setFold(tester, HingeStatus.partiallyOpen);
      final FakePlatformPlayer player = playing();

      await tester.tapAt(const Offset(951 / 2, 300));
      await settle(tester);
      expect(player.state.playing, isTrue, reason: '折痕带不是点按区');
      await tester.tapAt(const Offset(700, 400));
      await settle(tester);
      expect(player.state.playing, isTrue, reason: '信息栏空白处不暂停');

      await tester.tapAt(const Offset(200, 300));
      await settle(tester);
      expect(player.state.playing, isFalse);
      final Rect icon = tester.getRect(
        find.descendant(
          of: find.byType(WatchFeedPage),
          matching: find.byWidgetPredicate(
            (Widget w) =>
                w is Icon && w.icon == Icons.play_arrow_rounded && w.size == 64,
          ),
        ),
      );
      expect(icon.center.dx, _creaseStart / 2);
      expect(icon.center.dy, 669 / 2);

      await tester.tapAt(const Offset(200, 300));
      await settle(tester);
      expect(player.state.playing, isTrue);
      await close(tester);
    });

    testWidgets('两个窗格里上滑都能翻页', (WidgetTester tester) async {
      await pumpApp(tester, _innerLandscape);
      await setFold(tester, HingeStatus.partiallyOpen);
      double page() =>
          tester.widget<PageView>(find.byType(PageView)).controller!.page!;
      await tester.flingFrom(
        const Offset(200, 500),
        const Offset(0, -400),
        1800,
      );
      await settle(tester);
      expect(page(), 1);
      await tester.flingFrom(
        const Offset(700, 500),
        const Offset(0, -400),
        1800,
      );
      await settle(tester);
      expect(page(), 2);
      await close(tester);
    });

    testWidgets('反向横屏（竖栏在左）：画面让开竖栏，信息仍在右半', (WidgetTester tester) async {
      await pumpApp(tester, _innerLandscape);
      const FakeViewPadding flipped = FakeViewPadding(left: _strip, bottom: 34);
      tester.view
        ..padding = flipped
        ..viewPadding = flipped;
      await setFold(tester, HingeStatus.partiallyOpen);
      expect(
        tester.getRect(find.byType(Video)),
        const Rect.fromLTRB(_strip, 0, _creaseStart, 669),
      );
      final Map<String, Rect> rects = chrome(tester);
      expect(rects.length, greaterThanOrEqualTo(8));
      for (final MapEntry<String, Rect> entry in rects.entries) {
        expect(
          entry.value.left,
          greaterThanOrEqualTo(_creaseEnd),
          reason: entry.key,
        );
        expect(entry.value.right, lessThanOrEqualTo(951), reason: entry.key);
      }
      await close(tester);
    });

    testWidgets('横屏片源也留在左半，版面不跟着片源跳', (WidgetTester tester) async {
      await pumpApp(tester, _innerLandscape);
      await setFold(tester, HingeStatus.fullyOpen);
      final List<Rect> before = chrome(tester).values.toList();
      created.first.emitVideoSize(1920, 1080);
      await tester.pump();
      await tester.pump();
      expect(tester.getRect(find.byType(Video)).right, _creaseStart);
      expect(chrome(tester).values.toList(), before);
      await close(tester);
    });
  });

  group('立放：上画面、下信息', () {
    testWidgets('画面在折痕以上，文字与按钮全部在折痕以下', (WidgetTester tester) async {
      await pumpApp(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerPortrait);

      final Rect video = tester.getRect(find.byType(Video));
      expect(video.top, 0);
      expect(video.bottom, _creaseStart);
      expect(video.width, 669);

      final double navTop = tester.getRect(find.byType(AppBottomNav)).top;
      final Map<String, Rect> rects = chrome(tester);
      final Drama drama = current(tester);
      expect(
        rects.keys,
        containsAll(<String>[
          '推荐',
          drama.title,
          drama.description,
          '看全集',
          '上滑看下一部',
        ]),
      );
      expect(targets(tester), hasLength(3));
      for (final MapEntry<String, Rect> entry in rects.entries) {
        expect(
          entry.value.top,
          greaterThanOrEqualTo(_creaseEnd),
          reason: '${entry.key} 压在折痕或画面上：${entry.value}',
        );
        expect(
          entry.value.bottom,
          lessThanOrEqualTo(navTop),
          reason: entry.key,
        );
        expect(entry.value.left, greaterThanOrEqualTo(0), reason: entry.key);
        expect(entry.value.right, lessThanOrEqualTo(669), reason: entry.key);
      }
      expect(rects['推荐']!.bottom, lessThanOrEqualTo(rects[drama.title]!.top));
      await close(tester);
    });

    testWidgets('画面和下半空白处都能暂停，折痕带不响应', (WidgetTester tester) async {
      await pumpApp(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerPortrait);
      final FakePlatformPlayer player = playing();
      await tester.tapAt(const Offset(334, 951 / 2));
      await settle(tester);
      expect(player.state.playing, isTrue, reason: '折痕带不是点按区');
      await tester.tapAt(const Offset(334, 200));
      await settle(tester);
      expect(player.state.playing, isFalse);
      final Rect icon = tester.getRect(
        find.descendant(
          of: find.byType(WatchFeedPage),
          matching: find.byWidgetPredicate(
            (Widget w) =>
                w is Icon && w.icon == Icons.play_arrow_rounded && w.size == 64,
          ),
        ),
      );
      expect(icon.center, const Offset(669 / 2, _creaseStart / 2));
      // 立在桌上时手在下半：空白处同样能恢复播放。
      final Rect button = tester.getRect(find.byType(AppPillButton));
      await tester.tapAt(Offset(640, button.center.dy));
      await settle(tester);
      expect(player.state.playing, isTrue);
      await close(tester);
    });

    testWidgets('放平后回到单页叠层', (WidgetTester tester) async {
      await pumpApp(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerPortrait);
      await setFold(tester, HingeStatus.fullyOpen, size: _innerPortrait);
      expectOverlay(tester, _innerPortrait, safeTop: 82);
      expect(
        tester.getRect(find.byType(Video)),
        tester.getRect(find.byType(WatchFeedPage)),
      );
      await close(tester);
    });
  });

  group('其余姿态与平台维持单页叠层', () {
    for (final (String name, Size size) in <(String, Size)>[
      ('外屏竖向', _outerPortrait),
      ('外屏横向', _outerLandscape),
    ]) {
      testWidgets('$name：信息与按钮原位；画面让开竖栏', (WidgetTester tester) async {
        await pumpApp(tester, size);
        await setFold(tester, HingeStatus.closed, size: size);
        expectOverlay(tester, size, safeRight: _strip);
        // HIG：铺满全宽的前提是不与灵动岛、状态栏冲突。
        final Rect video = tester.getRect(find.byType(Video));
        expect(video.left, 0);
        expect(video.right, size.width - _strip);
        expect(video.top, 0);
        expect(video.bottom, size.height);
        await close(tester);
      });
    }

    testWidgets('内屏竖向展平：与原来一致', (WidgetTester tester) async {
      await pumpApp(tester, _innerPortrait);
      await setFold(tester, HingeStatus.fullyOpen, size: _innerPortrait);
      expectOverlay(tester, _innerPortrait, safeTop: 82);
      expect(
        tester.getRect(find.byType(Video)),
        tester.getRect(find.byType(WatchFeedPage)),
      );
      await close(tester);
    });

    testWidgets('普通 iPhone 与 iPad：与原来一致', (WidgetTester tester) async {
      await pumpApp(tester, const Size(402, 874), duo: false);
      expectOverlay(tester, const Size(402, 874), safeTop: 47, duo: false);
      expect(
        tester.getRect(find.byType(Video)),
        tester.getRect(find.byType(WatchFeedPage)),
      );
      resize(tester, const Size(1180, 820), duo: false);
      await settle(tester);
      expectOverlay(tester, const Size(1180, 820), safeTop: 47, duo: false);
      expect(
        tester.getRect(find.byType(Video)),
        tester.getRect(find.byType(WatchFeedPage)),
      );
      await close(tester);
    });

    testWidgets('安卓同尺寸同安全区：版面与控件树都不变', (WidgetTester tester) async {
      await pumpApp(tester, _innerLandscape, platform: TargetPlatform.android);
      await setFold(tester, HingeStatus.partiallyOpen);
      expectOverlay(tester, _innerLandscape, safeRight: _strip, duo: false);
      expect(tester.getRect(find.byType(Video)), Offset.zero & _innerLandscape);
      // mediacodec_embed 的 PlatformView 多包一层就黑屏：Video 到页面根
      // 的这条链必须和改动前一模一样。
      final List<Type> chain = <Type>[];
      tester.element(find.byType(Video)).visitAncestorElements((Element e) {
        if (e.widget is WatchFeedPage) {
          return false;
        }
        chain.add(e.widget.runtimeType);
        return true;
      });
      expect(chain, <Type>[Center, IgnorePointer, Positioned, Stack]);
      final Stack root = tester.widget(
        find
            .descendant(
              of: find.byType(WatchFeedPage),
              matching: find.byType(Stack),
            )
            .first,
      );
      expect(root.children.map((Widget w) => w.runtimeType).toList(), <Type>[
        Positioned,
        Positioned,
        Positioned,
        Positioned,
        StreamBuilder<bool>,
        Align,
      ]);
      for (final Positioned layer in root.children.whereType<Positioned>()) {
        expect(
          (layer.left, layer.top, layer.right, layer.bottom),
          (0.0, 0.0, 0.0, 0.0),
        );
        expect((layer.width, layer.height), (null, null));
      }
      await close(tester);
    });
  });

  testWidgets('折叠、展开、旋转都不重建播放器，停在原来那一页，焦点不丢', (WidgetTester tester) async {
    await pumpApp(tester, _outerPortrait);
    await setFold(tester, HingeStatus.closed, size: _outerPortrait);
    await tester.flingFrom(const Offset(200, 500), const Offset(0, -400), 1800);
    await settle(tester);
    final Drama drama = current(tester);
    final State<Video> video = tester.state(find.byType(Video));
    final FakePlatformPlayer player = playing();
    final int players = created.length;
    final int opened = opens();
    final FocusNode focus = Focus.of(tester.element(find.text('看全集')));
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);

    void same0(String step) {
      expect(tester.takeException(), isNull, reason: step);
      expect(tester.state(find.byType(Video)), same(video), reason: step);
      expect(created, hasLength(players), reason: step);
      expect(opens(), opened, reason: step);
      expect(player.state.playing, isTrue, reason: step);
      expect(player.disposed, isFalse, reason: step);
      expect(current(tester).id, drama.id, reason: step);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
        reason: step,
      );
      expect(focus.hasPrimaryFocus, isTrue, reason: step);
      expect(
        tester.getRect(find.byType(AppPillButton)).contains(focus.rect.center),
        isTrue,
        reason: step,
      );
    }

    for (final (String step, Size size, HingeStatus status)
        in <(String, Size, HingeStatus)>[
          ('展开', _innerLandscape, HingeStatus.fullyOpen),
          ('半折书本', _innerLandscape, HingeStatus.partiallyOpen),
          ('转成竖向', _innerPortrait, HingeStatus.fullyOpen),
          ('立放', _innerPortrait, HingeStatus.partiallyOpen),
          ('放平', _innerPortrait, HingeStatus.fullyOpen),
          ('合上', _outerLandscape, HingeStatus.closed),
          ('再展开', _innerLandscape, HingeStatus.fullyOpen),
        ]) {
      resize(tester, size);
      await setFold(tester, status, size: size);
      await settle(tester);
      same0(step);
    }
    await close(tester);
  });

  for (final (String name, Size size) in <(String, Size)>[
    ('内屏横向', _innerLandscape),
    ('立放', _innerPortrait),
  ]) {
    testWidgets('$name：键盘 / 遥控器的确定落在「看全集」', (WidgetTester tester) async {
      await pumpApp(tester, size);
      await setFold(tester, HingeStatus.partiallyOpen, size: size);
      Focus.of(tester.element(find.text('看全集'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await close(tester);
    });
  }

  group('大字号不溢出', () {
    for (final double scale in <double>[1.6, 2.0, 3.1]) {
      testWidgets('×$scale：分栏与立放都排得下，按钮始终完整', (WidgetTester tester) async {
        await pumpApp(tester, _innerLandscape, textScale: scale);
        for (final (Size size, HingeStatus status) in <(Size, HingeStatus)>[
          (_innerLandscape, HingeStatus.fullyOpen),
          (_innerLandscape, HingeStatus.partiallyOpen),
          (_innerPortrait, HingeStatus.partiallyOpen),
        ]) {
          resize(tester, size);
          await setFold(tester, status, size: size);
          await settle(tester);
          expect(tester.takeException(), isNull, reason: '$size $status');
          final bool tabletop = size == _innerPortrait;
          final Rect pane = tabletop
              ? Rect.fromLTRB(
                  0,
                  _creaseEnd,
                  669,
                  tester.getRect(find.byType(AppBottomNav)).top,
                )
              : const Rect.fromLTRB(_creaseEnd, 0, 951 - _strip, 669 - 34);
          for (final MapEntry<String, Rect> entry in chrome(tester).entries) {
            expect(
              pane.expandToInclude(entry.value),
              pane,
              reason: '$size $status ${entry.key} ${entry.value}',
            );
          }
          expect(find.text('看全集'), findsOneWidget);
          expect(find.text(current(tester).title), findsOneWidget);
        }
        await close(tester);
      });
    }
  });

  group('真实外壳（封面态）', () {
    Finder tab(String label) => find.descendant(
      of: find.byWidgetPredicate(
        (Widget w) => w is DuoTabBar || w is AppBottomNav,
      ),
      matching: find.byWidgetPredicate(
        (Widget w) => w is Semantics && w.properties.label == label,
      ),
    );

    Future<void> openFeed(WidgetTester tester, Size size) async {
      await pumpApp(tester, size, home: const AppShell());
      await tester.pumpAndSettle();
      await tester.tap(tab('看剧'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }

    final Finder poster = find.descendant(
      of: find.byType(WatchFeedPage),
      matching: find.byType(PosterArtwork),
    );

    testWidgets('内屏横向半折：封面在左半，信息在右半，标签栏仍在竖栏', (WidgetTester tester) async {
      await openFeed(tester, _innerLandscape);
      await setFold(tester, HingeStatus.partiallyOpen);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(poster.first),
        const Rect.fromLTRB(0, 0, _creaseStart, 669),
      );
      for (final MapEntry<String, Rect> entry in chrome(tester).entries) {
        expect(
          entry.value.left,
          greaterThanOrEqualTo(_creaseEnd),
          reason: entry.key,
        );
        expect(
          entry.value.right,
          lessThanOrEqualTo(951 - _strip),
          reason: entry.key,
        );
      }
      expect(
        tester.getRect(find.byType(DuoTabBar)).left,
        greaterThanOrEqualTo(951 - _strip),
      );
      await close(tester);
    });

    testWidgets('立放：封面在上半，信息在折痕与标签栏之间', (WidgetTester tester) async {
      await openFeed(tester, _innerPortrait);
      await setFold(tester, HingeStatus.partiallyOpen, size: _innerPortrait);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(poster.first),
        const Rect.fromLTRB(0, 0, 669, _creaseStart),
      );
      final double navTop = tester.getRect(find.byType(AppBottomNav)).top;
      for (final MapEntry<String, Rect> entry in chrome(tester).entries) {
        expect(
          entry.value.top,
          greaterThanOrEqualTo(_creaseEnd),
          reason: entry.key,
        );
        expect(
          entry.value.bottom,
          lessThanOrEqualTo(navTop),
          reason: entry.key,
        );
      }
      await close(tester);
    });

    for (final Size size in <Size>[_outerPortrait, _outerLandscape]) {
      testWidgets('$size：封面不进竖栏，深色底仍铺满全窗', (WidgetTester tester) async {
        await openFeed(tester, size);
        expect(
          tester.getRect(poster.first),
          Rect.fromLTRB(0, 0, size.width - _strip, size.height),
        );
        expect(tester.getRect(find.byType(WatchFeedPage)), Offset.zero & size);
        await close(tester);
      });
    }
  });

  test('分区几何', () {
    FeedStageLayout resolve(
      Size window, {
      bool duo = true,
      bool folded = false,
      DuoPose? pose = const DuoPose(onLeft: false, stripWidth: _strip),
    }) => FeedStageLayout.resolve(
      window: window,
      duo: duo,
      partiallyFolded: folded,
      pose: pose,
    );

    for (final bool folded in <bool>[false, true]) {
      final FeedStageLayout split = resolve(_innerLandscape, folded: folded);
      expect(split.split, isTrue);
      expect(split.paned, isTrue);
      expect(split.pictureLeft, 0);
      expect(split.pictureRight, 951 - _creaseStart);
      expect(split.pictureHeight, isNull);
      expect(split.infoLeft, _creaseEnd);
      expect(split.infoTop, 0);
    }
    // 反向横屏竖栏在左：画面让开它，信息仍在右半。
    final FeedStageLayout flipped = resolve(
      _innerLandscape,
      pose: const DuoPose(onLeft: true, stripWidth: _strip),
    );
    expect(flipped.pictureLeft, _strip);
    expect(flipped.infoLeft, _creaseEnd);

    final FeedStageLayout tabletop = resolve(
      _innerPortrait,
      folded: true,
      pose: null,
    );
    expect(tabletop.tabletop, isTrue);
    expect(tabletop.pictureHeight, _creaseStart);
    expect(tabletop.infoTop, _creaseEnd);
    expect(tabletop.infoLeft, 0);
    expect(tabletop.pictureRight, 0);

    expect(resolve(_innerPortrait, pose: null).paned, isFalse);
    for (final Size outer in <Size>[_outerPortrait, _outerLandscape]) {
      final FeedStageLayout single = resolve(outer, folded: true);
      expect(single.paned, isFalse);
      expect(single.pictureRight, _strip, reason: '画面让开状态区');
      expect(single.infoLeft, 0);
      expect(single.infoTop, 0);
    }
    final FeedStageLayout plain = resolve(
      const Size(1180, 820),
      duo: false,
      pose: null,
    );
    expect(plain.paned, isFalse);
    expect(plain.pictureLeft, 0);
    expect(plain.pictureRight, 0);
    expect(plain.pictureHeight, isNull);
  });
}
