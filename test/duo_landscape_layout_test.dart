// iPhone Duo 横屏适配回归。
//
// 内屏横向 951x669 早先越过 720 断点走桌面侧边栏，右侧另有 84pt 状态栏
// 安全区。各页按整窗宽度排版，没扣侧边栏与安全区：海报被压成窄条、设置项开关
// 落进状态栏底下。既有的 iphone_duo_layout_test 只查溢出，抓不到这两类问题。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/orientation_policy.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/download_providers.dart';
import 'package:apexduanju/screens/about_screen.dart';
import 'package:apexduanju/screens/app_shell.dart';
import 'package:apexduanju/screens/downloads_screen.dart';
import 'package:apexduanju/screens/feedback_screen.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/screens/privacy_settings_screen.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/screens/storage_settings_screen.dart';
import 'package:apexduanju/screens/webdav_sync_screen.dart';
import 'package:apexduanju/services/download/download_store.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/widgets/app_bottom_nav.dart';
import 'package:apexduanju/widgets/app_side_nav.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/duo_tab_bar.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';

import 'support/fake_platform_player.dart';

const Size _innerLandscape = Size(951, 669);
const Size _innerPortrait = Size(669, 951);
const Size _outerLandscape = Size(678, 466);
const double _statusStrip = 84;

void _useDuo(WidgetTester tester, Size logical) {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  addTearDown(tester.view.reset);
  _resize(tester, logical);
}

void _resize(WidgetTester tester, Size logical) {
  // 内屏竖向状态栏在顶部，其余姿态在右侧。
  final FakeViewPadding insets = logical == _innerPortrait
      ? const FakeViewPadding(top: 82 * 3, bottom: 34 * 3)
      : const FakeViewPadding(right: _statusStrip * 3, bottom: 34 * 3);
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = logical * 3;
  tester.view.padding = insets;
  tester.view.viewPadding = insets;
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
        playbackRepositoryProvider.overrideWithValue(MockPlaybackRepository()),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        // 真实的下载仓库要做文件 IO，在测试的假时钟里永远等不到结果。
        downloadStoreProvider.overrideWith(
          (Ref ref) async => const DownloadSnapshot(dramas: []),
        ),
      ],
      child: MaterialApp(theme: AppTheme.light, home: home),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

/// 当前布局的导航里 [label] 对应的条目；只有图标时没有文字，按图标找。
Finder _navEntry(String label) {
  final Finder bar = find.byWidgetPredicate(
    (Widget w) => w is DuoTabBar || w is AppBottomNav,
  );
  return find.descendant(
    of: bar,
    matching: find.byWidgetPredicate(
      (Widget w) => w is Semantics && w.properties.label == label,
    ),
  );
}

