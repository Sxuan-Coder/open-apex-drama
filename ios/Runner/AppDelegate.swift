import AVFoundation
import Flutter
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // 亮度通道（issue #175）：播放页横屏左半屏竖滑。iOS 没有窗口级亮度，
  // UIScreen.brightness 是整块屏的值，首次改动前记住原值供 reset 恢复。
  private var screenChannel: FlutterMethodChannel?
  // 改过亮度的那块屏和它原来的值。iPhone Duo 有内外两块屏，恢复时要找回
  // 当初改的那一块，不能再问一次「当前屏」。
  private weak var dimmedScreen: UIScreen?
  private var originalBrightness: CGFloat?

  // 系统音量通道：播放页的音量手势与滑杆。iOS 没有写系统音量的公开接口，
  // 通行做法是驱动 MPVolumeView 里的那根滑杆。视图挂进窗口（挪到屏幕外）
  // 期间系统不弹自己的音量提示，由播放页的提示条代替；停手后移除，实体
  // 音量键恢复系统提示。
  private var volumeChannel: FlutterMethodChannel?
  private lazy var volumeView = MPVolumeView()
  private var pendingVolume: Float?
  private var volumeViewRemoval: DispatchWorkItem?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerScreenChannel(engineBridge)
    registerVolumeChannel(engineBridge)
  }

  /// 正在显示本应用的屏幕。UIScreen.main 自 iOS 26 起弃用，在双屏的
  /// iPhone Duo 上指向哪一块并不确定，改它的亮度可能毫无效果；按 Apple 的
  /// 建议从前台窗口场景取。
  private func activeScreen() -> UIScreen? {
    return activeWindowScene()?.screen
  }

  private func activeWindowScene() -> UIWindowScene? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first(where: { $0.activationState == .foregroundActive })
      ?? scenes.first(where: { $0.activationState == .foregroundInactive })
      ?? scenes.first
  }

  private func restoreBrightness() {
    if let original = originalBrightness {
      dimmedScreen?.brightness = original
    }
    dimmedScreen = nil
    originalBrightness = nil
  }

  private func registerScreenChannel(_ engineBridge: FlutterImplicitEngineBridge) {
    // 应用自己的通道走 applicationRegistrar：它一定存在，不像
    // registrar(forPlugin:) 可能返回空、让通道悄悄注册不上。
    let channel = FlutterMethodChannel(
      name: "apexduanju/screen",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "getBrightness":
        if let screen = self.activeScreen() {
          result(screen.brightness)
        } else {
          result(nil)
        }
      case "setBrightness":
        if let args = call.arguments as? [String: Any],
           let value = args["value"] as? NSNumber,
           let screen = self.activeScreen() {
          if self.dimmedScreen !== screen {
            // 第一次改，或开合后换了屏：先把上一块屏还原，再记这一块。
            self.restoreBrightness()
            self.dimmedScreen = screen
            self.originalBrightness = screen.brightness
          }
          screen.brightness = CGFloat(
            min(1.0, max(0.0, value.doubleValue)))
        }
        result(nil)
      case "resetBrightness":
        self.restoreBrightness()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    screenChannel = channel
  }

  private func registerVolumeChannel(_ engineBridge: FlutterImplicitEngineBridge) {
    let channel = FlutterMethodChannel(
      name: "apexduanju/volume",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "getVolume":
        result(Double(AVAudioSession.sharedInstance().outputVolume))
      case "setVolume":
        if let args = call.arguments as? [String: Any],
           let value = args["value"] as? NSNumber {
          self.pendingVolume = Float(min(1.0, max(0.0, value.doubleValue)))
          self.applyPendingVolume(attempt: 0)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    volumeChannel = channel
  }

  /// 把最近一次要设的音量写进系统滑杆。滑杆在视图入窗后才创建，头一次
  /// 可能还没有：稍等再试，期间来了新值就以新值为准。
  private func applyPendingVolume(attempt: Int) {
    guard let volume = pendingVolume else {
      return
    }
    if volumeView.superview == nil {
      volumeView.frame = CGRect(x: -1000, y: -1000, width: 1, height: 1)
      let scene = activeWindowScene()
      let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
      window?.insertSubview(volumeView, at: 0)
    }
    scheduleVolumeViewRemoval()
    guard let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider else {
      if attempt < 8 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
          self?.applyPendingVolume(attempt: attempt + 1)
        }
      }
      return
    }
    pendingVolume = nil
    slider.setValue(volume, animated: false)
    slider.sendActions(for: .valueChanged)
  }

  /// 停手一小段时间后把音量视图移出窗口：留着它，实体音量键也不会再弹
  /// 系统的音量提示。
  private func scheduleVolumeViewRemoval() {
    volumeViewRemoval?.cancel()
    let work = DispatchWorkItem { [weak self] in
      self?.volumeView.removeFromSuperview()
    }
    volumeViewRemoval = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
  }
}
