import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/remote/openhongguo_service.dart';
import '../data/repository/repositories.dart';
import '../models/comment.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../theme/detail_palette.dart';
import 'app_pill_button.dart';

/// 评论区语义配色：支持详情页随全局明暗切换，以及播放页始终深色沉浸态。
@immutable
class CommentPalette {
  const CommentPalette({
    required this.surface,
    required this.surfaceMuted,
    required this.hairline,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentText,
    required this.accentSoft,
    required this.goldText,
    required this.goldSoft,
  });

  factory CommentPalette.fromDetail(BuildContext context) {
    final DetailPalette detail = DetailPalette.of(context);
    final AppColors colors = context.colors;
    return CommentPalette(
      surface: detail.surface,
      surfaceMuted: detail.surfaceMuted,
      hairline: detail.hairline,
      textPrimary: detail.textPrimary,
      textSecondary: detail.textSecondary,
      textTertiary: detail.textTertiary,
      accent: detail.accent,
      accentText: detail.accentText,
      accentSoft: detail.accentSoft,
      goldText: colors.goldText,
      goldSoft: colors.goldSoft,
    );
  }

  factory CommentPalette.immersive() {
    return CommentPalette(
      surface: AppTokens.immersiveSurface,
      surfaceMuted: AppTokens.immersiveSurfaceRaised,
      hairline: AppTokens.immersiveHairline,
      textPrimary: Colors.white,
      textSecondary: Colors.white.withValues(alpha: 0.74),
      textTertiary: Colors.white.withValues(alpha: 0.48),
      accent: AppTokens.immersiveAccent,
      accentText: AppTokens.immersiveAccentBright,
      accentSoft: AppColors.dark.accentSoft,
      goldText: AppColors.dark.goldText,
      goldSoft: AppColors.dark.goldSoft,
    );
  }

  final Color surface;
  final Color surfaceMuted;
  final Color hairline;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color accent;
  final Color accentText;
  final Color accentSoft;
  final Color goldText;
  final Color goldSoft;
}

/// 评论列表类型：整剧剧评或单集评论。
enum CommentFeedKind { series, episode }

/// 可复用的评论阅读区：支持整剧剧评与单集评论、分页加载、长评折叠与楼中楼回复展开。
class CommentListSection extends ConsumerStatefulWidget {
  const CommentListSection.series({
    super.key,
    required this.seriesId,
    this.shrinkWrap = true,
    this.immersive = false,
    this.showCountHeader = true,
    this.emptyTitle = '暂无剧评',
    this.emptyMessage = '这部剧暂时还没有观众点评',
    this.padding = EdgeInsets.zero,
  }) : kind = CommentFeedKind.series,
       episodeId = '';

  const CommentListSection.episode({
    super.key,
    required this.seriesId,
    required this.episodeId,
    this.shrinkWrap = false,
    this.immersive = true,
    this.showCountHeader = true,
    this.emptyTitle = '本集暂无评论',
    this.emptyMessage = '暂时还没有观众在本集留言',
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 20),
  }) : kind = CommentFeedKind.episode;

  final CommentFeedKind kind;
  final String seriesId;
  final String episodeId;

  /// 为 true 时作为非独立滚动区块嵌入外层 ScrollView（详情页）；
  /// 为 false 时自带可滚动列表与触底自动加载（播放页弹层）。
  final bool shrinkWrap;

  /// 为 true 时使用深色沉浸配色（播放页）；否则跟随详情页明暗主题。
  final bool immersive;
  final bool showCountHeader;
  final String emptyTitle;
  final String emptyMessage;
  final EdgeInsetsGeometry padding;

  @override
  ConsumerState<CommentListSection> createState() => _CommentListSectionState();
}

