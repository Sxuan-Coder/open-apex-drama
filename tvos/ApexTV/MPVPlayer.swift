import AVFAudio
import Libmpv
import SwiftUI
import UIKit

/// A new controller owns each open attempt. mpv never shares demuxer state between episodes.
struct MPVPlayer: UIViewControllerRepresentable {
    let url: URL
    let key: String
    let failed: () -> Void

    func makeUIViewController(context: Context) -> MPVController {
        MPVController(url: url, key: key, failed: failed)
    }

    func updateUIViewController(_ controller: MPVController, context: Context) {}

    static func dismantleUIViewController(_ controller: MPVController, coordinator: ()) {
        controller.stop()
    }
}

private final class VideoSurface: UIView {
    override var canBecomeFocused: Bool { true }
    override class var layerClass: AnyClass { CAMetalLayer.self }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale
        (layer as? CAMetalLayer)?.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
}

final class MPVController: UIViewController {
    private let url: URL
    private var key: String
    private var failed: (() -> Void)?
    private var handle: OpaquePointer?
    private var timer: Timer?
    private var started = false

    init(url: URL, key: String, failed: @escaping () -> Void) {
        self.url = url
        self.key = key
        self.failed = failed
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
        var layerAddress = Int64(Int(bitPattern: Unmanaged.passUnretained(view.layer).toOpaque()))
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &layerAddress) >= 0,
              mpv_set_option_string(mpv, "vo", "gpu-next") >= 0,
              mpv_set_option_string(mpv, "gpu-api", "vulkan") >= 0,
              mpv_set_option_string(mpv, "gpu-context", "moltenvk") >= 0,
              mpv_set_option_string(mpv, "hwdec", "auto-safe") >= 0,
              mpv_set_option_string(mpv, "keep-open", "yes") >= 0,
              mpv_set_option_string(mpv, "demuxer-lavf-o", "decryption_key=" + key) >= 0,
              mpv_initialize(mpv) >= 0 else { fail(); return }
        key = ""
        let rc = url.absoluteString.withCString { address in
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

    private func readEvents() {
        guard let handle else { return }
        while let event = mpv_wait_event(handle, 0), event.pointee.event_id != MPV_EVENT_NONE {
            if event.pointee.event_id == MPV_EVENT_END_FILE,
               let end = event.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self),
               end.pointee.reason == MPV_END_FILE_REASON_ERROR {
                fail()
                return
            }
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard let handle, let press = presses.first else {
            super.pressesEnded(presses, with: event)
            return
        }
        switch press.type {
        case .playPause, .select: mpv_command_string(handle, "cycle pause")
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
        failed = nil
        timer?.invalidate()
        timer = nil
        if let handle { mpv_terminate_destroy(handle) }
        handle = nil
    }
}
