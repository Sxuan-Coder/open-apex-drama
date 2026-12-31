// iPhone Duo 独立页面适配回归：设置类页面、搜索、剧集详情。
//
// 判据来自 Apple HIG：内容让开状态栏所在的竖栏，返回等操作移到竖栏顶部，
// 内屏横向用双栏；半折时两栏各占折痕一侧。
import 'dart:ui' show DisplayFeature;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foldable/foldable.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/app_state/tv_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/download_providers.dart';
import 'package:apexduanju/screens/about_screen.dart';
import 'package:apexduanju/screens/downloads_screen.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/screens/feedback_screen.dart';
import 'package:apexduanju/screens/membership_screen.dart';
import 'package:apexduanju/screens/placeholder_screen.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/screens/privacy_settings_screen.dart';
import 'package:apexduanju/screens/sdk_debug_screen.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/screens/storage_settings_screen.dart';
import 'package:apexduanju/screens/webdav_sync_screen.dart';
import 'package:apexduanju/services/download/download_store.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/app_pill_button.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/duo_layout.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';
import 'package:apexduanju/widgets/settings_group.dart';

const double _strip = 84;

/// 状态栏与灵动岛占用的高度，竖栏按钮必须在它下面。
const double _statusBottom = 170;

const Size _innerLandscape = Size(951, 669);
const FakeViewPadding _stripRight = FakeViewPadding(right: _strip, bottom: 34);
const FakeViewPadding _stripLeft = FakeViewPadding(left: _strip, bottom: 34);

typedef _Window = (String name, Size size, FakeViewPadding insets);

const List<_Window> _stripWindows = <_Window>[
  ('外屏竖向', Size(466, 678), _stripRight),
  ('外屏横向', Size(678, 466), _stripRight),
  ('内屏横向', _innerLandscape, _stripRight),
];

const List<_Window> _barWindows = <_Window>[
  ('内屏竖向', Size(669, 951), FakeViewPadding(top: 82, bottom: 34)),
  ('普通手机竖屏', Size(402, 874), FakeViewPadding(top: 59, bottom: 34)),
];

final List<(String, Widget)> _pages = <(String, Widget)>[
  ('设置', const SettingsScreen()),
  ('关于', const AboutScreen()),
  ('播放设置', const PlaybackSettingsScreen()),
  ('意见反馈', const FeedbackScreen(fallbackReason: '网络超时')),
  ('隐私设置', const PrivacySettingsScreen()),
  ('存储与缓存', const StorageSettingsScreen()),
  ('云同步', const WebDavSyncScreen()),
  ('我的下载', DownloadsScreen(onBrowse: () {})),
  ('会员', const MembershipScreen()),
  (
    '占位页',
    const PlaceholderScreen(
      title: '更多好剧',
      icon: Icons.movie_filter_outlined,
      message: '更多同类好剧正在整理中',
    ),
  ),
  ('SDK 调试', const SdkDebugScreen()),
  ('搜索', const SearchScreen()),
  ('详情', DramaDetailScreen(drama: mockHero)),
];

/// 半折：内屏正中一条 40pt 宽的折痕。区域数据比姿态晚到，故分有无两种。
FoldableData _halfFold({bool withRegion = true}) => FoldableData(
  capabilities: const FoldableCapabilities(
    supportLevel: FoldableSupportLevel.available,
    isFoldable: true,
    hingeApiPresent: true,
    regionApiPresent: true,
    angleUnitVerified: false,
    strategy: 'test',
  ),
  status: HingeStatus.partiallyOpen,
  angleDegrees: 95,
  regions: <ReservedRegion>[
    if (withRegion)
      const ReservedRegion(
        kind: ReservedRegionKind.division,
        bounds: Rect.fromLTWH(455.5, 0, 40, 669),
        isActive: true,
      ),
  ],
  displayFeatures: const <DisplayFeature>[],
);

/// 多季 + 上百集：选集面板标题行最挤的情形。
class _SeasonCatalog extends MockCatalogRepository {
  @override
  Future<SeriesDetailData> seriesDetail(String seriesId) async =>
      SeriesDetailData(
        drama: mockHero,
        isMultiSeason: true,
        seasons: <SeasonInfo>[
          for (int i = 1; i <= 6; i++)
            SeasonInfo(
              seriesId: i == 1 ? mockHero.id : '${mockHero.id}-s$i',
              title: '${mockHero.title} 第$i季',
              index: i,
              episodeCount: 100,
            ),
        ],
      );
}