class _CommentListSectionState extends ConsumerState<CommentListSection> {
  final List<CommentItem> _items = <CommentItem>[];
  final Set<String> _seenIds = <String>{};
  int _total = 0;
  String _cursor = '';
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _errorMessage;
  String? _loadMoreError;
  int _requestToken = 0;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  @override
  void didUpdateWidget(covariant CommentListSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind ||
        oldWidget.seriesId != widget.seriesId ||
        oldWidget.episodeId != widget.episodeId) {
      _loadInitial();
    }
  }

  Future<CommentPageData> _fetchPage(String cursor) {
    final CommentRepository repo = ref.read(commentRepositoryProvider);
    switch (widget.kind) {
      case CommentFeedKind.series:
        return repo.seriesComments(widget.seriesId, cursor: cursor);
      case CommentFeedKind.episode:
        return repo.episodeComments(
          widget.seriesId,
          widget.episodeId,
          cursor: cursor,
        );
    }
  }

  Future<void> _loadInitial() async {
    final int token = ++_requestToken;
    setState(() {
      _items.clear();
      _seenIds.clear();
      _total = 0;
      _cursor = '';
      _hasMore = false;
      _loading = true;
      _loadingMore = false;
      _errorMessage = null;
      _loadMoreError = null;
    });
    if (widget.seriesId.isEmpty ||
        (widget.kind == CommentFeedKind.episode && widget.episodeId.isEmpty)) {
      setState(() => _loading = false);
      return;
    }
    try {
      final CommentPageData page = await _fetchPage('');
      if (!mounted || token != _requestToken) {
        return;
      }
      setState(() {
        for (final CommentItem item in page.items) {
          if (item.id.isEmpty || _seenIds.add(item.id)) {
            _items.add(item);
          }
        }
        _total = page.total;
        _cursor = page.cursor;
        _hasMore = page.hasMore && page.cursor.isNotEmpty;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || token != _requestToken) {
        return;
      }
      setState(() {
        _loading = false;
        _errorMessage = error is ApiException
            ? error.userMessage
            : '评论加载失败，请稍后重试';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _cursor.isEmpty) {
      return;
    }
    final int token = _requestToken;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final CommentPageData page = await _fetchPage(_cursor);
      if (!mounted || token != _requestToken) {
        return;
      }
      setState(() {
        int added = 0;
        for (final CommentItem item in page.items) {
          if (item.id.isEmpty || _seenIds.add(item.id)) {
            _items.add(item);
            added++;
          }
        }
        if (page.total > _total) {
          _total = page.total;
        }
        final bool cursorAdvanced =
            page.cursor.isNotEmpty && page.cursor != _cursor;
        _cursor = cursorAdvanced ? page.cursor : '';
        _hasMore = page.hasMore && cursorAdvanced && added > 0;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || token != _requestToken) {
        return;
      }
      setState(() {
        _loadingMore = false;
        _loadMoreError = error is ApiException
            ? error.userMessage
            : '加载更多失败，请重试';
      });
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (!widget.shrinkWrap &&
        notification.metrics.extentAfter < 280 &&
        _hasMore &&
        !_loadingMore &&
        _loadMoreError == null) {
      _loadMore();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final CommentPalette palette = widget.immersive
        ? CommentPalette.immersive()
        : CommentPalette.fromDetail(context);

    if (_loading) {
      return Padding(
        padding: widget.padding,
        child: _CommentSkeletonList(palette: palette),
      );
    }

    if (_errorMessage != null) {
      return Padding(
        padding: widget.padding,
        child: _CommentStatusCard(
          palette: palette,
          icon: Icons.wifi_off_rounded,
          title: '评论暂时没拉出来',
          message: _errorMessage!,
          actionLabel: '重试',
          onAction: _loadInitial,
        ),
      );
    }

    if (_items.isEmpty) {
      return Padding(
        padding: widget.padding,
        child: _CommentStatusCard(
          palette: palette,
          icon: Icons.chat_bubble_outline_rounded,
          title: widget.emptyTitle,
          message: widget.emptyMessage,
        ),
      );
    }

    final int displayTotal = _total > _items.length ? _total : _items.length;
    final String countText = widget.kind == CommentFeedKind.series
        ? '共 ${formatCommentCount(displayTotal)} 条剧评'
        : '共 ${formatCommentCount(displayTotal)} 条评论';

    if (widget.shrinkWrap) {
      return Padding(
        padding: widget.padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (widget.showCountHeader) ...<Widget>[
              Text(
                countText,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: palette.textTertiary,
                ),
              ),
              const SizedBox(height: 12),
            ],
            for (int i = 0; i < _items.length; i++) ...<Widget>[
              _CommentTile(
                key: ValueKey<String>(_items[i].id.isEmpty ? 'c-$i' : _items[i].id),
                seriesId: widget.seriesId,
                item: _items[i],
                palette: palette,
              ),
              if (i != _items.length - 1)
                Divider(height: 24, thickness: 0.8, color: palette.hairline),
            ],
            const SizedBox(height: 16),
            _buildFooter(context, palette),
          ],
        ),
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: ListView.separated(
        padding: widget.padding,
        itemCount: _items.length + (widget.showCountHeader ? 2 : 1),
        separatorBuilder: (BuildContext _, int index) {
          if (widget.showCountHeader && index == 0) {
            return const SizedBox(height: 12);
          }
          final int lastItemIndex = widget.showCountHeader
              ? _items.length
              : _items.length - 1;
          if (index >= lastItemIndex) {
            return const SizedBox(height: 16);
          }
          return Divider(height: 24, thickness: 0.8, color: palette.hairline);
        },
        itemBuilder: (BuildContext context, int index) {
          if (widget.showCountHeader && index == 0) {
            return Text(
              countText,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: palette.textTertiary,
              ),
            );
          }
          final int itemIndex = widget.showCountHeader ? index - 1 : index;
          if (itemIndex >= _items.length) {
            return _buildFooter(context, palette);
          }
          final CommentItem item = _items[itemIndex];
          return _CommentTile(
            key: ValueKey<String>(item.id.isEmpty ? 'c-$itemIndex' : item.id),
            seriesId: widget.seriesId,
            item: item,
            palette: palette,
          );
        },
      ),
    );
  }

  Widget _buildFooter(BuildContext context, CommentPalette palette) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    if (_loadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: palette.accent,
            ),
          ),
        ),
      );
    }
    if (_loadMoreError != null) {
      return Center(
        child: TextButton(
          onPressed: _loadMore,
          child: Text(
            '$_loadMoreError · 点击重试',
            style: textTheme.bodySmall?.copyWith(color: palette.accentText),
          ),
        ),
      );
    }
    if (_hasMore) {
      return Center(
        child: OutlinedButton(
          onPressed: _loadMore,
          style: OutlinedButton.styleFrom(
            foregroundColor: palette.textSecondary,
            side: BorderSide(color: palette.hairline, width: 0.8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          ),
          child: Text(
            widget.kind == CommentFeedKind.series ? '加载更多剧评' : '加载更多评论',
            style: textTheme.labelMedium?.copyWith(
              color: palette.textSecondary,
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Center(
        child: Text(
          widget.kind == CommentFeedKind.series ? '已显示全部剧评' : '已显示全部评论',
          style: textTheme.bodySmall?.copyWith(color: palette.textTertiary),
        ),
      ),
    );
  }
}

class _CommentTile extends StatefulWidget {
  const _CommentTile({
    super.key,
    required this.seriesId,
    required this.item,
    required this.palette,
  });

  final String seriesId;
  final CommentItem item;
  final CommentPalette palette;

  @override
  State<_CommentTile> createState() => _CommentTileState();
}

class _CommentTileState extends State<_CommentTile> {
  bool _textExpanded = false;
  bool _repliesOpen = false;

  bool get _isLongText =>
      widget.item.text.length > 180 ||
      '\n'.allMatches(widget.item.text).length >= 5;

  @override
  Widget build(BuildContext context) {
    final CommentItem item = widget.item;
    final CommentPalette palette = widget.palette;
    final TextTheme textTheme = Theme.of(context).textTheme;
    final String likesLabel = formatCommentCount(item.likes);
    final String timeLabel = formatCommentTime(item.createdAt);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _UserAvatar(
          url: item.userAvatar,
          name: item.displayName,
          size: 34,
          palette: palette,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      item.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  if (item.userBadge.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        item.userBadge,
                        style: textTheme.labelSmall?.copyWith(
                          color: palette.accentText,
                        ),
                      ),
                    ),
                  ],
                  if (likesLabel.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.thumb_up_alt_outlined,
                          size: 14,
                          color: palette.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          likesLabel,
                          style: textTheme.bodySmall?.copyWith(
                            color: palette.textTertiary,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              if (item.score.isNotEmpty || item.scoreSuffix.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (item.score.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.goldSoft,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.star_rounded,
                              size: 12,
                              color: palette.goldText,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '${item.score}分',
                              style: textTheme.labelSmall?.copyWith(
                                color: palette.goldText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (item.scoreSuffix.isNotEmpty)
                      Text(
                        item.scoreSuffix,
                        style: textTheme.bodySmall?.copyWith(
                          color: palette.textTertiary,
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Text(
                item.text,
                maxLines: _textExpanded || !_isLongText ? null : 5,
                overflow: _textExpanded || !_isLongText
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  color: palette.textPrimary,
                  height: 1.55,
                ),
              ),
              if (_isLongText)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: GestureDetector(
                    onTap: () =>
                        setState(() => _textExpanded = !_textExpanded),
                    child: Text(
                      _textExpanded ? '收起' : '展开全文',
                      style: textTheme.labelMedium?.copyWith(
                        color: palette.accentText,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  if (timeLabel.isNotEmpty)
                    Text(
                      timeLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  if (item.replyCount > 0 && item.id.isNotEmpty) ...<Widget>[
                    if (timeLabel.isNotEmpty) const SizedBox(width: 12),
                    InkWell(
                      onTap: () =>
                          setState(() => _repliesOpen = !_repliesOpen),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              _repliesOpen
                                  ? '收起回复'
                                  : '展开 ${formatCommentCount(item.replyCount)} 条回复',
                              style: textTheme.labelMedium?.copyWith(
                                color: palette.accentText,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              _repliesOpen
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: palette.accentText,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (_repliesOpen && item.id.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                _ReplyThread(
                  seriesId: widget.seriesId,
                  commentId: item.id,
                  palette: palette,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ReplyThread extends ConsumerStatefulWidget {
  const _ReplyThread({
    required this.seriesId,
    required this.commentId,
    required this.palette,
  });

  final String seriesId;
  final String commentId;
  final CommentPalette palette;

  @override
  ConsumerState<_ReplyThread> createState() => _ReplyThreadState();
}

class _ReplyThreadState extends ConsumerState<_ReplyThread> {
  final List<CommentReplyItem> _replies = <CommentReplyItem>[];
  final Set<String> _seenIds = <String>{};
  String _cursor = '';
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFirst();
  }

  Future<void> _loadFirst() async {
    setState(() {
      _replies.clear();
      _seenIds.clear();
      _cursor = '';
      _hasMore = false;
      _loading = true;
      _error = null;
    });
    try {
      final CommentReplyPageData page = await ref
          .read(commentRepositoryProvider)
          .commentReplies(widget.seriesId, widget.commentId);
      if (!mounted) {
        return;
      }
      setState(() {
        for (final CommentReplyItem item in page.items) {
          if (item.id.isEmpty || _seenIds.add(item.id)) {
            _replies.add(item);
          }
        }
        _cursor = page.cursor;
        _hasMore = page.hasMore && page.cursor.isNotEmpty;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error is ApiException ? error.userMessage : '回复加载失败';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _cursor.isEmpty) {
      return;
    }
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final CommentReplyPageData page = await ref
          .read(commentRepositoryProvider)
          .commentReplies(
            widget.seriesId,
            widget.commentId,
            cursor: _cursor,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        int added = 0;
        for (final CommentReplyItem item in page.items) {
          if (item.id.isEmpty || _seenIds.add(item.id)) {
            _replies.add(item);
            added++;
          }
        }
        final bool advanced = page.cursor.isNotEmpty && page.cursor != _cursor;
        _cursor = advanced ? page.cursor : '';
        _hasMore = page.hasMore && advanced && added > 0;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loadingMore = false;
        _error = error is ApiException ? error.userMessage : '加载更多回复失败';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final CommentPalette palette = widget.palette;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accent,
                  ),
                ),
              ),
            )
          else if (_error != null && _replies.isEmpty)
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _error!,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _loadFirst,
                  child: Text(
                    '重试',
                    style: textTheme.labelMedium?.copyWith(
                      color: palette.accentText,
                    ),
                  ),
                ),
              ],
            )
          else if (_replies.isEmpty)
            Text(
              '暂无回复',
              style: textTheme.bodySmall?.copyWith(
                color: palette.textTertiary,
              ),
            )
          else ...<Widget>[
            for (int i = 0; i < _replies.length; i++) ...<Widget>[
              _ReplyRow(item: _replies[i], palette: palette),
              if (i != _replies.length - 1) const SizedBox(height: 10),
            ],
            if (_loadingMore)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accent,
                  ),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: GestureDetector(
                  onTap: _loadMore,
                  child: Text(
                    '$_error · 重试',
                    style: textTheme.labelMedium?.copyWith(
                      color: palette.accentText,
                    ),
                  ),
                ),
              )
            else if (_hasMore)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: GestureDetector(
                  onTap: _loadMore,
                  child: Text(
                    '查看更多回复',
                    style: textTheme.labelMedium?.copyWith(
                      color: palette.accentText,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ReplyRow extends StatelessWidget {
  const _ReplyRow({required this.item, required this.palette});

  final CommentReplyItem item;
  final CommentPalette palette;

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    final String likesLabel = formatCommentCount(item.likes);
    final String timeLabel = formatCommentTime(item.createdAt);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _UserAvatar(
          url: item.userAvatar,
          name: item.displayName,
          size: 22,
          palette: palette,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: item.displayName,
                            style: textTheme.labelMedium?.copyWith(
                              color: palette.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (item.replyToUser.isNotEmpty) ...<InlineSpan>[
                            TextSpan(
                              text: ' 回复 ',
                              style: textTheme.labelMedium?.copyWith(
                                color: palette.textTertiary,
                              ),
                            ),
                            TextSpan(
                              text: '@${item.replyToUser}',
                              style: textTheme.labelMedium?.copyWith(
                                color: palette.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (likesLabel.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 8),
                    Icon(
                      Icons.thumb_up_alt_outlined,
                      size: 12,
                      color: palette.textTertiary,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      likesLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                item.text,
                style: textTheme.bodyMedium?.copyWith(
                  color: palette.textPrimary,
                  height: 1.45,
                ),
              ),
              if (timeLabel.isNotEmpty) ...<Widget>[
                const SizedBox(height: 3),
                Text(
                  timeLabel,
                  style: textTheme.bodySmall?.copyWith(
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _UserAvatar extends StatelessWidget {
  const _UserAvatar({
    required this.url,
    required this.name,
    required this.size,
    required this.palette,
  });

  final String url;
  final String name;
  final double size;
  final CommentPalette palette;

  bool get _canLoadNetwork {
    final String lower = url.toLowerCase();
    return (lower.startsWith('http://') || lower.startsWith('https://')) &&
        !lower.contains('.heic');
  }

  @override
  Widget build(BuildContext context) {
    final String initial = name.isNotEmpty ? name.characters.first : '观';
    final Widget fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        shape: BoxShape.circle,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: palette.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    if (!_canLoadNetwork) {
      return fallback;
    }
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (BuildContext _, Object _, StackTrace? _) => fallback,
      ),
    );
  }
}

class _CommentSkeletonList extends StatelessWidget {
  const _CommentSkeletonList({required this.palette});

  final CommentPalette palette;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        for (int i = 0; i < 3; i++) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 96,
                      height: 12,
                      decoration: BoxDecoration(
                        color: palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      height: 14,
                      decoration: BoxDecoration(
                        color: palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      width: 200,
                      height: 14,
                      decoration: BoxDecoration(
                        color: palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (i != 2) const SizedBox(height: 20),
        ],
      ],
    );
  }
}

class _CommentStatusCard extends StatelessWidget {
  const _CommentStatusCard({
    required this.palette,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final CommentPalette palette;
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 32, color: palette.textTertiary),
          const SizedBox(height: 10),
          Text(
            title,
            style: textTheme.titleSmall?.copyWith(color: palette.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: palette.textSecondary),
          ),
          if (actionLabel != null && onAction != null) ...<Widget>[
            const SizedBox(height: 16),
            AppPillButton(
              label: actionLabel!,
              onPressed: onAction,
              height: 38,
              horizontalPadding: 24,
            ),
          ],
        ],
      ),
    );
  }
}
