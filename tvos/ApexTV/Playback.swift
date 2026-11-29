import SwiftUI

struct PlayerSeek {
    let id = UUID()
    let seconds: Double
}

private enum PlayerPanel: String {
    case speed = "播放倍速", quality = "清晰度", episodes = "选集", timer = "定时关闭", comments = "弹幕设置", share = "分享"
}

private struct TimelineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct EpisodePlayer: View {
    @ScaledMetric(relativeTo: .body) private var controlSize: CGFloat = 28
    @ScaledMetric(relativeTo: .subheadline) private var detailSize: CGFloat = 26

    @Environment(\.dismiss) private var dismiss
    @State private var panel: PlayerPanel?
    @State private var idle = UUID()
    @State private var seeking: Double?
    @State private var seek: PlayerSeek?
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
                Button { change(episode, resume: false) } label: { Pill(title: "重新播放", icon: "play.fill") }.buttonStyle(TileStyle())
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
                        if controls { hide() } else { reveal() }
                    }, togglePause: { paused.toggle(); reveal() }, seek: seek)
                    .id(streamID)
                    .disabled(panel != nil || controls)
                    if danmaku {
                        overlay
                            .padding(.top, controls ? 200 : 0)
                            .padding(.bottom, controls ? 208 : 0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                if controls { chrome }
            } else if !error.isEmpty {
                VStack { Text(error); Button { request = UUID() } label: { Pill(title: "重新获取播放地址", icon: "arrow.clockwise") }.buttonStyle(TileStyle()) }
            } else { ProgressView("正在获取第 \(episode.number) 集") }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onExitCommand {
            if panel != nil { closePanel() }
            else if seeking != nil { seeking = nil; idle = UUID() }
            else { dismiss() }
        }
        .onChange(of: focus) { _ in idle = UUID() }
        .onChange(of: ready) { if $0 && controls && panel == nil { idle = UUID(); if focus == nil { reveal() } } }
        .task(id: idle) {
            guard ready, controls, panel == nil, seeking == nil else { return }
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
        panel = nil
        controls = false
        focus = nil
    }

    private func togglePanel(_ target: PlayerPanel) {
        if panel == target { closePanel() } else { panel = target }
    }

    private func closePanel() {
        let previous = panel
        panel = nil
        focus = previous?.rawValue ?? "播放"
        idle = UUID()
    }

    private func control(_ title: String, _ icon: String, key: String? = nil,
                         active: Bool = false, rail: Bool = false, action: @escaping () -> Void) -> some View {
        let id = key ?? title
        return Button {
            idle = UUID()
            action()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .frame(width: rail ? 36 : nil)
                Text(title).lineLimit(1)
            }
            .font(.system(size: controlSize, weight: .semibold))
            .frame(width: rail ? 164 : nil, alignment: .leading)
            .padding(.horizontal, 20)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minHeight: 64)
        }
        .buttonStyle(TileStyle(selected: active))
        .focused($focus, equals: id)
    }

    private var chrome: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.54), .clear, .clear, .black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 16) {
                if let panel {
                    drawer(panel)
                        .id(panel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                } else {
                    HStack {
                        control("返回", "chevron.left") { dismiss() }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(series.title).font(.title2.weight(.semibold)).lineLimit(2)
                            Text("第 \(episode.number) 集" + (candidates.first.map { $0.height > 0 ? "  ·  \($0.height)p" : "" } ?? ""))
                                .font(.system(size: detailSize, weight: .medium)).foregroundStyle(.white.opacity(0.86))
                        }
                        Spacer()
                        if let nextSeries { control("换一部", "shuffle", action: nextSeries) }
                        control(sleep == 0 ? "定时关闭" : sleep == -1 ? "本集后关闭" : "\(sleep) 分钟", "moon.zzz", key: PlayerPanel.timer.rawValue) { panel = .timer }
                    }
                    HStack(alignment: .center) {
                        Spacer()
                        VStack(alignment: .trailing, spacing: 16) {
                            control("弹幕", danmaku ? "captions.bubble.fill" : "captions.bubble",
                                    key: PlayerPanel.comments.rawValue, rail: true) { panel = .comments }
                                .accessibilityValue(danmaku ? "已开启" : "已关闭")
                            let favorite = library.document.favorites.contains { $0.id == series.id }
                            control(favorite ? "已收藏" : "收藏", favorite ? "star.fill" : "star", key: "收藏", rail: true) {
                                library.toggle(series)
                            }
                            .accessibilityValue(favorite ? "已收藏" : "未收藏")
                            control("分享", "qrcode", rail: true) { panel = .share }
                        }
                    }.frame(maxHeight: .infinity)
                }
                VStack(spacing: 8) {
                    timeline
                    HStack(spacing: 16) {
                        control("上一集", "backward.end.fill") {
                            if let item = items.last(where: { $0.number < episode.number && $0.playable != false }) { change(item, resume: true) }
                        }.disabled(!items.contains { $0.number < episode.number && $0.playable != false })
                        control(paused ? "播放" : "暂停", paused ? "play.fill" : "pause.fill", key: "播放") { paused.toggle() }
                        control("下一集", "forward.end.fill") { advance() }
                            .disabled(!items.contains { $0.number > episode.number && $0.playable != false })
                        Spacer()
                        control("\(rate.formatted())×", "speedometer", key: PlayerPanel.speed.rawValue, active: panel == .speed) { togglePanel(.speed) }
                        control("清晰度", "tv", active: panel == .quality) { togglePanel(.quality) }
                        control("选集", "square.grid.3x3", active: panel == .episodes) { togglePanel(.episodes) }
                    }
                }.padding(.vertical, 6)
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
        let highlighted = focus == "进度"
        let thumb: CGFloat = highlighted ? 22 : 12
        let trackHeight: CGFloat = highlighted ? 8 : 5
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
                        Capsule().fill(.white.opacity(0.32)).frame(height: trackHeight)
                        Capsule().fill(.white).frame(width: width, height: trackHeight)
                        Circle().fill(.white).frame(width: thumb, height: thumb)
                            .shadow(color: .black.opacity(0.65), radius: 3)
                            .offset(x: max(0, min(width - thumb / 2, geo.size.width - thumb)))
                    }.frame(width: geo.size.width, height: thumb, alignment: .leading).frame(maxHeight: .infinity)
                }
                Text(clock(duration))
            }.font(.system(size: detailSize, weight: .medium).monospacedDigit()).padding(.horizontal, 14).frame(height: 48)
                .shadow(color: .black.opacity(0.7), radius: 2)
                .contentShape(Rectangle())
        }.buttonStyle(TimelineButtonStyle()).focused($focus, equals: "进度").disabled(duration <= 0)
        return VStack(alignment: .leading, spacing: 0) {
            if focus == "进度" { Text(seeking == nil ? "按下选择键调整进度" : "左右调整 10 秒，再按选择键跳转").font(.system(size: detailSize, weight: .medium)) }
            track.onMoveCommand { direction in
                idle = UUID()
                switch direction {
                case .left, .right:
                    seeking = min(duration, max(0, shown + (direction == .right ? 10 : -10)))
                case .up:
                    seeking = nil
                    focus = panel == .comments ? "弹幕开关" : (panel == nil ? "分享" : "关闭")
                case .down:
                    seeking = nil
                    focus = "播放"
                default: break
                }
            }
        }
    }

    private func drawer(_ selection: PlayerPanel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(selection.rawValue).font(.title3.weight(.semibold))
                Spacer()
                Button(action: closePanel) {
                    Label("关闭", systemImage: "xmark")
                        .font(.system(size: detailSize, weight: .medium))
                        .padding(.horizontal, 14)
                        .frame(minHeight: Cinema.optionHeight)
                }
                .buttonStyle(TileStyle())
                .focused($focus, equals: "关闭")
            }
            ViewThatFits(in: .vertical) {
                panelOptions(selection).fixedSize(horizontal: false, vertical: true)
                ScrollView { panelOptions(selection) }
            }
        }
        .padding(24)
        .frame(width: selection == .episodes ? 640 : (selection == .comments ? 560 : 490))
        .cinemaGlass(radius: 24)
        .focusSection()
        .onAppear { focus = selection == .comments ? "弹幕开关" : "关闭" }
        .onExitCommand { closePanel() }
    }

    private func panelOptions(_ selection: PlayerPanel) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            switch selection {
            case .episodes:
                ScrollViewReader { proxy in
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104))], spacing: 20) {
                        ForEach(items) { item in
                            Button { closePanel(); change(item, resume: true) } label: { EpisodeNumberLabel(number: item.number) }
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
                Button { danmaku.toggle() } label: {
                    HStack {
                        Label("显示弹幕", systemImage: "captions.bubble")
                        Spacer()
                        Text(danmaku ? "已开启" : "已关闭")
                    }
                    .font(.system(size: detailSize, weight: .medium))
                    .padding(.horizontal, 16).frame(minHeight: Cinema.optionHeight)
                }
                .buttonStyle(TileStyle(selected: danmaku))
                .focused($focus, equals: "弹幕开关")
                commentSetting("位置", ["滚动", "顶部", "底部"], selection: $mode) { $0 }
                commentSetting("字号", [24, 32, 42], selection: $textSize) { String(Int($0)) }
                commentSetting("时长", [3, 5, 8], selection: $displaySeconds) { "\(Int($0)) 秒" }
            case .share: ShareView(title: series.title)
            }
        }
        .font(.body.weight(.medium))
        .padding(selection == .comments ? 0 : 16)
    }

    private func commentSetting<Value: Hashable>(_ title: String, _ values: [Value], selection: Binding<Value>,
                                                  label: @escaping (Value) -> String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: detailSize)).frame(width: 76, alignment: .leading)
            ForEach(values, id: \.self) { value in
                let name = label(value)
                let key = title + name
                let current = selection.wrappedValue == value
                Button { selection.wrappedValue = value } label: {
                    HStack(spacing: 4) {
                        if current { Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)) }
                        Text(name).monospacedDigit()
                    }
                    .font(.system(size: detailSize, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: Cinema.optionHeight)
                }
                .buttonStyle(TileStyle(selected: current))
                .focused($focus, equals: key)
                .accessibilityLabel(title + "，" + name)
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title); Spacer(); if selected { Image(systemName: "checkmark") } }.font(.system(size: detailSize, weight: .medium)).padding(.horizontal, 16).frame(minHeight: Cinema.optionHeight)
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
