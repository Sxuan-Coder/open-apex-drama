import Foundation
import SwiftUI
import Security

// Field names and timestamp units match Flutter WatchSnapshot.
struct WatchEntry: Codable, Identifiable {
    var id: String { seriesId }
    let seriesId: String
    let title: String
    let category: String
    let kind: String
    let episodes: Int
    let coverColorsSeed: String
    let coverUrl: String?
    let lastEpisodeNumber: Int
    let lastEpisodeTitle: String
    let progressSeconds: Int
    let durationSeconds: Int
    let lastWatchAt: Int64

    var series: Series { Series(id: seriesId, title: title, coverUrl: coverUrl, episodeCount: episodes) }

    init(_ series: Series, episode: Episode?, position: Int, duration: Int) {
        seriesId = series.id
        title = series.title
        category = ""
        kind = "短剧"
        episodes = series.episodeCount ?? 0
        coverColorsSeed = series.id
        coverUrl = series.coverUrl
        lastEpisodeNumber = episode?.number ?? 1
        lastEpisodeTitle = episode?.title ?? ""
        progressSeconds = position
        durationSeconds = duration
        lastWatchAt = Int64(Date().timeIntervalSince1970 * 1000)
    }
}

struct WatchDocument: Codable {
    var app = "ApexDrama"
    var schema = 1
    var history: [WatchEntry] = []
    var favorites: [WatchEntry] = []
    var deletedHistory: [String: Int64] = [:]
    var deletedFavorites: [String: Int64] = [:]

    mutating func merge(_ other: Self) {
        deletedHistory.merge(other.deletedHistory, uniquingKeysWith: max)
        deletedFavorites.merge(other.deletedFavorites, uniquingKeysWith: max)
        let cutoff = Int64(Date().addingTimeInterval(-180 * 86400).timeIntervalSince1970 * 1000)
        deletedHistory = deletedHistory.filter { $0.value >= cutoff }
        deletedFavorites = deletedFavorites.filter { $0.value >= cutoff }
        history = Array(Self.combine(history + other.history, deleted: deletedHistory).prefix(100))
        favorites = Self.combine(favorites + other.favorites, deleted: deletedFavorites)
        for entry in history { deletedHistory.removeValue(forKey: entry.id) }
        for entry in favorites { deletedFavorites.removeValue(forKey: entry.id) }
    }

    private static func combine(_ entries: [WatchEntry], deleted: [String: Int64]) -> [WatchEntry] {
        var latest = [String: WatchEntry]()
        for entry in entries where entry.lastWatchAt >= (deleted[entry.id] ?? -1) {
            if latest[entry.id].map({ $0.lastWatchAt >= entry.lastWatchAt }) != true { latest[entry.id] = entry }
        }
        return latest.values.sorted { $0.lastWatchAt > $1.lastWatchAt }
    }
}

private enum DavPassword {
    static func query(_ directory: String, _ user: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ApexDrama.WebDAV",
         kSecAttrAccount as String: directory + "\n" + user]
    }
    static func read(_ directory: String, _ user: String) -> String {
        var q = query(directory, user)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    static func save(_ password: String, _ directory: String, _ user: String) throws {
        var q = query(directory, user)
        let data = [kSecValueData as String: Data(password.utf8)]
        var status = SecItemUpdate(q as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            q.merge(data) { _, new in new }
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TVError(message: "无法保存 WebDAV 密码（\(status)）") }
    }
}

@MainActor final class WatchLibrary: ObservableObject {
    private var scheduled: Task<Void, Never>?
    private var syncing = false
    private let defaults = UserDefaults.standard
    @Published private(set) var syncStatus = ""
    @Published private(set) var document: WatchDocument
    init() {
        document = UserDefaults.standard.data(forKey: "watchDocument").flatMap {
            try? JSONDecoder().decode(WatchDocument.self, from: $0)
        } ?? WatchDocument()
    }

    func record(_ series: Series, _ episode: Episode, position: Int, duration: Int) {
        document.history.removeAll { $0.id == series.id }
        document.history.insert(WatchEntry(series, episode: episode, position: position, duration: duration), at: 0)
        if document.history.count > 100 { document.history.removeLast(document.history.count - 100) }
        persist()
    }

    func removeHistory(_ id: String) {
        document.history.removeAll { $0.id == id }
        document.deletedHistory[id] = Int64(Date().timeIntervalSince1970 * 1000)
        persist()
    }

    func toggle(_ series: Series) {
        if document.favorites.contains(where: { $0.id == series.id }) {
            document.favorites.removeAll { $0.id == series.id }
            document.deletedFavorites[series.id] = Int64(Date().timeIntervalSince1970 * 1000)
        } else {
            document.favorites.insert(WatchEntry(series, episode: nil, position: 0, duration: 0), at: 0)
        }
        persist()
    }

