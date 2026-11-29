import SwiftUI
import AVKit

@main
struct ApexTV: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack { LibraryView() }
        }
    }
}

struct LibraryView: View {
    @State private var query = ""
    @State private var submitted = ""

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("搜索短剧", text: $query)
                    .onSubmit { submitted = query.trimmingCharacters(in: .whitespacesAndNewlines) }
                Button("搜索") { submitted = query.trimmingCharacters(in: .whitespacesAndNewlines) }
                if !submitted.isEmpty {
                    Button("返回推荐") { query = ""; submitted = "" }
                }
            }
            PagedGrid(loader: { cursor in
                try await Catalog.load(Page<Series>.self, submitted.isEmpty ? "discover" : "search",
                                       id: submitted, cursor: cursor)
            }) { series in
                NavigationLink {
                    EpisodesView(series: series)
                } label: {
                    VStack(alignment: .leading) {
                        AsyncImage(url: series.coverUrl.flatMap(URL.init(string:))) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Rectangle().fill(.quaternary).overlay(Image(systemName: "film"))
                        }
                        .frame(width: 230, height: 280).clipped()
                        Text(series.title).lineLimit(2)
                        if let count = series.episodeCount, count > 0 {
                            Text("共 \(count) 集").font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(width: 230, alignment: .leading)
                }.buttonStyle(.card)
            }.id(submitted)
        }
        .navigationTitle(submitted.isEmpty ? "ApexDrama · 推荐" : "“\(submitted)”的搜索结果")
    }
}

struct EpisodesView: View {
    let series: Series
    var body: some View {
        PagedGrid(loader: { cursor in
            try await Catalog.load(Page<Episode>.self, "episodes", id: series.id, cursor: cursor)
        }) { episode in
            NavigationLink {
                EpisodePlayer(episode: episode)
            } label: {
                VStack {
                    Text("第 \(episode.number) 集")
                    if episode.playable == false { Text("暂不可播").font(.caption) }
                }
            }.disabled(episode.playable == false)
        }.navigationTitle(series.title)
    }
}

struct PagedGrid<Item: Identifiable & Decodable, Cell: View>: View {
    let loader: (String) async throws -> Page<Item>
    @ViewBuilder let cell: (Item) -> Cell
    @State private var items: [Item] = []
    @State private var cursor = ""
    @State private var exhausted = false
    @State private var visited = Set<String>()
    @State private var busy = true
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 275), spacing: 48)], spacing: 55) {
                ForEach(items, content: cell)
            }.padding(40)
            if busy {
                ProgressView("加载中")
            } else if let error {
                Text(error)
                Button("重试") { busy = true; attempt += 1 }
            } else if !exhausted {
                Button("加载更多") { busy = true; attempt += 1 }
            } else if items.isEmpty {
                Text("没有找到内容")
            }
        }.task(id: attempt) {
            guard busy else { return }
            do {
                let page = try await loader(cursor)
                try Task.checkCancellation()
                var known = Set(items.map(\.id))
                items += (page.items ?? []).filter { known.insert($0.id).inserted }
                visited.insert(cursor)
                exhausted = page.next.isEmpty || visited.contains(page.next)
                cursor = page.next
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

struct EpisodePlayer: View {
    let episode: Episode
    @State private var player: AVPlayer?
    @State private var observation: NSKeyValueObservation?
    @State private var error: String?
    @State private var attempt = 0
    @State private var session = UUID()

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player).ignoresSafeArea()
            } else if let error {
                VStack {
                    Text(error)
                    Button("重新获取播放地址") { self.error = nil; attempt += 1 }
                }
            } else {
                ProgressView("正在获取第 \(episode.number) 集")
            }
        }.task(id: attempt) {
            let token = UUID()
            session = token
            do {
                let model = try await Catalog.load(MediaModel.self, "play", id: episode.id)
                try Task.checkCancellation()
                guard !model.urls.isEmpty else {
                    throw TVError(message: "这集暂无 Apple TV 可播放的媒体格式")
                }
                open(model.urls[...], session: token)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }.onDisappear {
            session = UUID()
            observation = nil
            player?.pause()
            player = nil
        }
    }

    private func open(_ urls: ArraySlice<URL>, session token: UUID) {
        guard session == token else { return }
        guard let url = urls.first else {
            player = nil
            error = "所有播放地址均未能打开，请重试"
            return
        }
        let item = AVPlayerItem(url: url)
        let nextPlayer = AVPlayer(playerItem: item)
        observation = item.observe(\.status, options: [.initial, .new]) { item, _ in
            if item.status == .failed {
                DispatchQueue.main.async {
                    guard session == token, player?.currentItem === item else { return }
                    open(urls.dropFirst(), session: token)
                }
            }
        }
        player = nextPlayer
        nextPlayer.play()
    }
}
