import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/comment_section.dart';
import 'package:apexduanju/widgets/episode_comments_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpComments(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dataModeProvider.overrideWith(
          () => DataModeNotifier(initialMode: DataMode.mock),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

void _expectRightAligned(WidgetTester tester, List<String> labels) {
  final List<Rect> rects = labels
      .map((String label) => tester.getRect(find.text(label)))
      .toList();
  for (final Rect rect in rects.skip(1)) {
    expect(rect.right, closeTo(rects.first.right, 0.01));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('详情页嵌入剧评的点赞数字右边缘对齐', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1064, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await _pumpComments(
      tester,
      SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: CommentListSection.series(seriesId: 'series-1'),
          ),
        ),
      ),
    );

    _expectRightAligned(tester, <String>['1024', '432']);
  });

  testWidgets('播放页评论弹层的点赞数字右边缘对齐', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1064, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await _pumpComments(
      tester,
      const Center(
        child: SizedBox(
          width: 640,
          child: EpisodeCommentsSheet(
            seriesId: 'series-1',
            episodeId: 'ep-1',
            episodeNumber: 1,
            dramaTitle: '测试短剧',
          ),
        ),
      ),
    );

    _expectRightAligned(tester, <String>['615', '239']);
  });

  testWidgets('移动端详情与播放评论的点赞数字右边缘对齐', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await _pumpComments(
      tester,
      SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: CommentListSection.series(seriesId: 'series-1'),
      ),
    );
    _expectRightAligned(tester, <String>['1024', '432']);

    await _pumpComments(
      tester,
      const EpisodeCommentsSheet(
        seriesId: 'series-1',
        episodeId: 'ep-1',
        episodeNumber: 1,
        dramaTitle: '测试短剧',
      ),
    );
    _expectRightAligned(tester, <String>['615', '239']);
  });
}
