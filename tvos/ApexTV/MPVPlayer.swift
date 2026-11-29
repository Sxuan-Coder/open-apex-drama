import AVFAudio
import Libmpv
import SwiftUI
import UIKit

/// A new controller owns each open attempt. mpv never shares demuxer state between episodes.
struct MPVPlayer: UIViewControllerRepresentable {
    let url: URL
    let key: String?
    let position: Double
    let speed: Double
    let paused: Bool
    let onProgress: (Double, Double) -> Void
    let onEnd: () -> Void
    let failed: () -> Void
    let controls: () -> Void
    let togglePause: () -> Void
    let muted: Bool
    let seek: PlayerSeek?
    let locked: Bool

    func makeUIViewController(context: Context) -> MPVController {
        MPVController(source: self)
    }

    func updateUIViewController(_ controller: MPVController, context: Context) {
        controller.update(speed: speed, paused: paused, locked: locked, muted: muted, seek: seek)
    }

    static func dismantleUIViewController(_ controller: MPVController, coordinator: ()) {
        controller.stop()
    }
}

private final class VideoSurface: UIView {
    override var canBecomeFocused: Bool { true }
    let videoLayer = CAMetalLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(videoLayer)
    }
    required init?(coder: NSCoder) { fatalError("Storyboards are unsupported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.contentsScale = scale
        videoLayer.frame = bounds
        videoLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        CATransaction.commit()
    }
}

final class MPVController: UIViewController {
    private let source: MPVPlayer
    private var failed: (() -> Void)?
    private var handle: OpaquePointer?
    private var timer: Timer?
    private var started = false
    private var loaded = false
    private var speed: Double
    private var paused: Bool
    private var muted = false
    private var lastSeek: UUID?
    private var locked = false
    private var hold: Timer?
    private var accelerating = false

    init(source: MPVPlayer) {
        self.source = source
        speed = source.speed
        paused = source.paused
        muted = source.muted
        lastSeek = source.seek?.id
        failed = source.failed
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Storyboards are unsupported") }

    override func loadView() { view = VideoSurface() }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        guard let mpv = mpv_create() else { fail(); return }
        handle = mpv
        var layerAddress = Int64(Int(bitPattern: Unmanaged.passUnretained((view as! VideoSurface).videoLayer).toOpaque()))
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &layerAddress) >= 0,
              mpv_set_option_string(mpv, "vo", "gpu-next") >= 0,
              mpv_set_option_string(mpv, "gpu-api", "vulkan") >= 0,
              mpv_set_option_string(mpv, "gpu-context", "moltenvk") >= 0,
              mpv_set_option_string(mpv, "hwdec", "auto-safe") >= 0,
              mpv_set_option_string(mpv, "keep-open", "no") >= 0,
              source.key.map({ mpv_set_option_string(mpv, "demuxer-lavf-o", "decryption_key=" + $0) >= 0 }) ?? true,
              mpv_initialize(mpv) >= 0 else { fail(); return }
        mpv_set_property_string(mpv, "mute", muted ? "yes" : "no")
        mpv_set_property_string(mpv, "start", String(source.position))
        mpv_set_property_string(mpv, "speed", String(speed))
        mpv_set_property_string(mpv, "pause", paused ? "yes" : "no")
        let rc = source.url.absoluteString.withCString { address in
            "loadfile".withCString { command in
                var argv: [UnsafePointer<CChar>?] = [command, address, nil]
                return mpv_command(mpv, &argv)
            }
        }
        guard rc >= 0 else { fail(); return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readEvents() }
        }
    }

    func update(speed: Double, paused: Bool, locked: Bool, muted: Bool, seek: PlayerSeek?) {
        self.locked = locked
        if let handle {
            if self.muted != muted { mpv_set_property_string(handle, "mute", muted ? "yes" : "no") }
            if let seek, seek.id != lastSeek {
                mpv_command_string(handle, "seek \(seek.seconds) absolute+exact")
                lastSeek = seek.id
            }
            if self.speed != speed && !accelerating { mpv_set_property_string(handle, "speed", String(speed)) }
            if self.paused != paused { mpv_set_property_string(handle, "pause", paused ? "yes" : "no") }
        }
        self.muted = muted
        self.speed = speed
        self.paused = paused
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !locked, presses.contains(where: { $0.type == .select }) {
            hold = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let handle = self.handle else { return }
                    self.accelerating = true
                    mpv_set_property_string(handle, "speed", "2.0")
                }
            }
        } else { super.pressesBegan(presses, with: event) }
    }

    private func endHold() -> Bool {
        hold?.invalidate()
        hold = nil
        let held = accelerating
        if held, let handle { mpv_set_property_string(handle, "speed", String(speed)) }
        accelerating = false
        return held
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        _ = endHold()
        super.pressesCancelled(presses, with: event)
    }

    private func readEvents() {
        guard let handle else { return }
        while let event = mpv_wait_event(handle, 0), event.pointee.event_id != MPV_EVENT_NONE {
            if event.pointee.event_id == MPV_EVENT_FILE_LOADED { loaded = true }
            if event.pointee.event_id == MPV_EVENT_END_FILE,
               let end = event.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                if end.pointee.reason == MPV_END_FILE_REASON_ERROR { fail(); return }
                if end.pointee.reason == MPV_END_FILE_REASON_EOF {
                    loaded = false
                    source.onEnd()
                    return
                }
            }
        }
        guard loaded else { return }
        var position = 0.0, duration = 0.0
        if mpv_get_property(handle, "time-pos", MPV_FORMAT_DOUBLE, &position) >= 0 {
            mpv_get_property(handle, "duration", MPV_FORMAT_DOUBLE, &duration)
            if position.isFinite && duration.isFinite { source.onProgress(position, duration) }
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard let handle, let press = presses.first else {
            super.pressesEnded(presses, with: event)
            return
        }
        if press.type == .select && endHold() { return }
        if locked && [.leftArrow, .rightArrow, .playPause].contains(press.type) { return }
        switch press.type {
        case .playPause: source.togglePause()
        case .select: source.controls()
        case .leftArrow: mpv_command_string(handle, "seek -10 relative")
        case .rightArrow: mpv_command_string(handle, "seek 10 relative")
        default: super.pressesEnded(presses, with: event)
        }
    }

    private func fail() {
        let callback = failed
        stop()
        DispatchQueue.main.async { callback?() }
    }

    func stop() {
        _ = endHold()
        failed = nil
        timer?.invalidate()
        timer = nil
        if let handle { mpv_terminate_destroy(handle) }
        handle = nil
    }
}
