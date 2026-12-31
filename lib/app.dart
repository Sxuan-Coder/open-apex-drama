import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:foldable/foldable.dart';

import 'app_state/appearance.dart';
import 'app_state/route_observer.dart';
import 'app_state/ui_scale.dart';
import 'player/orientation_policy.dart';
import 'player/screen_rotation.dart';
import 'screens/app_shell.dart';
import 'theme/app_theme.dart';
import 'widgets/focus_ring_overlay.dart';
import 'widgets/ui_scale_scope.dart';

class ApexApp extends StatelessWidget {
  const ApexApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearanceMode,
      builder: (BuildContext context, ThemeMode mode, _) => MaterialApp(
        title: 'ApexDrama',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        // 桌面默认不允许鼠标拖动列表（横向列表在 Windows 上因此完全
        // 滑不动，如详情页季选择行）；放开鼠标拖拽，移动端无感。
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          dragDevices: <PointerDeviceKind>{
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.stylus,
            PointerDeviceKind.trackpad,
          },
        ),
        navigatorObservers: <NavigatorObserver>[routeObserver],
        // 统一绘制焦点评标：这套界面按触屏设计，InkWell 的焦点高亮会被
        // 不透明封面图盖住，远程操作时完全看不出当前在哪。
        // 旋转画面包在最外层（含 Navigator）：根导航器的弹层要一起转。
        // 折痕桥接同理必须在 builder 内：挂 MaterialApp 外面时框架自建的
        // MediaQuery 会按 view.displayFeatures 覆盖掉桥接发布的值。
        // 方向策略位于折痕桥接之下，退出播放后仍能跟随折叠姿态解除方向锁。
        // 界面缩放包在 FocusRingOverlay 内、Navigator 外：弹层一起缩放，
        // 焦点描边仍画在未缩放的父坐标系里。
        builder: (BuildContext context, Widget? child) {
          final Widget appChild = child ?? const SizedBox.shrink();
          return FoldableScope(
            child: OrientationPolicyScope(
              child: ScreenRotationScope(
                child: FocusRingOverlay(
                  child: ValueListenableBuilder<UiScaleOption>(
                    valueListenable: uiScaleOptionNotifier,
                    child: appChild,
                    builder:
                        (
                          BuildContext context,
                          UiScaleOption option,
                          Widget? scaledChild,
                        ) {
                          if (!uiScaleSupported) {
                            return scaledChild!;
                          }
                          return UiScaleScope(
                            scale: option.factor,
                            child: scaledChild!,
                          );
                        },
                  ),
                ),
              ),
            ),
          );
        },
        home: const AppShell(),
      ),
    );
  }
}

/// 折痕桥接层：只能挂在 MaterialApp.builder 内（Navigator 之上、框架
/// MediaQuery 之下），挂外面会被 [MediaQueryData.fromView] 覆盖。
/// 非 iOS 平台没有折痕插件，直接透传，免去桌面拖窗时无谓的通道调用。
class FoldableScope extends StatelessWidget {
  const FoldableScope({
    super.key,
    required this.child,
    this.platform,
    this.debugData,
  });

  final Widget child;

  /// 透传给 [FoldableProvider.platform]，仅测试注入。
  final FoldablePlatform? platform;

  /// 透传给 [FoldableProvider.debugData]，仅测试注入。
  final Stream<FoldableData>? debugData;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return child;
    }
    // full：半折时把折痕发布为 displayFeature，框架自动让对话框/底部弹层
    // 避开折痕；包内不变式保证展平与合盖时不发布，常规设备无影响。
    return FoldableProvider(
      bridgeMode: DisplayFeatureBridgeMode.full,
      platform: platform,
      debugData: debugData,
      child: child,
    );
  }
}
