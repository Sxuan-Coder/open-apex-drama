import SwiftUI

struct PlayerSeek {
    let id = UUID()
    let seconds: Double
}

private enum PlayerPanel: String {
    case speed = "播放倍速", quality = "清晰度", episodes = "选集", timer = "定时关闭", comments = "弹幕设置", share = "分享"
}

struct EpisodePlayer: View {
    private static let accent = Color(red: 1, green: 59 / 255, blue: 92 / 255)
    @Environment(\.dismiss) private var dismiss
    @State private var panel: PlayerPanel?
    @State private var idle = UUID()
    @State private var seeking: Double?
    @State private var seek: PlayerSeek?
    @State private var muted = false
    @FocusState private var focus: String?
    private let nextSeries: (() -> Void)?
    let series: Series
    let items: [Episode]
    @State private var episode: Episode
    @State private var candidates: [MediaModel.Candidate] = []
    @State private var model: MediaModel?
    @State private var request = UUID()
    @State private var streamID = UUID()
    @State private var error = ""
    @State private var position = 0.0
    @State private var duration = 0.0
    @State private var startPosition = 0.0
    @State private var lastSave = Date.distantPast
    @State private var ready = false
    @State private var locked = false
    @State private var controls = true
    @State private var paused = false
    @State private var stopped = false
    @State private var sleep = 0
    @State private var deadline: Date?
    @State private var comments: [Comment] = []
    @AppStorage("tvRate") private var rate = 1.0
    @AppStorage("tvHeight") private var height = 0
    @AppStorage("tvDanmaku") private var danmaku = false
    @AppStorage("tvDanmakuSize") private var textSize = 32.0
    @AppStorage("tvDanmakuMode") private var mode = "滚动"
    @AppStorage("tvDanmakuSeconds") private var displaySeconds = 5.0
    @EnvironmentObject private var library: WatchLibrary
    @Environment(\.scenePhase) private var phase

    init(series: Series, items: [Episode], start: Episode, nextSeries: (() -> Void)? = nil) {
        self.nextSeries = nextSeries
        self.series = series
        self.items = items
        _episode = State(initialValue: start)
    }