class _LongPlayback extends MockPlaybackRepository {
  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async => <EpisodeInfo>[
    for (int i = 1; i <= 100; i++)
      EpisodeInfo(
        id: '$seriesId-$i',
        seriesId: seriesId,
        number: i,
        title: '第$i集',
        playable: true,
      ),
  ];
}

const DownloadSnapshot _downloads = DownloadSnapshot(
  dramas: <DownloadedDrama>[
    DownloadedDrama(
      id: 'd1',
      title: '重生八零：她靠空间养崽崽，离线缓存的一部很长很长的剧名',
      coverSeed: <int>[0xFF2B1E3A, 0xFF4B3560, 0xFF7A5C8F],
      episodes: <String, DownloadedEpisode>{
        'e1': DownloadedEpisode(episodeId: 'e1', sizeBytes: 1 << 24, number: 1),
      },
    ),
  ],
);

/// 从首页压栈进入 [page]，这样返回键有处可回。
Future<void> _open(
  WidgetTester tester,
  Widget page,
  Size size,
  FakeViewPadding insets, {
  FoldableData? fold,
  bool longSeries = false,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = insets
    ..viewPadding = insets;
  addTearDown(tester.view.reset);
  final Widget app = MaterialApp(
    theme: AppTheme.light,
    home: Builder(
      builder: (BuildContext context) => TextButton(
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => page)),
        child: const Text('打开'),
      ),
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(
          longSeries ? _SeasonCatalog() : MockCatalogRepository(),
        ),
        playbackRepositoryProvider.overrideWithValue(
          longSeries ? _LongPlayback() : MockPlaybackRepository(),
        ),
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        // 真实实现走异步文件 IO，在 fake async 里永远不返回。
        downloadStoreProvider.overrideWith((Ref ref) async => _downloads),
      ],
      child: fold == null ? app : DuoMediaQuery(data: fold, child: app),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pump();
  // mock 仓库带人为延迟。
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

/// 落进左右安全区的内容。竖栏自己的按钮、横向滚动条里被裁切的条目不算。
List<String> _outsideSafeArea(
  WidgetTester tester,
  Size window,
  FakeViewPadding insets,
) {
  final List<String> hits = <String>[];
  for (final Element element in find.byWidgetPredicate(
    (Widget w) =>
        w is Text ||
        w is Icon ||
        w is Switch ||
        w is TextField ||
        w is SettingsGroup ||
        w is PosterArtwork,
  ).evaluate()) {
    if (element.findAncestorWidgetOfExactType<DuoStrip>() != null) {
      continue;
    }
    final ScrollableState? scrollable = Scrollable.maybeOf(element);
    if (scrollable != null && scrollable.position.axis == Axis.horizontal) {
      continue;
    }
    final RenderBox box = element.renderObject! as RenderBox;
    final Rect rect = box.localToGlobal(Offset.zero) & box.size;
    if (rect.top < window.height &&
        rect.bottom > 0 &&
        (rect.left < insets.left - 0.5 ||
            rect.right > window.width - insets.right + 0.5)) {
      hits.add('${element.widget} → $rect');
    }
  }
  return hits;
}

/// [finder] 恰好一个，且落在状态区下方的竖栏里。
Rect _expectInStrip(WidgetTester tester, Finder finder, Size size) {
  expect(finder, findsOneWidget);
  final Rect rect = tester.getRect(finder);
  expect(rect.left, greaterThanOrEqualTo(size.width - _strip));
  expect(rect.right, lessThanOrEqualTo(size.width));
  expect(rect.top, greaterThanOrEqualTo(_statusBottom));
  expect(rect.bottom, lessThanOrEqualTo(size.height));
  return rect;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  for (final (String page, Widget widget) in _pages) {
    for (final (String name, Size size, FakeViewPadding insets)
        in _stripWindows) {
      testWidgets('$name：$page 内容让开竖栏，返回键在竖栏里且可用', (tester) async {
        await _open(tester, widget, size, insets);
        expect(tester.takeException(), isNull);
        expect(_outsideSafeArea(tester, size, insets), isEmpty);
        _expectInStrip(tester, find.byTooltip('返回'), size);
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        expect(find.text('打开'), findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      });
    }
    for (final (String name, Size size, FakeViewPadding insets)
        in _barWindows) {
      testWidgets('$name：$page 保持横向标题栏', (tester) async {
        await _open(tester, widget, size, insets);
        expect(tester.takeException(), isNull);
        expect(_outsideSafeArea(tester, size, insets), isEmpty);
        expect(find.byTooltip('返回'), findsOneWidget);
        final Rect back = tester.getRect(find.byTooltip('返回'));
        expect(back.left - insets.left, lessThan(60));
        expect(back.top - insets.top, lessThan(20));
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        expect(find.text('打开'), findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  group('单列阅读页', () {
    for (final (String page, Widget widget, String full) in <(
      String,
      Widget,
      String,
    )>[
      ('关于', const AboutScreen(), '去 GitHub 点个 Star，支持持续更新'),
      ('会员', const MembershipScreen(), '立即开通'),
    ]) {
      testWidgets('内屏横向：$page 限宽 720 并在内容区居中', (tester) async {
        await _open(tester, widget, _innerLandscape, _stripRight);
        await tester.scrollUntilVisible(
          find.text(full),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final Rect button = tester.getRect(
          find.ancestor(
            of: find.text(full),
            matching: find.byType(AppPillButton),
          ),
        );
        expect(button.width, 720);
        expect(button.left, (951 - _strip - 720) / 2);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    for (final (String page, Widget widget) in <(String, Widget)>[
      ('意见反馈', const FeedbackScreen()),
      ('隐私设置', const PrivacySettingsScreen()),
    ]) {
      testWidgets('内屏横向：$page 限宽 720 并在内容区居中', (tester) async {
        await _open(tester, widget, _innerLandscape, _stripRight);
        final Rect group = tester.getRect(find.byType(SettingsGroup).first);
        expect(group.width, 720);
        expect(group.left, (951 - _strip - 720) / 2);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });

  group('设置', () {
    Finder category(String label) => find
        .ancestor(of: find.text(label), matching: find.byType(InkWell))
        .first;

    testWidgets('内屏横向：双栏比例合适', (tester) async {
      await _open(tester, const SettingsScreen(), _innerLandscape, _stripRight);
      final Rect left = tester.getRect(category('外观与通用'));
      final Rect right = tester.getRect(find.byType(SettingsGroup));
      expect(left.width / right.width, inInclusiveRange(0.3, 0.5));
      expect(right.left, greaterThan(left.right));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('内屏横向各分类与外屏功能一致', (tester) async {
      await _open(tester, const SettingsScreen(), _innerLandscape, _stripRight);
      // iOS 触屏没有遥控场景，单列布局也不展示这一项。
      expect(find.text('电视遥控模式'), findsNothing);
      for (final (String tab, List<String> items) in <(String, List<String>)>[
        ('外观与通用', <String>['外观模式', '消息通知']),
        ('播放与同步', <String>['播放设置', '投屏到电视（实验性）', 'WebDAV 云同步']),
        ('隐私与存储', <String>['隐私设置', '存储与缓存', '导出诊断日志']),
        ('关于与更新', <String>['关于我们']),
      ]) {
        await tester.tap(category(tab));
        await tester.pumpAndSettle();
        for (final String item in items) {
          expect(find.text(item), findsOneWidget, reason: '$tab/$item');
        }
        expect(tester.takeException(), isNull, reason: tab);
        expect(
          _outsideSafeArea(tester, _innerLandscape, _stripRight),
          isEmpty,
          reason: tab,
        );
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('半折：两栏各占折痕一侧', (tester) async {
      await _open(
        tester,
        const SettingsScreen(),
        _innerLandscape,
        _stripRight,
        fold: _halfFold(),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(category('外观与通用')).right,
        lessThanOrEqualTo(455.5),
      );
      expect(
        tester.getRect(find.byType(SettingsGroup)).left,
        greaterThanOrEqualTo(495.5),
      );
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('播放设置选项面板', () {
    testWidgets('内屏横向：面板让开竖栏', (tester) async {
      await _open(
        tester,
        const PlaybackSettingsScreen(),
        _innerLandscape,
        _stripRight,
      );
      await tester.tap(find.text('默认倍速'));
      await tester.pumpAndSettle();
      final Rect sheet = tester.getRect(find.byType(BottomSheet));
      expect(sheet.right, lessThanOrEqualTo(951 - _strip));
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('搜索', () {
    for (final (String name, Size size, FakeViewPadding insets)
        in <_Window>[..._stripWindows, ..._barWindows]) {
      testWidgets('$name：结果海报保持 3:4', (tester) async {
        await _open(tester, const SearchScreen(), size, insets);
        await tester.enterText(find.byType(TextField), '的');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        final Finder posters = find.descendant(
          of: find.byType(DramaCard),
          matching: find.byType(PosterArtwork),
        );
        expect(posters, findsWidgets);
        for (final Element e in posters.evaluate()) {
          expect(
            e.size!.width / e.size!.height,
            inInclusiveRange(0.64, 0.82),
            reason: '海报实际 ${e.size}',
          );
        }
        expect(_outsideSafeArea(tester, size, insets), isEmpty);
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('电视键盘布局在竖栏姿态下也只有一个返回键', (tester) async {
      tvControlModeNotifier.value = true;
      addTearDown(() => tvControlModeNotifier.value = false);
      await _open(tester, const SearchScreen(), _innerLandscape, _stripRight);
      _expectInStrip(tester, find.byTooltip('返回'), _innerLandscape);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('详情', () {
    final Widget page = DramaDetailScreen(drama: mockHero);
    // 左栏的播放按钮与右栏的集号，用来量两栏的实际边界。
    Finder playPill() => find.textContaining('播放 · 第');
    Finder leftColumn() => find.byKey(const Key('detail-info-column'));
    Finder rightColumn() => find.byKey(const Key('detail-episode-column'));

    for (final (String name, Size size, FakeViewPadding insets)
        in _stripWindows) {
      testWidgets('$name：操作在竖栏里各一次，顺序为返回、收藏、分享', (tester) async {
        await _open(tester, page, size, insets);
        final Rect back = _expectInStrip(tester, find.byTooltip('返回'), size);
        final Rect fav = _expectInStrip(tester, find.byTooltip('收藏'), size);
        final Rect share = _expectInStrip(tester, find.byTooltip('分享'), size);
        expect(fav.top, greaterThanOrEqualTo(back.bottom));
        expect(share.top, greaterThanOrEqualTo(fav.bottom));

        await tester.tap(find.byTooltip('收藏'));
        await tester.pumpAndSettle();
        _expectInStrip(tester, find.byTooltip('取消收藏'), size);
        expect(find.byTooltip('收藏'), findsNothing);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('竖栏在左侧时内容与操作一并换边', (tester) async {
      await _open(tester, page, _innerLandscape, _stripLeft);
      expect(_outsideSafeArea(tester, _innerLandscape, _stripLeft), isEmpty);
      for (final String tip in <String>['返回', '收藏', '分享']) {
        expect(tester.getRect(find.byTooltip(tip)).right, lessThanOrEqualTo(84));
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('内屏横向：两栏均衡', (tester) async {
      await _open(tester, page, _innerLandscape, _stripRight);
      expect(playPill(), findsOneWidget);
      final Rect left = tester.getRect(leftColumn());
      final Rect right = tester.getRect(rightColumn());
      expect(left.width / right.width, inInclusiveRange(0.7, 0.9));
      expect(right.right, lessThanOrEqualTo(951 - _strip));
      debugDefaultTargetPlatformOverride = null;
    });

    for (final bool withRegion in <bool>[true, false]) {
      testWidgets('半折（${withRegion ? '有' : '无'}区域数据）：两栏各占折痕一侧', (
        tester,
      ) async {
        await _open(
          tester,
          page,
          _innerLandscape,
          _stripRight,
          fold: _halfFold(withRegion: withRegion),
          longSeries: true,
        );
        expect(tester.takeException(), isNull);
        expect(find.textContaining('点击季名可切换不同季'), findsOneWidget);
        expect(tester.getRect(leftColumn()).right, 455.5);
        expect(tester.getRect(rightColumn()).left, 495.5);
        expect(
          _outsideSafeArea(tester, _innerLandscape, _stripRight),
          isEmpty,
        );
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('竖栏在左侧时半折仍对准折痕', (tester) async {
      await _open(
        tester,
        page,
        _innerLandscape,
        _stripLeft,
        fold: _halfFold(),
      );
      expect(tester.getRect(leftColumn()).right, 455.5);
      expect(tester.getRect(rightColumn()).left, 495.5);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('多季长剧在各窗口不溢出', (tester) async {
      for (final (String name, Size size, FakeViewPadding insets)
          in <_Window>[..._stripWindows, ..._barWindows]) {
        await _open(tester, page, size, insets, longSeries: true);
        expect(tester.takeException(), isNull, reason: name);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('宽窗（≥1100）左栏仍为 396', (tester) async {
      await _open(tester, page, const Size(1100, 800), FakeViewPadding.zero);
      expect(tester.getSize(leftColumn()).width, 396);
      expect(
        tester.getRect(rightColumn()).left - tester.getRect(leftColumn()).right,
        28,
      );
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
