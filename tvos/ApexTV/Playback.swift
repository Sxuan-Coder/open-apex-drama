import SwiftUI

struct EpisodePlayer: View {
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
    @State private var controls = false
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

    init(series: Series, items: [Episode], start: Episode) {
        self.series = series
        self.items = items
        _episode = State(initialValue: start)
    }

    var body: some View {
        VStack {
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
                    }, controls: { if !locked { controls.toggle() } }, togglePause: { paused.toggle() }, locked: locked)
                    .id(streamID)
                    if danmaku { overlay.allowsHitTesting(false) }
                }
                if locked { Button("解锁控制栏") { locked = false; controls = true } }
                else if controls { buttons } else {
                    Button("第 \(episode.number) 集 · 播放设置") { controls = true }
                }
            } else if !error.isEmpty {
                Text(error)
                Button("重新获取播放地址") { request = UUID() }
            } else { ProgressView("正在获取第 \(episode.number) 集") }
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

    private var buttons: some View {
        VStack {
            Text("\(series.title) · 第 \(episode.number) 集 · \(Int(position)) / \(Int(duration)) 秒")
            HStack {
                Button(paused ? "继续" : "暂停") { paused.toggle() }
                Button("选集与设置") { settings = true }
                Button("下一集") { advance() }
                Button("锁定") { locked = true; controls = false }
                Button("收起") { controls = false }
            }
        }.sheet(isPresented: $settings) { settingsView }
    }
    @State private var settings = false
    private var settingsView: some View {
        List {
            Button("返回播放") { settings = false }
            Picker("倍速", selection: Binding(get: { rate }, set: { rate = $0; library.settingsChanged() })) {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2, 3], id: \.self) { Text("\($0.formatted())×") }
            }
            Picker("清晰度", selection: $height) {
                Text("自动").tag(0)
                ForEach(Array(Set(model?.candidates.map(\.height).filter { $0 > 0 } ?? [])).sorted(by: >), id: \.self) { Text("\($0)p") }
            }.onChange(of: height) { _ in if let model { startPosition = position; open(model) } }
            Picker("定时关闭", selection: $sleep) {
                Text("关闭").tag(0); Text("播完本集").tag(-1)
                ForEach([15, 30, 60, 90], id: \.self) { Text("\($0) 分钟") }
            }.onChange(of: sleep) { minutes in deadline = minutes > 0 ? Date().addingTimeInterval(Double(minutes * 60)) : nil }
            Toggle("显示弹幕", isOn: $danmaku)
            if danmaku {
                Picker("弹幕位置", selection: $mode) { ForEach(["滚动", "顶部", "底部"], id: \.self) { Text($0) } }
                Picker("弹幕字号", selection: $textSize) { ForEach([24.0, 32, 42], id: \.self) { Text("\(Int($0))") } }
                Picker("弹幕速度", selection: $displaySeconds) { Text("快").tag(3.0); Text("标准").tag(5.0); Text("慢").tag(8.0) }
            }
            Section("选集") {
                ForEach(items) { item in
                    Button("第 \(item.number) 集") { settings = false; change(item, resume: true) }.disabled(item.playable == false)
                }
            }
        }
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
        ready = false; paused = false; stopped = false; settings = false
        streamID = UUID(); candidates = []; model = nil; position = 0; duration = 0
        startPosition = 0; lastSave = .distantPast
        episode = item; request = UUID()
        if !resume { library.record(series, item, position: 0, duration: 0) }
    }

    private func advance() {
        if let next = items.first(where: { $0.number > episode.number && $0.playable != false }) { change(next, resume: true) }
        else { stop() }
    }

    private func stop() {
        save(); ready = false; streamID = UUID(); candidates = []; stopped = true
        settings = false; sleep = 0; deadline = nil
    }
}
