import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/drama.dart';
import '../player/feed_stage_layout.dart';
import '../theme/app_colors.dart';
import 'app_pill_button.dart';
import 'poster_artwork.dart';

/// 看剧流单页：视频（未就绪时封面兜底）+ 底部剧集信息 + 看全集。
///
/// iPhone Duo 内屏上按 [layout] 分成两个窗格：横向左画面右信息，立放上画面
/// 下信息。各层在树里的位置与类型不随分区变化，只改 Positioned 的数值与
/// 边距——折叠、展开、旋转时 Video 不重新挂载，「看全集」的焦点也不丢；
/// 其它平台的树与改动前逐层相同（Android 的 mediacodec_embed 多包一层
/// Positioned / Transform 就黑屏）。
class WatchFeedPage extends StatelessWidget {
  const WatchFeedPage({
    super.key,
    required this.drama,
    required this.episodeCount,
    required this.player,
    required this.controller,
    required this.ready,
    required this.isLast,
    required this.onTogglePlay,
    required this.onOpenFull,
    this.actionFocusNode,
    this.layout,
  });

  final Drama drama;

  /// 真实 feed 的 Drama.episodes 常为 0，用解析到的分集数展示。
  final int episodeCount;
  final Player? player;
  final VideoController? controller;

  /// 首帧完成前继续盖封面，避免播放器黑屏。
  final bool ready;
  final bool isLast;
  final VoidCallback onTogglePlay;
  final VoidCallback onOpenFull;

  /// 「看全集」按钮的焦点节点。翻页后由外层把焦点落回当前这一页，
  /// 保证遥控器的「确定」点的是正在看的这部剧。
  final FocusNode? actionFocusNode;

  /// 页面的分区方式，由 [WatchFeedScreen] 统一结算；不传按单页叠层。
  final FeedStageLayout? layout;

  /// 真实 feed 的 tags 常只有频道名（如「推荐」），过滤掉避免重复。
  String get _tags => drama.tags
      .where(
        (String tag) =>
            tag.isNotEmpty && tag != '推荐' && tag != drama.category,
      )
      .join(' · ');