    func schedule(foreground: Bool = false) {
        guard !syncing, scheduled == nil,
              let directory = defaults.string(forKey: "davDirectory"), !directory.isEmpty else { return }
        let mode = defaults.string(forKey: "davMode") ?? "手动"
        guard mode == "改动后" || (foreground && mode == "每天") else { return }
        let last = defaults.double(forKey: "davLastSync")
        let gap: Double = mode == "每天" ? 86400 : 120
        let delay = max(0, last + gap - Date().timeIntervalSince1970)
        if mode == "每天" && delay > 0 { return }
        scheduled = Task {
            defer { scheduled = nil }
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard defaults.string(forKey: "davMode") == mode, defaults.string(forKey: "davDirectory") == directory else { return }
                let user = defaults.string(forKey: "davUser") ?? ""
                try await sync(directory: directory, user: user, password: DavPassword.read(directory, user))
            } catch { syncStatus = error.localizedDescription }
        }
    }

    func settingsChanged() {
        defaults.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "davPrefsTime")
        schedule()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(document) { UserDefaults.standard.set(data, forKey: "watchDocument") }
        schedule()
    }

    func sync(directory: String, user: String, password: String) async throws {
        guard let base = URL(string: directory), ["https", "http"].contains(base.scheme),
              base.host != nil else { throw TVError(message: "请输入 WebDAV 目录的完整地址") }
        guard !syncing else { throw TVError(message: "已有同步任务正在运行") }
        syncing = true
        defer { syncing = false }
        var request = URLRequest(url: base.appendingPathComponent("watch-sync.json"))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if !user.isEmpty {
            let auth = Data("\(user):\(password)".utf8).base64EncodedString()
            request.setValue("Basic " + auth, forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var merged = document
        var original: [String: Any] = [:]
        switch http.statusCode {
        case 200:
            let cloud = try JSONDecoder().decode(WatchDocument.self, from: data)
            guard cloud.app == "ApexDrama", cloud.schema == 1 else { throw TVError(message: "云端文件格式不兼容") }
            original = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            merged.merge(cloud)
            if let etag = http.value(forHTTPHeaderField: "ETag") { request.setValue(etag, forHTTPHeaderField: "If-Match") }
        case 404, 409:
            request.setValue("*", forHTTPHeaderField: "If-None-Match")
        default: throw TVError(message: "读取失败（HTTP \(http.statusCode)）")
        }
        guard let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(merged)) as? [String: Any] else {
            throw TVError(message: "无法编码观看记录")
        }
        let cloudTime = (original["settingsUpdatedAt"] as? NSNumber)?.int64Value ?? 0
        let localTime = Int64(defaults.integer(forKey: "davPrefsTime"))
        var cloudSettings: [String: Any]?
        if localTime > cloudTime {
            original["settings"] = ["playbackRate": defaults.object(forKey: "tvRate") as? Double ?? 1,
                                     "nickname": defaults.string(forKey: "tvNickname") ?? "追剧人"]
            original["settingsUpdatedAt"] = localTime
        } else { cloudSettings = original["settings"] as? [String: Any] }
        original.merge(fields) { _, value in value }
        original["updatedAt"] = Int64(Date().timeIntervalSince1970 * 1000)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: original)
        func send(_ request: URLRequest) async throws -> Int {
            let (_, saved) = try await URLSession.shared.data(for: request)
            return (saved as? HTTPURLResponse)?.statusCode ?? 0
        }
        var status = try await send(request)
        if [404, 409].contains(status) {
            var create = URLRequest(url: base)
            create.httpMethod = "MKCOL"
            create.setValue(request.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
            let created = try await send(create)
            guard [200, 201, 400, 405].contains(created) else { throw TVError(message: "创建目录失败（HTTP \(created)）") }
            status = try await send(request)
        }
        guard (200..<300).contains(status) else { throw TVError(message: "写入失败（HTTP \(status)），请重试") }
        if let cloudSettings, defaults.integer(forKey: "davPrefsTime") == localTime {
            if let rate = cloudSettings["playbackRate"] as? Double, (0.25...4).contains(rate) { defaults.set(rate, forKey: "tvRate") }
            if let name = cloudSettings["nickname"] as? String, !name.isEmpty { defaults.set(name, forKey: "tvNickname") }
            defaults.set(cloudTime, forKey: "davPrefsTime")
        }
        defaults.set(Date().timeIntervalSince1970, forKey: "davLastSync")
        syncStatus = "同步完成"
        document.merge(merged)
        persist()
    }
}