/// 落进右侧状态栏区域的文字。横向滚动条里的内容由视口裁切，不算；
/// 竖排标签栏本来就该在这里，铺满全窗的海报占位图里的装饰大字属于画面，
/// 都不算。
List<String> _textUnderStrip(WidgetTester tester, Size window) {
  final double limit = window.width - _statusStrip + 0.5;
  final List<String> hits = <String>[];
  for (final Element element in find.byType(Text).evaluate()) {
    if (element.findAncestorWidgetOfExactType<DuoTabBar>() != null ||
        element.findAncestorWidgetOfExactType<PosterArtwork>() != null) {
      continue;
    }
    final ScrollableState? scrollable = Scrollable.maybeOf(element);
    if (scrollable != null && scrollable.position.axis == Axis.horizontal) {
      continue;
    }
    final Rect rect = tester.getRect(find.byWidget(element.widget).first);
    if (rect.top < window.height && rect.bottom > 0 && rect.right > limit) {
      hits.add('${(element.widget as Text).data} → ${rect.right}');
    }
  }
  return hits;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  testWidgets('内屏横向：不出现桌面侧边栏，用竖排标签栏', (WidgetTester tester) async {
    _useDuo(tester, _innerLandscape);
    await _pump(tester, const AppShell());
    expect(find.byType(AppSideNav), findsNothing);
    expect(find.byType(AppBottomNav), findsNothing);
    expect(find.byType(DuoTabBar), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final (String name, Size size) in <(String, Size)>[
    ('内屏横向', _innerLandscape),
    ('外屏横向', _outerLandscape),
    ('内屏竖向', _innerPortrait),
  ]) {
    for (final String tab in <String>['首页', '分类']) {
      testWidgets('$name：$tab 海报保持 3:4', (WidgetTester tester) async {
        _useDuo(tester, size);
        await _pump(tester, const AppShell());
        await tester.tap(_navEntry(tab));
        await tester.pumpAndSettle();
        // 首屏可能只露出轮播，往下滚到网格。
        await tester.drag(
          find.byType(CustomScrollView).hitTestable().first,
          const Offset(0, -500),
        );
        await tester.pumpAndSettle();
        final Finder posters = find.descendant(
          of: find.byType(DramaCard).hitTestable(),
          matching: find.byType(PosterArtwork),
        );
        expect(posters, findsWidgets);
        for (final Element e in posters.evaluate()) {
          final Size poster = e.size!;
          expect(
            poster.width / poster.height,
            inInclusiveRange(0.64, 0.82),
            reason: '海报实际 $poster',
          );
        }
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  for (final (String name, Size size) in <(String, Size)>[
    ('内屏横向', _innerLandscape),
    ('外屏横向', _outerLandscape),
  ]) {
    testWidgets('$name：首页轮播不占满首屏', (WidgetTester tester) async {
      _useDuo(tester, size);
      await _pump(tester, const AppShell());
      // 看剧页也有 PageView，限定在首页里找，免得量错对象。
      final Finder carousel = find.descendant(
        of: find.byType(HomeScreen),
        matching: find.byType(PageView),
      );
      expect(carousel, findsOneWidget);
      expect(
        tester.getSize(carousel).height,
        lessThanOrEqualTo(size.height * 0.56),
      );
      debugDefaultTargetPlatformOverride = null;
    });

    for (final String tab in <String>[
      '首页',
      '分类',
      '看剧',
      '榜单',
      '最近更新',
      '追剧',
      '我的',
    ]) {
      testWidgets('$name：$tab 页文字不压状态栏', (WidgetTester tester) async {
        _useDuo(tester, size);
        await _pump(tester, const AppShell());
        final Finder entry = _navEntry(tab);
        if (tab == '榜单' || tab == '最近更新') {
          // 手机导航没有这两项（各姿态一致），从首页入口 push 进入，
          // 该路径由 duo_shell_test 覆盖。
          expect(entry, findsNothing);
          debugDefaultTargetPlatformOverride = null;
          return;
        }
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(_textUnderStrip(tester, size), isEmpty);
        // 看剧页的诊断日志带落盘防抖，走完再收尾，否则报 pending timer。
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    for (final (String page, Widget widget) in <(String, Widget)>[
      ('设置', const SettingsScreen()),
      ('关于', const AboutScreen()),
      ('播放设置', const PlaybackSettingsScreen()),
      ('意见反馈', const FeedbackScreen()),
      ('隐私设置', const PrivacySettingsScreen()),
      ('存储与缓存', const StorageSettingsScreen()),
      ('云同步', const WebDavSyncScreen()),
      ('我的下载', DownloadsScreen(onBrowse: () {})),
    ]) {
      testWidgets('$name：$page 文字不压状态栏', (WidgetTester tester) async {
        _useDuo(tester, size);
        await _pump(tester, widget);
        expect(_textUnderStrip(tester, size), isEmpty);
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  // 内屏短边 669pt，按尺寸是平板；但播放页把 Duo 两块屏都算手机、读的
  // 是手机档，设置页要改同一份。
  testWidgets('内屏横向：播放设置的「控制栏自动隐藏」是手机档', (WidgetTester tester) async {
    mobileControlsHideSecondsNotifier.value = 2;
    desktopControlsHideSecondsNotifier.value = 3;
    addTearDown(() {
      mobileControlsHideSecondsNotifier.value =
          kDefaultMobileControlsHideSeconds;
      desktopControlsHideSecondsNotifier.value =
          kDefaultDesktopControlsHideSeconds;
    });
    _useDuo(tester, _innerLandscape);
    await _pump(tester, const PlaybackSettingsScreen());
    expect(find.text('控制栏自动隐藏'), findsOneWidget);
    expect(find.text(controlsHideLabel(2)), findsOneWidget);
    expect(find.text(controlsHideLabel(3)), findsNothing);

    await tester.tap(find.text('控制栏自动隐藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(controlsHideLabel(1)));
    await tester.pumpAndSettle();
    expect(mobileControlsHideSecondsNotifier.value, 1);
    expect(desktopControlsHideSecondsNotifier.value, 3);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  group('播放页', () {
    late List<List<Object?>> orientationCalls;

    setUp(() {
      orientationCalls = <List<Object?>>[];
      orientationPolicy.debugReset();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (
            MethodCall call,
          ) async {
            if (call.method == 'SystemChrome.setPreferredOrientations') {
              orientationCalls.add(call.arguments as List<Object?>);
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
    });

    Future<void> pumpPlayer(WidgetTester tester) async {
      await _pump(
        tester,
        PlayerScreen(
          drama: mockHero,
          environment: PlayerEnvironment(
            platformPlayerFactory: FakePlatformPlayer.new,
          ),
        ),
      );
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      debugDefaultTargetPlatformOverride = null;
    }

    testWidgets('内屏横向：操作栏压在画面右端、信息面板左边，上下居中', (WidgetTester tester) async {
      _useDuo(tester, _innerLandscape);
      await pumpPlayer(tester);
      // 信息面板占窗口的 37%（352pt）、盖住竖栏；操作栏压在画面上，不在
      // 竖栏里，也就不必给状态区让位。
      const double panel = 352;
      final Rect share = tester.getRect(find.text('分享').first);
      expect(share.left, greaterThanOrEqualTo(951 - panel - _statusStrip));
      expect(share.right, lessThanOrEqualTo(951 - panel));
      final Rect danmaku = tester.getRect(find.text('弹幕开').first);
      expect(
        (danmaku.top + share.bottom) / 2,
        closeTo(669 / 2, 16),
        reason: '操作栏整体在画面正中上下',
      );
      await close(tester);
    });

    testWidgets('外屏横向：右侧操作栏在竖栏内、状态区下方', (WidgetTester tester) async {
      _useDuo(tester, _outerLandscape);
      await pumpPlayer(tester);
      // 高度只剩约 272pt，收成纯图标，文字退为 tooltip；放得下四格，
      // 末尾一格是「更多」（评论、分享在里面）。
      expect(find.byTooltip('分享'), findsNothing);
      for (final String tip in <String>['弹幕开', '收藏', '更多']) {
        final Rect r = tester.getRect(find.byTooltip(tip));
        expect(r.left, greaterThanOrEqualTo(678 - _statusStrip), reason: tip);
        expect(r.right, lessThanOrEqualTo(678), reason: tip);
        expect(r.top, greaterThanOrEqualTo(170), reason: tip);
        expect(r.bottom, lessThanOrEqualTo(466), reason: tip);
      }
      await close(tester);
    });

    testWidgets('内屏横向：未全屏时按钮显示「全屏」', (WidgetTester tester) async {
      _useDuo(tester, _innerLandscape);
      await pumpPlayer(tester);
      expect(find.byTooltip('全屏'), findsWidgets);
      expect(find.byTooltip('退出全屏'), findsNothing);
      await close(tester);
    });

    testWidgets('内屏进出全屏不锁方向', (WidgetTester tester) async {
      _useDuo(tester, _innerLandscape);
      await pumpPlayer(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        orientationCalls.where((List<Object?> c) => c.isNotEmpty),
        isEmpty,
        reason: '内屏不遵守方向锁，锁了只会让系统缩放应用',
      );
      await close(tester);
    });

    testWidgets('方向锁策略挂在折痕桥接之下，读得到铰链状态', (WidgetTester tester) async {
      _useDuo(tester, _outerLandscape);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
            playbackRepositoryProvider.overrideWithValue(
              MockPlaybackRepository(),
            ),
            rankRepositoryProvider.overrideWithValue(MockRankRepository()),
          ],
          child: const ApexApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.descendant(
          of: find.byType(FoldableScope),
          matching: find.byType(OrientationPolicyScope),
        ),
        findsOneWidget,
      );
      await close(tester);
    });

    testWidgets('外屏锁了方向后展开内屏，锁定被放开', (WidgetTester tester) async {
      _useDuo(tester, _outerLandscape);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
            playbackRepositoryProvider.overrideWithValue(
              MockPlaybackRepository(),
            ),
            rankRepositoryProvider.overrideWithValue(MockRankRepository()),
          ],
          child: const ApexApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      final NavigatorState navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerScreen(
            drama: mockHero,
            environment: PlayerEnvironment(
              platformPlayerFactory: FakePlatformPlayer.new,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump(const Duration(milliseconds: 500));
      expect(orientationCalls.last, isNotEmpty, reason: '外屏全屏照旧锁横屏');
      _resize(tester, _innerLandscape);
      await tester.pump(const Duration(milliseconds: 500));
      expect(orientationCalls.last, isEmpty);
      await close(tester);
    });
  });
}
