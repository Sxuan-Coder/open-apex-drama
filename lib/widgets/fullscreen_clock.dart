import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 北京时间固定 UTC+8（中国无夏令时）：即使用户设备设了海外时区，
/// 播放器角标显示的仍是北京时间，而不是本地时间冒充。
const Duration kBeijingTimeOffset = Duration(hours: 8);

const int _kSecondsPerMinute = 60;
const int _kMillisecondsPerSecond = 1000;
// 边界后再多等一瞬，避免定时器早于整分 1ms 触发又回到上一分钟。
const int _kMinuteRolloverBufferMs = 32;

/// 把任意时刻格式化成北京时间的 `HH:mm`（两位补零，24 小时制）。
String beijingTimeLabel(DateTime instant) {
  final DateTime bj = instant.toUtc().add(kBeijingTimeOffset);
  final String hour = bj.hour.toString().padLeft(2, '0');
  final String minute = bj.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

/// 全屏右上角北京时间角标（issue #202）。
///
/// 自带轻量定时器：下一次刷新对齐到最近的整分边界，之后每分钟一次；
/// 应用从后台回到前台时立即重读墙钟并重新对齐，避免后台计时暂停后
/// 停留在旧分钟。纯展示不拦截触摸（由外层 IgnorePointer 保证穿透）。
class FullscreenClockBadge extends StatefulWidget {
  const FullscreenClockBadge({super.key, this.now = DateTime.now});

  /// 墙钟来源：默认取设备当前时刻，测试可注入假时钟。
  final DateTime Function() now;

  @override
  State<FullscreenClockBadge> createState() => _FullscreenClockBadgeState();
}

class _FullscreenClockBadgeState extends State<FullscreenClockBadge>
    with WidgetsBindingObserver {
  late String _label = beijingTimeLabel(widget.now());
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleNextTick();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshAndReschedule();
    }
  }

  void _refreshAndReschedule() {
    if (!mounted) return;
    final String next = beijingTimeLabel(widget.now());
    if (next != _label) {
      setState(() => _label = next);
    }
    _scheduleNextTick();
  }

  void _scheduleNextTick() {
    _timer?.cancel();
    final DateTime t = widget.now();
    final int msIntoMinute =
        t.second * _kMillisecondsPerSecond + t.millisecond;
    final int waitMs =
        _kSecondsPerMinute * _kMillisecondsPerSecond -
        msIntoMinute +
        _kMinuteRolloverBufferMs;
    _timer = Timer(Duration(milliseconds: waitMs), _refreshAndReschedule);
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppTokens.playerBackground.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          _label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 13,
            height: 1.2,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            color: Colors.white.withValues(alpha: 0.94),
            fontFeatures: <ui.FontFeature>[ui.FontFeature.tabularFigures()],
            shadows: const <Shadow>[
              Shadow(color: Color(0x66000000), blurRadius: 6),
            ],
          ),
        ),
      ),
    );
  }
}
