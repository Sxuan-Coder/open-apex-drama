import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/sdk_repositories.dart';
import 'package:apexduanju/models/comment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/episode_comments_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCommentClient implements OpenhongguoClient {
  int seriesCalls = 0;
  int episodeCalls = 0;
  int replyCalls = 0;

  @override
  Future<CommentPage> listSeriesComments(
    String seriesId, [
    CommentOptions options = const CommentOptions(),
  ]) async {
    seriesCalls++;
    return const CommentPage(
      items: <Comment>[
        Comment(
          id: 'c1',
          text: '整剧精彩',
          userName: '影迷甲',
          userAvatar: 'https://img.invalid/u.png',
          userBadge: '出品方',
          score: '10',
          scoreSuffix: '观看2小时后点评',
          createdAt: '2026-12-20T08:00:00Z',
          likes: 1200,
          replyCount: 5,
        ),
      ],
      total: 42,
      hasMore: true,
      cursor: 'next-cursor',
    );
  }

  @override
  Future<CommentPage> listEpisodeComments(
    String seriesId,
    String episodeId, [
    CommentOptions options = const CommentOptions(),
  ]) async {
    episodeCalls++;
    return const CommentPage(
      items: <Comment>[
        Comment(
          id: 'ec1',
          text: '这一集太好看了',
          userName: '观众乙',
          likes: 88,
          replyCount: 2,
        ),
      ],
      total: 99,
      hasMore: false,
    );
  }

  @override
  Future<CommentReplyPage> listCommentReplies(
    String seriesId,
    String commentId, [
    ReplyOptions options = const ReplyOptions(),
  ]) async {
    replyCalls++;
    return const CommentReplyPage(
      items: <CommentReply>[
        CommentReply(
          id: 'r1',
          text: '我也这么觉得',
          userName: '观众丙',
          replyToUser: '影迷甲',
          createdAt: '2026-12-20T09:00:00Z',
          likes: 6,
        ),
      ],
      total: 1,
      hasMore: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeService implements OpenhongguoService {
  _FakeService(this._client);

  final OpenhongguoClient _client;

  @override
  Future<OpenhongguoClient> client() async => _client;

  @override
  Future<void> resetDevice() async {}

  @override
  Future<void> release() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('评论格式化工具', () {
    test('formatCommentCount 格式化万级与零值', () {
      expect(formatCommentCount(0), '');
      expect(formatCommentCount(999), '999');
      expect(formatCommentCount(10000), '1万');
      expect(formatCommentCount(21403), '2.1万');
      expect(formatCommentCount(1250000), '125万');
    });

    test('formatCommentTime 显示相对时间与日期', () {
      final DateTime now = DateTime(2026, 12, 30, 12, 0);
      expect(formatCommentTime(null, now: now), '');
      expect(
        formatCommentTime(now.subtract(const Duration(seconds: 20)), now: now),
        '刚刚',
      );
      expect(
        formatCommentTime(now.subtract(const Duration(minutes: 15)), now: now),
        '15分钟前',
      );
      expect(
        formatCommentTime(now.subtract(const Duration(hours: 3)), now: now),
        '3小时前',
      );
      expect(
        formatCommentTime(now.subtract(const Duration(days: 2)), now: now),
        '2天前',
      );
      expect(formatCommentTime(DateTime(2026, 10, 5, 9, 0), now: now), '10-05');
      expect(
        formatCommentTime(DateTime(2025, 11, 1, 9, 0), now: now),
        '2025-11-01',
      );
    });
  });

  group('SdkCommentRepository', () {
    test('整剧剧评、单集评论与楼中楼回复正确映射', () async {
      final _FakeCommentClient fakeClient = _FakeCommentClient();
      final SdkCommentRepository repo = SdkCommentRepository(
        service: _FakeService(fakeClient),
      );

      final CommentPageData seriesPage = await repo.seriesComments('100');
      expect(fakeClient.seriesCalls, 1);
      expect(seriesPage.total, 42);
      expect(seriesPage.hasMore, isTrue);
      expect(seriesPage.cursor, 'next-cursor');
      expect(seriesPage.items.single.userBadge, '出品方');
      expect(seriesPage.items.single.score, '10');
      expect(seriesPage.items.single.createdAt?.year, 2026);

      final CommentPageData epPage = await repo.episodeComments('100', '200');
      expect(fakeClient.episodeCalls, 1);
      expect(epPage.items.single.text, '这一集太好看了');
      expect(epPage.hasMore, isFalse);

      final CommentReplyPageData replyPage =
          await repo.commentReplies('100', 'c1');
      expect(fakeClient.replyCalls, 1);
      expect(replyPage.items.single.replyToUser, '影迷甲');
      expect(replyPage.items.single.likes, 6);
    });
  });

  group('评论 UI 交互', () {
    testWidgets('详情页移动端切换剧评 Tab、展开楼中楼与加载下一页', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dataModeProvider.overrideWith(
              () => DataModeNotifier(initialMode: DataMode.mock),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: DramaDetailScreen(drama: mockDramas.first),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('剧评'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.textContaining('节奏明快不注水'), findsOneWidget);
      expect(find.text('出品方'), findsOneWidget);
      expect(find.text('10分'), findsNWidgets(2));

      await tester.tap(find.text('展开 2 条回复'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.textContaining('同感，这段情绪递进特别到位'), findsOneWidget);
      expect(find.textContaining('@橘子汽水'), findsOneWidget);

      await tester.ensureVisible(find.text('加载更多剧评'));
      await tester.tap(find.text('加载更多剧评'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.textContaining('熬夜一口气刷完'), findsOneWidget);
      expect(find.text('已显示全部剧评'), findsOneWidget);
    });

    testWidgets('播放页评论面板支持本集评论与整剧剧评切换', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dataModeProvider.overrideWith(
              () => DataModeNotifier(initialMode: DataMode.mock),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const Scaffold(
              body: EpisodeCommentsSheet(
                seriesId: 'series-1',
                episodeId: 'ep-1',
                episodeNumber: 1,
                dramaTitle: '测试短剧',
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.textContaining('这一集开场高能'), findsOneWidget);

      await tester.tap(find.text('整剧剧评'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(find.textContaining('节奏明快不注水'), findsOneWidget);
    });
  });
}
