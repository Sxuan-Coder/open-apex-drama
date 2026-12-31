import 'dart:async';

import 'package:flutter/material.dart';

import '../services/dlna/cast_controller.dart';
import '../theme/app_colors.dart';
import 'cast_sheet_chrome.dart';
import 'player_sheet_anchor.dart';

/// 投屏中的控制弹层：进度拖动、上一集 / 下一集、暂停 / 继续、重试、结束。
Future<void> showCastControlSheet(
  BuildContext context,
  CastController controller, {
  required Future<void> Function() onStop,
  VoidCallback? onSwitchDevice,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    anchorPoint: playerSheetAnchor(context),
    builder: (BuildContext context) => _CastControlSheet(
      controller: controller,
      onStop: onStop,
      onSwitchDevice: onSwitchDevice,
    ),
  );
}

class _CastControlSheet extends StatefulWidget {
  const _CastControlSheet({
    required this.controller,
    required this.onStop,
    this.onSwitchDevice,
  });

  final CastController controller;
  final Future<void> Function() onStop;
  final VoidCallback? onSwitchDevice;

  @override
  State<_CastControlSheet> createState() => _CastControlSheetState();
}

class _CastControlSheetState extends State<_CastControlSheet> {
  double? _draggingSeconds;

  /// 结束 / 换设备只响应第一次点击：停止要等设备回话，可能挂十几秒，
  /// 再点一次会多 pop 一层，把播放页也关掉。
  bool _leaving = false;

  String _phaseLabel(CastController c) => switch (c.phase) {
        CastPhase.connecting => '正在连接设备…',
        CastPhase.casting => c.playing ? '正在播放' : '已暂停',
        CastPhase.ended => '本集已播完',
        CastPhase.error => '投屏异常',
        CastPhase.idle => '已停止',
      };

  /// 关掉面板再执行 [action]：面板退场动画期间按钮还能被点中，
  /// 只放行第一次。
  Future<void> _leave(Future<void> Function() action) async {
    if (_leaving) {
      return;
    }
    setState(() => _leaving = true);
    final NavigatorState nav = Navigator.of(context);
    nav.pop();
    await action();
  }

  @override
  Widget build(BuildContext context) {
    final CastController controller = widget.controller;
    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppTokens.immersiveSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, _) {
            final double total = controller.duration.inSeconds.toDouble();
            final double max = total > 0 ? total : 1;
            final double shown =
                (_draggingSeconds ?? controller.position.inSeconds.toDouble())
                    .clamp(0, max);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const CastSheetHandle(),
                _buildHeader(controller),
                if (controller.errorMessage.isNotEmpty)
                  _buildError(controller),
                _buildSlider(controller, shown, max, total),
                _buildTransport(controller),
                _buildFooterActions(context),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(CastController c) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 4),
        child: Row(
          children: <Widget>[
            const Icon(Icons.cast_connected_rounded, color: Colors.white, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    c.device?.name ?? '投屏设备',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${c.title} · ${_phaseLabel(c)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.immersiveTextTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  /// 出错提示；播放中回源持续失败时附带「重新加载」（重新取址并续播）。
  Widget _buildError(CastController c) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                c.errorMessage,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: AppTokens.immersiveAccentBright,
                ),
              ),
            ),
            if (c.canReload)
              TextButton(
                onPressed: () => unawaited(c.reload()),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.86),
                  textStyle: const TextStyle(fontSize: 12.5),
                ),
                child: const Text('重新加载'),
              ),
          ],
        ),
      );

  Widget _buildSlider(
    CastController c,
    double shown,
    double max,
    double total,
  ) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
        child: Column(
          children: <Widget>[
            Slider(
              value: shown,
              max: max,
              onChanged: c.canSeek
                  ? (double value) => setState(() => _draggingSeconds = value)
                  : null,
              onChangeEnd: (double value) {
                setState(() => _draggingSeconds = null);
                unawaited(c.seek(Duration(seconds: value.round())));
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    castClock(Duration(seconds: shown.round())),
                    style: castClockStyle,
                  ),
                  Text(
                    total > 0 ? castClock(Duration(seconds: total.round())) : '--:--',
                    style: castClockStyle,
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _buildTransport(CastController c) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            IconButton(
              tooltip: '上一集',
              onPressed: c.canPrevious ? () => unawaited(c.previous()) : null,
              icon: const Icon(Icons.skip_previous_rounded, size: 30),
              color: Colors.white,
              disabledColor: Colors.white.withValues(alpha: 0.25),
            ),
            const SizedBox(width: 20),
            if (c.phase == CastPhase.error)
              IconButton.filled(
                tooltip: '重试',
                onPressed: () => unawaited(c.retry()),
                icon: const Icon(Icons.refresh_rounded, size: 30),
              )
            else if (c.phase == CastPhase.connecting)
              const SizedBox(
                width: 48,
                height: 48,
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                ),
              )
            else
              IconButton.filled(
                tooltip: c.playing ? '暂停' : '播放',
                onPressed: () =>
                    unawaited(c.playing ? c.pause() : c.resume()),
                icon: Icon(
                  c.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 30,
                ),
              ),
            const SizedBox(width: 20),
            IconButton(
              tooltip: '下一集',
              onPressed: c.canNext ? () => unawaited(c.next()) : null,
              icon: const Icon(Icons.skip_next_rounded, size: 30),
              color: Colors.white,
              disabledColor: Colors.white.withValues(alpha: 0.25),
            ),
          ],
        ),
      );

  Widget _buildFooterActions(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (widget.onSwitchDevice != null) ...<Widget>[
              TextButton(
                onPressed: _leaving
                    ? null
                    : () => _leave(() async => widget.onSwitchDevice?.call()),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.78),
                ),
                child: const Text('换一台设备'),
              ),
              const SizedBox(width: 12),
            ],
            FilledButton.tonal(
              onPressed: _leaving ? null : () => _leave(widget.onStop),
              child: const Text('结束投屏'),
            ),
          ],
        ),
      );
}
