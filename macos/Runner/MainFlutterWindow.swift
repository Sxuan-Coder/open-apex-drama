import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // openhongguo SDK 的 macOS 端：SDK 的 pubspec 没有 macos 平台，不会走
    // 插件注册，所以在这里手动注册 Runner 内实现的同名通道。
    OpenhongguoPlugin.register(with: flutterViewController.registrar(forPlugin: "OpenhongguoPlugin"))

    // macOS 原生标题栏图钉：置顶窗口避免遮挡停播，状态归原生所有。
    WindowPinManager.register(
      with: flutterViewController.registrar(forPlugin: "WindowPinManager"),
      window: self)

    // macOS 后台播放保活：播放期间禁用 App Nap，避免切到后台或窗口被遮挡后自动停播。
    PlaybackActivityManager.register(
      with: flutterViewController.registrar(forPlugin: "PlaybackActivityManager"))

    // macOS 小窗播放：把 Flutter 视图搬进独立悬浮窗，与 Windows 的
    // MiniPlayerWindow 同构，通道 apexduanju/mini_player。
    MiniPlayerWindowManager.register(
      with: flutterViewController.registrar(forPlugin: "MiniPlayerWindowManager"),
      window: self,
      controller: flutterViewController)

    super.awakeFromNib()
  }
}

/// macOS 原生标题栏图钉：置顶后窗口不被遮挡，AppKit 不会节流渲染，
/// 画面与声音持续播放。与 Windows 的 caption 图钉（caption_pin.cpp）对齐：
/// 状态归原生所有，Dart 只在退出播放页时经 `apexduanju/window_pin` 通道发
/// `unpin` 复位，避免窗口永久悬浮。
class WindowPinManager: NSObject {
  private weak var window: NSWindow?
  private var button: NSButton?
  private var pinned = false

  static func register(with registrar: FlutterPluginRegistrar, window: NSWindow) {
    let manager = WindowPinManager()
    manager.window = window
    let channel = FlutterMethodChannel(
      name: "apexduanju/window_pin",
      binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "unpin":
        manager.setPinned(false)
        result(nil)
      case "isPinned":
        result(manager.pinned)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    manager.installAccessory()
    // 原生全屏是独立 Space，退出后 floating level 可能丢失，补回来。
    NotificationCenter.default.addObserver(
      manager,
      selector: #selector(handleExitFullScreen),
      name: NSWindow.didExitFullScreenNotification,
      object: window)
  }

  private func installAccessory() {
    guard let window = window, let icon = Self.icon(pinned: false) else { return }
    let button = NSButton(image: icon, target: self, action: #selector(toggle))
    button.isBordered = false
    icon.size = NSSize(width: 16, height: 16)
    let accessory = NSTitlebarAccessoryViewController()
    accessory.view = button
    // 放在标题栏右端，与 Windows caption 图钉位置对应。
    accessory.layoutAttribute = .trailing
    window.addTitlebarAccessoryViewController(accessory)
    self.button = button
    applyState()
  }

  @objc private func toggle() {
    setPinned(!pinned)
  }

  private func setPinned(_ value: Bool) {
    guard pinned != value else { return }
    pinned = value
    window?.level = value ? NSWindow.Level.floating : .normal
    applyState()
  }

  private func applyState() {
    guard let button = button else { return }
    button.image = Self.icon(pinned: pinned)
    button.toolTip = pinned ? "取消置顶" : "窗口置顶"
  }

  private static func icon(pinned: Bool) -> NSImage? {
    NSImage(
      systemSymbolName: pinned ? "pin.fill" : "pin",
      accessibilityDescription: pinned ? "取消置顶" : "窗口置顶")
  }

  @objc private func handleExitFullScreen(_ notification: Notification) {
    if pinned { window?.level = NSWindow.Level.floating }
  }
}

/// macOS 后台播放保活：通过 ProcessInfo.beginActivity 在播放期间禁用 App Nap
/// 与定时器/渲染节流，避免窗口切到后台、被遮挡或隐藏后音视频自动停播；
/// 暂停或退页时立即释放 activity，不常驻耗电。
class PlaybackActivityManager: NSObject {
  private var activityToken: NSObjectProtocol?

  static func register(with registrar: FlutterPluginRegistrar) {
    let manager = PlaybackActivityManager()
    let channel = FlutterMethodChannel(
      name: "apexduanju/playback_activity",
      binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setActive":
        guard let active = call.arguments as? Bool else {
          result(FlutterMethodNotImplemented)
          return
        }
        manager.setActive(active)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    NotificationCenter.default.addObserver(
      manager,
      selector: #selector(handleWillTerminate),
      name: NSApplication.willTerminateNotification,
      object: nil)
  }

  private func setActive(_ active: Bool) {
    if active {
      guard activityToken == nil else { return }
      activityToken = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .latencyCritical],
        reason: "Continuous media playback")
    } else {
      guard let token = activityToken else { return }
      ProcessInfo.processInfo.endActivity(token)
      activityToken = nil
    }
  }

  @objc private func handleWillTerminate(_ notification: Notification) {
    setActive(false)
  }
}