  @override
  Widget build(BuildContext context) {
    // 文字与按钮让开侧边状态栏 / 刘海和底部横条；画面的位置听 layout 的。
    final EdgeInsets safe = MediaQuery.paddingOf(context);
    final FeedStageLayout layout =
        this.layout ?? FeedStageLayout.single(MediaQuery.sizeOf(context));
    final bool paned = layout.paned;
    // 分窗格后信息区高度有限，字号放大到上限为止；单页叠层不干预。
    final TextScaler? scaler = paned
        ? MediaQuery.textScalerOf(
            context,
          ).clamp(maxScaleFactor: FeedStageLayout.maxPaneTextScale)
        : null;

    // 画面各层共用的位置。单页叠层且没有竖栏时四边为 0，等同铺满。
    Widget picture(Widget child) => Positioned(
      left: layout.pictureLeft,
      top: 0,
      right: layout.pictureRight,
      bottom: layout.pictureHeight == null ? 0 : null,
      height: layout.pictureHeight,
      child: child,
    );

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // 深色底由外层铺满全窗，这里只管画面那一块。
        picture(
          controller == null
              ? PosterArtwork(drama: drama, variant: PosterVariant.full)
              : const ColoredBox(color: AppTokens.playerBackground),
        ),
        if (controller != null)
          picture(
            IgnorePointer(
              child: Center(
                child: Video(
                  controller: controller!,
                  controls: NoVideoControls,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        // 首帧未就绪时封面压在最上层，视频黑屏被遮住。
        if (controller != null && !ready)
          picture(
            IgnorePointer(
              child: PosterArtwork(
                drama: drama,
                variant: PosterVariant.full,
              ),
            ),
          ),
        // 信息叠在画面上时压一层渐变保证可读；分窗格后画面上没有文字，
        // 不再压暗（这一层留在树里，后面各层的位置才不变）。
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: paned
                  ? const BoxDecoration()
                  : BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          Colors.black.withValues(alpha: 0.34),
                          Colors.black.withValues(alpha: 0.02),
                          Colors.black.withValues(alpha: 0.90),
                        ],
                        stops: const <double>[0, 0.42, 1],
                      ),
                    ),
            ),
          ),
        ),
        // 点画面播放/暂停；底部 CTA 在更上层，会优先接收点击。
        // 分窗格后只有画面窗格响应，折痕带上不放任何可点的东西。
        Positioned(
          left: 0,
          top: 0,
          right: layout.split ? layout.pictureRight : 0,
          bottom: layout.pictureHeight == null ? 0 : null,
          height: layout.pictureHeight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTogglePlay,
          ),
        ),
        // 立在桌上时手落在平放的下半：信息窗格的空白处同样能播放/暂停，
        // 不必去戳立起来的那半屏。
        if (layout.tabletop)
          Positioned(
            left: 0,
            top: layout.infoTop,
            right: 0,
            bottom: 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTogglePlay,
            ),
          ),
        // 画面不占满页面时，暂停图标跟着画面居中。
        if (player != null && ready)
          layout.pictureFillsPage ? _pauseIcon() : picture(_pauseIcon()),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            // 只有 iPhone Duo（有竖栏，或分了窗格）才按安全区留白：竖栏姿态
            // 没有底部标签栏，页面一直铺到主屏幕指示条底下。其它设备保持
            // 原来的固定留白，位置一点不动。
            padding: paned || layout.pose != null
                ? EdgeInsets.fromLTRB(
                    paned
                        ? layout.infoLeft +
                              FeedStageLayout.margin +
                              (layout.split ? 0 : safe.left)
                        : 20 + safe.left,
                    paned ? layout.contentTop : 0,
                    20 + safe.right,
                    math.max(22, safe.bottom + 8),
                  )
                : const EdgeInsets.fromLTRB(20, 0, 20, 22),
            child: Column(
              // 分窗格后占满整格：信息从标题栏下方读起，按钮留在底部原位。
              mainAxisSize: paned ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  drama.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textScaler: scaler,
                  style: const TextStyle(
                    fontSize: 24,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  episodeCount > 0
                      ? '全$episodeCount集 · ${drama.category}'
                      : drama.category,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: scaler,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                if (_tags.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 5),
                  Text(
                    _tags,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: scaler,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: Colors.white.withValues(alpha: 0.52),
                    ),
                  ),
                ],
                SizedBox(height: paned ? 14 : 10),
                if (paned)
                  Expanded(
                    child: _PaneSynopsis(
                      text: drama.description,
                      scaler: scaler!,
                    ),
                  )
                else
                  Text(
                    drama.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.6,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    AppPillButton(
                      label: '看全集',
                      focusNode: actionFocusNode,
                      icon: Icons.play_arrow_rounded,
                      height: 46,
                      radius: 14,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      horizontalPadding: 22,
                      onPressed: onOpenFull,
                    ),
                    const SizedBox(width: 14),
                    if (!isLast)
                      if (paned)
                        // 窗格比手机窄的时候提示让位给按钮，不撑破这一行。
                        Flexible(child: _swipeHint(scaler))
                      else
                        _swipeHint(null),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _pauseIcon() => StreamBuilder<bool>(
    stream: player!.stream.playing,
    initialData: player!.state.playing,
    builder: (BuildContext context, AsyncSnapshot<bool> snapshot) {
      if (snapshot.data ?? true) {
        return const SizedBox.shrink();
      }
      return const IgnorePointer(
        child: Center(
          child: Icon(
            Icons.play_arrow_rounded,
            size: 64,
            color: Color(0x9EFFFFFF),
            shadows: <Shadow>[Shadow(color: Color(0x59000000), blurRadius: 10)],
          ),
        ),
      );
    },
  );

  Widget _swipeHint(TextScaler? scaler) {
    final Widget label = Text(
      '上滑看下一部',
      maxLines: scaler == null ? null : 1,
      overflow: scaler == null ? null : TextOverflow.ellipsis,
      textScaler: scaler,
      style: TextStyle(
        fontSize: 11,
        height: 1.2,
        color: Colors.white.withValues(alpha: 0.50),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(
          Icons.keyboard_arrow_up_rounded,
          size: 16,
          color: Colors.white.withValues(alpha: 0.50),
        ),
        const SizedBox(width: 3),
        if (scaler == null) label else Flexible(child: label),
      ],
    );
  }
}

/// 信息窗格里的简介：有多高排多少整行，不像叠层那样只给两行。
class _PaneSynopsis extends StatelessWidget {
  const _PaneSynopsis({required this.text, required this.scaler});

  final String text;
  final TextScaler scaler;

  static const double _fontSize = 14;
  static const double _height = 1.6;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double line = scaler.scale(_fontSize) * _height;
        final int lines = ((constraints.maxHeight + 0.01) / line).floor();
        // 连一行都放不下（大字号 + 立放）时宁可不排，也不切半行。
        if (lines < 1) {
          return const SizedBox.shrink();
        }
        return Text(
          text,
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
          textScaler: scaler,
          style: TextStyle(
            fontSize: _fontSize,
            height: _height,
            color: Colors.white.withValues(alpha: 0.78),
          ),
        );
      },
    );
  }
}
