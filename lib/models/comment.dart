import 'package:flutter/foundation.dart';

/// 一条剧评或单集评论。
@immutable
class CommentItem {
  const CommentItem({
    required this.id,
    required this.text,
    this.userName = '',
    this.userAvatar = '',
    this.userBadge = '',
    this.score = '',
    this.scoreSuffix = '',
    this.createdAt,
    this.likes = 0,
    this.replyCount = 0,
  });

  final String id;
  final String text;
  final String userName;
  final String userAvatar;

  /// 用户头衔标签（如「出品方」），没有时为空。
  final String userBadge;

  /// 整剧剧评的评分字符串（如 "10"、"9"）；单集评论通常为空。
  final String score;

  /// 评分旁的补充说明（如「观看2小时后点评」）。
  final String scoreSuffix;

  final DateTime? createdAt;
  final int likes;
  final int replyCount;

  String get displayName => userName.trim().isEmpty ? '匿名观众' : userName.trim();
}

/// 一页剧评或单集评论。
@immutable
class CommentPageData {
  const CommentPageData({
    this.items = const <CommentItem>[],
    this.total = 0,
    this.hasMore = false,
    this.cursor = '',
  });

  final List<CommentItem> items;
  final int total;
  final bool hasMore;
  final String cursor;
}

/// 一条评论下的楼中楼回复。
@immutable
class CommentReplyItem {
  const CommentReplyItem({
    required this.id,
    required this.text,
    this.userName = '',
    this.userAvatar = '',
    this.userBadge = '',
    this.replyToUser = '',
    this.createdAt,
    this.likes = 0,
  });

  final String id;
  final String text;
  final String userName;
  final String userAvatar;
  final String userBadge;

  /// 回复另一条楼中楼回复时的被回复人昵称；直接回复主评论时为空。
  final String replyToUser;

  final DateTime? createdAt;
  final int likes;

  String get displayName => userName.trim().isEmpty ? '匿名观众' : userName.trim();
}

/// 一页楼中楼回复。
@immutable
class CommentReplyPageData {
  const CommentReplyPageData({
    this.items = const <CommentReplyItem>[],
    this.total = 0,
    this.hasMore = false,
    this.cursor = '',
  });

  final List<CommentReplyItem> items;
  final int total;
  final bool hasMore;
  final String cursor;
}

/// 评论 / 点赞数紧凑格式化：1234 -> "1234"，21403 -> "2.1万"。
String formatCommentCount(int count) {
  if (count <= 0) {
    return '';
  }
  if (count < 10000) {
    return '$count';
  }
  final double w = count / 10000;
  final String text = w >= 100 ? w.toStringAsFixed(0) : w.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}万';
}

/// 评论时间格式化：近一周显示相对时间，更早显示日期。
String formatCommentTime(DateTime? time, {DateTime? now}) {
  if (time == null) {
    return '';
  }
  final DateTime local = time.toLocal();
  final DateTime ref = (now ?? DateTime.now()).toLocal();
  final Duration diff = ref.difference(local);
  if (diff.isNegative) {
    return '${local.year}-${_two(local.month)}-${_two(local.day)}';
  }
  if (diff.inMinutes < 1) {
    return '刚刚';
  }
  if (diff.inHours < 1) {
    return '${diff.inMinutes}分钟前';
  }
  if (diff.inDays < 1) {
    return '${diff.inHours}小时前';
  }
  if (diff.inDays < 7) {
    return '${diff.inDays}天前';
  }
  if (local.year == ref.year) {
    return '${_two(local.month)}-${_two(local.day)}';
  }
  return '${local.year}-${_two(local.month)}-${_two(local.day)}';
}

String _two(int n) => n < 10 ? '0$n' : '$n';