    var body: some View {
        ZStack {
            Color.black
            if stopped {
                Button("重新播放") { change(episode, resume: false) }
            } else if let candidate = candidates.first {
                let token = streamID
                ZStack {
                    MPVPlayer(url: candidate.url, key: candidate.key, position: startPosition, speed: rate,
                              paused: paused, onProgress: { seconds, length in
                        guard token == streamID else { return }
                        ready = true
                        position = max(0, seconds)
                        duration = max(0, length)
                        if Date().timeIntervalSince(lastSave) >= 5 { save() }
                    }, onEnd: {
                        guard token == streamID else { return }
                        position = max(position, duration); save()
                        if sleep == -1 { stop() } else { advance() }
                    }, failed: {
                        guard token == streamID else { return }
                        startPosition = position
                        streamID = UUID()
                        candidates.removeFirst()
                        if candidates.isEmpty { error = "所有播放地址均未能打开" }
                    }, controls: {
                        if locked { locked = false; reveal() } else if controls { hide() } else { reveal() }
                    }, togglePause: { paused.toggle(); reveal() }, muted: muted, seek: seek, locked: locked)
                    .id(streamID)
                    .disabled(panel != nil || controls || locked)
                    if danmaku { overlay.allowsHitTesting(false) }
                }
                if controls && panel == nil && !locked { chrome }
                if locked {
                    HStack {
                        control("解锁", "lock.fill") { locked = false; reveal() }
                        Spacer()
                    }.padding(.horizontal, 72)
                }
                if let panel { drawer(panel) }
            } else if !error.isEmpty {
                VStack { Text(error); Button("重新获取播放地址") { request = UUID() } }
            } else { ProgressView("正在获取第 \(episode.number) 集") }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onExitCommand {
            if panel != nil { closePanel() }
            else if seeking != nil { seeking = nil; idle = UUID() }
            else if locked { locked = false; reveal() }
            else { dismiss() }
        }
        .onChange(of: focus) { _ in idle = UUID() }
        .onChange(of: ready) { if $0 && controls { reveal() } }
        .task(id: idle) {
            guard ready, controls, !paused, !locked, panel == nil, seeking == nil else { return }
            do {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                try Task.checkCancellation()
                hide()
            } catch {}
        }.task(id: request) {
            error = ""; model = nil
            let record = library.document.history.first { $0.id == series.id && $0.lastEpisodeNumber == episode.number }
            if !stopped, let record, record.durationSeconds == 0 || record.progressSeconds < record.durationSeconds {
                startPosition = Double(record.progressSeconds)
            }
            do {
                let resolved = try await Catalog.load(MediaModel.self, "play", id: episode.id)
                guard !stopped else { return }
                model = resolved
                open(resolved)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }.task(id: danmaku ? episode.id : "") {
            comments = []
            guard danmaku else { return }
            do {
                let id = try jsonArgument(["series": series.id, "episode": episode.id])
                var cursor = "", visited = Set<String>()
                repeat {
                    visited.insert(cursor)
                    let page = try await Catalog.load(Page<Comment>.self, "comments", id: id, cursor: cursor)
                    comments += page.items ?? []
                    cursor = page.next
                } while !cursor.isEmpty && !visited.contains(cursor)
            } catch { /* Comments are optional. */ }
        }.task(id: deadline) {
            guard let deadline else { return }
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1_000_000_000))
                try Task.checkCancellation()
                stop()
            } catch {}
        }.onChange(of: phase) { phase in if phase != .active { save() } }
        .onDisappear { save(); streamID = UUID(); candidates = []; request = UUID() }
    }

    private var overlay: some View {
        GeometryReader { geo in
            let active = comments.filter { cue in
                let age = position - Double(cue.offsetMs) / 1000
                return age >= 0 && age < displaySeconds
            }.suffix(4)
            ForEach(Array(active.enumerated()), id: \.element.id) { index, cue in
                let fraction = (position - Double(cue.offsetMs) / 1000) / displaySeconds
                Text(cue.text).font(.system(size: textSize, weight: .semibold))
                    .foregroundStyle(.white).shadow(color: .black, radius: 3).lineLimit(1)
                    .position(x: mode == "滚动" ? geo.size.width * (1 - fraction) : geo.size.width / 2,
                              y: mode == "底部" ? geo.size.height - CGFloat(index + 1) * (textSize + 6) : CGFloat(index + 1) * (textSize + 6))
            }
        }
    }

    private func reveal() {
        controls = true
        idle = UUID()
        focus = "播放"
    }

    private func hide() {
        controls = false
        focus = nil
    }

    private func closePanel() {
        let previous = panel
        panel = nil
        focus = previous?.rawValue ?? "播放"
        idle = UUID()
    }

    private func control(_ title: String, _ icon: String, key: String? = nil,
                         active: Bool = false, action: @escaping () -> Void) -> some View {
        let id = key ?? title
        return Button {
            idle = UUID()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 28, weight: .medium))
                Text(title).font(.system(size: 19, weight: .medium)).lineLimit(1)
            }
            .frame(minWidth: 76, minHeight: 69)
            .foregroundStyle(focus == id ? Color.black : active ? Self.accent : .white)
            .padding(.horizontal, 5)
        }.buttonStyle(TileStyle(selected: active)).focused($focus, equals: id)
    }

    private var chrome: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.76), .clear, .black.opacity(0.88)],
                           startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    control("返回", "chevron.left") { dismiss() }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(series.title).font(.title3.bold()).lineLimit(1)
                        Text("第 \(episode.number) 集" + (candidates.first.map { $0.height > 0 ? "   ·   \($0.height)p" : "" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let nextSeries { control("换一部", "shuffle", action: nextSeries) }
                    control(sleep == 0 ? "定时关闭" : sleep == -1 ? "本集后关闭" : "\(sleep) 分钟", "moon.zzz", key: PlayerPanel.timer.rawValue) { panel = .timer }
                }
                HStack(alignment: .center) {
                    control("锁定", "lock.open") { locked = true; hide(); focus = "解锁" }
                    Spacer()
                    VStack(spacing: 12) {
                        control(danmaku ? "弹幕开" : "弹幕关", "captions.bubble", key: "弹幕", active: danmaku) { danmaku.toggle() }
                        control("弹幕设置", "slider.horizontal.3") { panel = .comments }
                        let favorite = library.document.favorites.contains { $0.id == series.id }
                        control(favorite ? "已收藏" : "收藏", favorite ? "star.fill" : "star", key: "收藏", active: favorite) { library.toggle(series) }
                        control("分享", "square.and.arrow.up") { panel = .share }
                    }
                }.frame(maxHeight: .infinity)
                VStack(spacing: 8) {
                    timeline
                    HStack(spacing: 16) {
                        control("上一集", "backward.end.fill") {
                            if let item = items.last(where: { $0.number < episode.number && $0.playable != false }) { change(item, resume: true) }
                        }.disabled(!items.contains { $0.number < episode.number && $0.playable != false })
                        control(paused ? "播放" : "暂停", paused ? "play.fill" : "pause.fill", key: "播放") { paused.toggle() }
                        control("下一集", "forward.end.fill") { advance() }
                            .disabled(!items.contains { $0.number > episode.number && $0.playable != false })
                        control(muted ? "取消静音" : "静音", muted ? "speaker.slash.fill" : "speaker.wave.2", key: "音量") { muted.toggle() }
                        Spacer()
                        control("\(rate.formatted())×", "speedometer", key: PlayerPanel.speed.rawValue) { panel = .speed }
                        control("清晰度", "tv") { panel = .quality }
                        control("选集", "square.grid.3x3") { panel = .episodes }
                        control("收起", "chevron.down") { hide() }
                    }
                }.padding(18).cinemaGlass(radius: 28)
            }.padding(.horizontal, 76).padding(.vertical, 48)
        }.foregroundStyle(.white)
        .onPlayPauseCommand { paused.toggle(); idle = UUID() }
    }

    private func clock(_ seconds: Double) -> String {
        let t = Int(max(0, seconds))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                         : String(format: "%02d:%02d", t / 60, t % 60)
    }

    private var timeline: some View {
        let shown = seeking ?? position
        let track = Button {
            if let seeking { seek = PlayerSeek(seconds: seeking); self.seeking = nil }
            else { seeking = position }
            idle = UUID()
        } label: {
            HStack(spacing: 22) {
                Text(clock(shown))
                GeometryReader { geo in
                    let width = geo.size.width * min(1, max(0, shown / max(1, duration)))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.32))
                        Capsule().fill(Self.accent).frame(width: width)
                        Circle().fill(.white).frame(width: 15, height: 15).offset(x: max(0, width - 8))
                    }.frame(height: 6).frame(maxHeight: .infinity)
                }
                Text(clock(duration))
            }.font(.system(size: 22).monospacedDigit()).padding(.horizontal, 14).frame(height: 48)
                .background(focus == "进度" ? .white.opacity(0.22) : .clear, in: Capsule())
        }.buttonStyle(.plain).focused($focus, equals: "进度").disabled(duration <= 0)
        return VStack(alignment: .leading, spacing: 0) {
            if focus == "进度" { Text(seeking == nil ? "按下选择键调整进度" : "左右调整 10 秒，再按选择键跳转").font(.caption) }
            track.onMoveCommand { direction in
                idle = UUID()
                switch direction {
                case .left, .right:
                    seeking = min(duration, max(0, shown + (direction == .right ? 10 : -10)))
                case .up:
                    seeking = nil
                    focus = "锁定"
                case .down:
                    seeking = nil
                    focus = "播放"
                default: break
                }
            }
        }
    }

    private func drawer(_ selection: PlayerPanel) -> some View {
        HStack {
            Spacer()
            VStack(alignment: .leading, spacing: 28) {
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(series.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(selection.rawValue).font(.title2.bold())
                    }
                    Spacer()
                    control("关闭", "xmark") { closePanel() }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch selection {
                        case .episodes:
                            ScrollViewReader { proxy in
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104))], spacing: 20) {
                                    ForEach(items) { item in
                                        Button { closePanel(); change(item, resume: true) } label: { Text("\(item.number)").padding(14).frame(maxWidth: .infinity) }
                                            .buttonStyle(TileStyle(selected: episode.id == item.id))
                                            .disabled(item.playable == false).id(item.id)
                                    }
                                }.padding(12).onAppear { proxy.scrollTo(episode.id, anchor: .center) }
                            }
                        case .speed:
                            ForEach([0.5, 0.75, 1, 1.25, 1.5, 2, 3], id: \.self) { value in
                                choice("\(value.formatted())×", selected: rate == value) {
                                    rate = value; library.settingsChanged(); closePanel()
                                }
                            }
                        case .quality:
                            ForEach([0] + Array(Set(model?.candidates.map(\.height).filter { $0 > 0 } ?? [])).sorted(by: >), id: \.self) { value in
                                choice(value == 0 ? "自动" : "\(value)p", selected: height == value) {
                                    closePanel()
                                    if height != value, let model { height = value; startPosition = position; open(model) }
                                }
                            }
                        case .timer:
                            ForEach([0, -1, 15, 30, 60, 90], id: \.self) { minutes in
                                choice(minutes == 0 ? "关闭" : minutes == -1 ? "播完本集" : "\(minutes) 分钟", selected: sleep == minutes) {
                                    sleep = minutes
                                    deadline = minutes > 0 ? Date().addingTimeInterval(Double(minutes * 60)) : nil
                                    closePanel()
                                }
                            }
                        case .comments:
                            Toggle("显示弹幕", isOn: $danmaku)
                            Picker("位置", selection: $mode) { ForEach(["滚动", "顶部", "底部"], id: \.self) { Text($0) } }
                            Picker("字号", selection: $textSize) { ForEach([24.0, 32, 42], id: \.self) { Text("\(Int($0))") } }
                            Picker("速度", selection: $displaySeconds) { Text("快").tag(3.0); Text("标准").tag(5.0); Text("慢").tag(8.0) }
                        case .share: ShareView(title: series.title)
                        }
                    }.padding(16)
                }
            }.padding(38).frame(width: 584).cinemaGlass(radius: 24).padding(24)
        }.onAppear { focus = "关闭" }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title); Spacer(); if selected { Image(systemName: "checkmark").foregroundStyle(Self.accent) } }.padding(18)
        }.buttonStyle(TileStyle(selected: selected))
    }

    private func open(_ model: MediaModel) {
        streamID = UUID()
        let all = model.candidates
        candidates = height == 0 ? all : all.filter { $0.height == height } + all.filter { $0.height != height }
        if candidates.isEmpty { error = model.keyUnavailable == true ? "未获取到本集的播放密钥" : "本集暂无可播格式" }
    }

    private func save() {
        guard ready else { return }
        library.record(series, episode, position: Int(position), duration: Int(duration))
        lastSave = Date()
    }

    private func change(_ item: Episode, resume: Bool) {
        save()
        ready = false; paused = false; stopped = false; panel = nil; seeking = nil
        streamID = UUID(); candidates = []; model = nil; position = 0; duration = 0
        startPosition = 0; lastSave = .distantPast
        episode = item; request = UUID(); seek = nil; reveal()
        if !resume { library.record(series, item, position: 0, duration: 0) }
    }

    private func advance() {
        if let next = items.first(where: { $0.number > episode.number && $0.playable != false }) { change(next, resume: true) }
        else { stop() }
    }

    private func stop() {
        save(); ready = false; streamID = UUID(); candidates = []; stopped = true
        panel = nil; seeking = nil; sleep = 0; deadline = nil
    }
}