struct ShelfView: View {
    @EnvironmentObject private var library: WatchLibrary
    @State private var history = true
    @State private var managing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                TVHeading(title: "我的片库")
                Spacer()
                Button { managing.toggle() } label: { Pill(title: managing ? "完成" : "管理", icon: managing ? "checkmark" : "pencil") }
                NavigationLink { SyncView() } label: { Pill(title: "同步设置", icon: "arrow.triangle.2.circlepath") }
            }.buttonStyle(TileStyle())
            .focusSection()
            HStack {
                Button { history = true } label: { Pill(title: "观看历史", icon: "clock") }.buttonStyle(TileStyle(selected: history))
                Button { history = false } label: { Pill(title: "我的收藏", icon: "star") }.buttonStyle(TileStyle(selected: !history))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
            let entries = history ? library.document.history : library.document.favorites
            if entries.isEmpty {
                VStack(spacing: 22) {
                    Image(systemName: history ? "clock" : "star").font(.system(size: 58)).foregroundStyle(Cinema.accent)
                    Text(history ? "还没有观看记录" : "还没有收藏的剧集").font(.title3)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Cinema.columns, alignment: .leading, spacing: 32) {
                        ForEach(entries) { entry in
                            let card = PosterCard(series: entry.series,
                                caption: history ? "第 \(entry.lastEpisodeNumber) 集 · \(entry.progressSeconds / 60):\(String(format: "%02d", entry.progressSeconds % 60))" : nil,
                                progress: history && entry.durationSeconds > 0 ? Double(entry.progressSeconds) / Double(entry.durationSeconds) : nil)
                            if managing {
                                Button {
                                    if history { library.removeHistory(entry.id) } else { library.toggle(entry.series) }
                                } label: { card.overlay(alignment: .topTrailing) {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.white, .red).padding(8)
                                } }.accessibilityLabel("移除" + entry.title)
                            } else {
                                NavigationLink { EpisodesView(series: entry.series) } label: { card }
                            }
                        }
                    }.buttonStyle(TileStyle()).padding(12)
                }
            }
        }
    }
}

private struct SyncView: View {
    @AppStorage("davDirectory") private var directory = ""
    @AppStorage("davUser") private var user = ""
    @State private var password = ""
    @AppStorage("davMode") private var mode = "手动"
    @AppStorage("tvNickname") private var nickname = "追剧人"
    @State private var message = ""
    @State private var busy = false
    @EnvironmentObject private var library: WatchLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                TVHeading(title: "同步设置")
                Spacer()
                TVAction(title: busy ? "正在同步" : "同步收藏与观看记录", icon: "arrow.triangle.2.circlepath") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await library.sync(directory: directory, user: user, password: password)
                            try DavPassword.save(password, directory, user)
                            message = "同步完成"
                        }
                        catch { message = error.localizedDescription }
                    }
                }.disabled(busy)
            }
            .focusSection()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("使用和手机相同的 WebDAV 目录，即可同步收藏与观看进度。")
                        .font(.system(size: 24)).foregroundStyle(.secondary)

                    Text("WebDAV 账户").font(.title3.bold())
                    HStack(alignment: .top, spacing: 24) {
                        field("目录地址") {
                            TextField("WebDAV 目录地址", text: $directory)
                                .textInputAutocapitalization(.never)
                        }
                        field("用户名") { TextField("用户名", text: $user) }
                        field("密码") { SecureField("密码", text: $password) }
                    }
                    .focusSection()

                    Text("个人偏好").font(.title3.bold())
                    HStack(alignment: .top, spacing: 24) {
                        field("昵称") {
                            TextField("昵称", text: Binding(get: { nickname }, set: { nickname = $0; library.settingsChanged() }))
                        }
                        field("同步方式") {
                            HStack(spacing: 12) {
                                ForEach(["手动", "每天", "改动后"], id: \.self) { option in
                                    Button { mode = option } label: {
                                        Pill(title: option, icon: mode == option ? "checkmark" : nil)
                                    }
                                    .buttonStyle(TileStyle(selected: mode == option))
                                    .accessibilityAddTraits(mode == option ? .isSelected : [])
                                }
                            }
                        }
                        Spacer().frame(maxWidth: .infinity)
                    }
                    .focusSection()

                    let status = message.isEmpty ? library.syncStatus : message
                    if !status.isEmpty { Text(status).font(.system(size: 24)).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        }
        .modifier(CinemaSurface())
        .task(id: directory + "\n" + user) { password = DavPassword.read(directory, user) }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 22)).foregroundStyle(.secondary)
            content().font(.system(size: 26))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
