import 'package:flutter/material.dart';

import '../player/player_stage_layout.dart';
import '../theme/app_colors.dart';
import 'duo_layout.dart' show DuoStrip;

/// 播放页外框：画面窗格常驻，[panel] 按需出现在竖栏那一侧，一直到窗口
/// 外沿（展平时占窗口的一部分，半折时在折痕另一边，见
/// [PlayerStageLayout]）。
///
/// [child] 与 [panel] 各自始终位于同一个树位置，折叠、展开、收起面板都
/// 只改约束，播放器视图不会重新挂载，面板的滚动位置也留着。面板放在画面
/// 的手势层之外，滚动列表不会误触切集。
class PlayerStage extends StatelessWidget {
  const PlayerStage({
    super.key,
    required this.layout,
    required this.child,
    this.panel,
    this.strip,
  });

  final PlayerStageLayout layout;
  final Widget child;
  final Widget? panel;

  /// 竖栏里的操作栏（[DuoStrip]），压在最上层、按窗口坐标摆。只在没有
  /// 面板、也没全屏的竖栏姿态才有；其余时候操作栏压在画面上，归 [child]。
  final Widget? strip;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData data = MediaQuery.of(context);
    final Widget? panel = this.panel;
    // 竖栏在左时左右互换：面板挨着竖栏，画面在另一侧。
    final bool mirrored = layout.stripOnLeft;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          left: layout.stageLeft,
          right: layout.stageRight,
          child: MediaQuery(
            // 分栏时竖栏归面板那半边，画面窗格里没有水平安全区：画面与
            // 控件用满整个窗格。
            data: panel == null
                ? data
                : data.copyWith(
                    size: layout.stage,
                    padding: data.padding.copyWith(left: 0, right: 0),
                  ),
            child: child,
          ),
        ),
        if (panel != null)
          Positioned.fill(
            key: const Key('player-episode-panel'),
            left: mirrored ? 0 : layout.stage.width,
            right: mirrored ? layout.stage.width : 0,
            child: ColoredBox(
              color: AppTokens.immersiveSurface,
              child: Padding(
                padding: EdgeInsets.only(
                  left: mirrored ? 0 : layout.panelGap,
                  right: mirrored ? layout.panelGap : 0,
                ),
                // 面板铺满整列，连竖栏那一条：水平安全区在这里清掉，
                // 状态区那个角由面板的内容自己绕开。底部也不裁：内容
                // 滚到窗口底边，由面板在末尾垫出主屏幕指示条的高度。
                child: MediaQuery.removePadding(
                  context: context,
                  removeLeft: true,
                  removeRight: true,
                  child: SafeArea(bottom: false, child: panel),
                ),
              ),
            ),
          ),
        ?strip,
      ],
    );
  }
}

/// 常驻面板里的小节标题行（「选集 共 N 集」）。弹层版的标题行带关闭键、
/// 会 pop 当前路由，常驻时那就是播放页本身，所以单独一份；收起面板的
/// 按钮在面板顶部（见 `PlayerInfoHeader`）。
class PlayerPanelHeader extends StatelessWidget {
  const PlayerPanelHeader({
    super.key,
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 12),
      child: Row(
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.white.withValues(alpha: 0.48),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
