import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'comment_section.dart';

/// 播放页底部评论面板：支持「本集评论」与「整剧剧评」即时切换、触底翻页与楼中楼展开。
class EpisodeCommentsSheet extends StatefulWidget {
  const EpisodeCommentsSheet({
    super.key,
    required this.seriesId,
    required this.episodeId,
    required this.episodeNumber,
    required this.dramaTitle,
  });

  final String seriesId;
  final String episodeId;
  final int episodeNumber;
  final String dramaTitle;

  @override
  State<EpisodeCommentsSheet> createState() => _EpisodeCommentsSheetState();
}

class _EpisodeCommentsSheetState extends State<EpisodeCommentsSheet> {
  /// 0 = 本集评论，1 = 整剧剧评。分集 ID 尚未就绪时默认展示整剧剧评。
  late int _tabIndex = widget.episodeId.isNotEmpty ? 0 : 1;

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final double sheetHeight = (size.height * 0.74).clamp(320.0, 680.0);
    final TextTheme textTheme = Theme.of(context).textTheme;

    return SafeArea(
      top: false,
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
              child: Row(
                children: <Widget>[
                  _SheetTabPill(
                    label: '本集评论',
                    selected: _tabIndex == 0,
                    onTap: () => setState(() => _tabIndex = 0),
                  ),
                  const SizedBox(width: 8),
                  _SheetTabPill(
                    label: '整剧剧评',
                    selected: _tabIndex == 1,
                    onTap: () => setState(() => _tabIndex = 1),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _tabIndex == 0
                          ? '第${widget.episodeNumber}集'
                          : widget.dramaTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.48),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(
              height: 1,
              thickness: 0.8,
              color: AppTokens.immersiveHairline,
            ),
            Expanded(
              child: _tabIndex == 0
                  ? (widget.episodeId.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                '正在等待当前分集信息就绪，可先切换到「整剧剧评」查看',
                                textAlign: TextAlign.center,
                                style: textTheme.bodySmall?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.62),
                                ),
                              ),
                            ),
                          )
                        : CommentListSection.episode(
                            seriesId: widget.seriesId,
                            episodeId: widget.episodeId,
                          ))
                  : CommentListSection.series(
                      seriesId: widget.seriesId,
                      shrinkWrap: false,
                      immersive: true,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetTabPill extends StatelessWidget {
  const _SheetTabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.dark.brandStrong
              : AppTokens.immersiveSurfaceRaised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? AppColors.dark.brandStrong
                : AppTokens.immersiveHairline,
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: selected
                ? Colors.white
                : Colors.white.withValues(alpha: 0.72),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
