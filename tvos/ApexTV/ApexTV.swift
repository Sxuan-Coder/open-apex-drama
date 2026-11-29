import SwiftUI
import CoreImage.CIFilterBuiltins

@main struct ApexTV: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var library = WatchLibrary()
    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack { LibraryView() }.tabItem { Text("首页") }
                NavigationStack { FeedView() }.tabItem { Text("看剧") }
                NavigationStack { CategoryView() }.tabItem { Text("分类") }
                NavigationStack { RankView() }.tabItem { Text("榜单") }
                NavigationStack { SearchView() }.tabItem { Text("搜索") }
                NavigationStack { ShelfView() }.tabItem { Text("我的") }
            }.environmentObject(library)
                .task { library.schedule(foreground: true) }
                .onChange(of: phase) { if $0 == .active { library.schedule(foreground: true) } }
        }
    }
}

struct LibraryView: View {
    @State private var channel = "推荐"
    @State private var refresh = 0
    @State private var day = 0
    private func date(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date() }
    private var dateKey: String {
        let c = Calendar(identifier: .gregorian).dateComponents([.day, .month, .year], from: date(day))
        return String(format: "%04d%02d%02d", c.year!, c.month!, c.day!)
    }
    var body: some View {
        VStack {
            HStack {
                Picker("频道", selection: $channel) {
                    ForEach(["推荐", "短剧", "漫剧", "电影", "最近更新"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                Button("换一换") { refresh += 1 }
            }
            if channel == "最近更新" {
                Picker("更新日期", selection: $day) {
                    ForEach(-7...7, id: \.self) { d in Text(d == 0 ? "今天" : date(d).formatted(.dateTime.month().day())) }
                }
            }
            SeriesGrid(operation: channel == "最近更新" ? "recent" : "discover",
                       argument: ["推荐": "", "最近更新": dateKey, "短剧": "真人剧"][channel] ?? channel)
                .id(refresh)
        }
    }
}

struct SearchView: View {
    @State private var query = ""
    @State private var submitted = ""
    @State private var suggestions: [Suggestion] = []
    private func search() { submitted = query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("按剧名搜索", text: $query).onSubmit(search)
                Button("搜索", action: search)
                if !submitted.isEmpty { Button("清除") { query = ""; submitted = "" } }
            }
            if !query.isEmpty, query != submitted, !suggestions.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(suggestions.prefix(6).enumerated()), id: \.offset) { _, item in
                            Button(item.text) { query = item.text; search() }
                        }
                    }.padding()
                }
            }
            Text(submitted.isEmpty ? "热搜榜" : "“\(submitted)”的搜索结果")
            SeriesGrid(operation: submitted.isEmpty ? "hot" : "search", argument: submitted)
        }.task(id: query) {
            suggestions = []
            guard !query.isEmpty, query != submitted else { return }
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                suggestions = try await Catalog.load([Suggestion].self, "suggest", id: query)
            } catch {}
        }
    }
}

struct CategoryView: View {
    @State private var rows: [FilterRow] = []
    @State private var selected: [String: [String]] = [:]
    @State private var error = ""
    @State private var attempt = 0
    var body: some View {
        VStack {
            if !rows.isEmpty {
                NavigationLink("筛选条件") {
                    List {
                        ForEach(rows, id: \.key) { row in
                            Section(row.name) {
                                ForEach(row.options, id: \.value) { option in
                                    let values = selected[row.key] ?? []
                                    let active = option.value.isEmpty ? values.isEmpty : values.contains(option.value)
                                    Button((active ? "✓ " : "") + option.name) {
                                        if option.value.isEmpty { selected[row.key] = nil }
                                        else if active { selected[row.key] = values.filter { $0 != option.value } }
                                        else { selected[row.key] = values + [option.value] }
                                    }
                                }
                            }
                        }
                    }.navigationTitle("分类筛选")
                }
            }
            if !error.isEmpty { Button("筛选加载失败，重试") { attempt += 1 } }
            SeriesGrid(operation: "filter", argument: (try? jsonArgument(selected.filter { !$0.value.isEmpty })) ?? "{}")
        }.task(id: attempt) {
            do { rows = try await Catalog.load([FilterRow].self, "filters"); error = "" }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct RankView: View {
    @State private var groups: [RankGroup] = []
    @State private var content = ""
    @State private var board = ""
    @State private var label = "排行榜"
    @State private var selecting = false
    var body: some View {
        VStack {
            Button(label + " · 切换榜单") { selecting = true }.disabled(groups.isEmpty)
            SeriesGrid(operation: "rank", argument: (try? jsonArgument(["content": content, "board": board])) ?? "") { page in
                if let contents = page.contents, !contents.isEmpty { groups = contents }
            }
        }.sheet(isPresented: $selecting) {
            List {
                ForEach(groups, id: \.id) { group in
                    Section(group.name) {
                        ForEach(group.boards ?? [], id: \.id) { choice in
                            Button(choice.name) {
                                content = group.id; board = choice.id; label = group.name + " · " + choice.name; selecting = false
                            }
                        }
                    }
                }
            }
        }
    }
}

struct SeriesGrid: View {
    let operation: String
    var argument = ""
    var received: (Page<Series>) -> Void = { _ in }
    var body: some View {
        PagedGrid(loader: { cursor in
            let page = try await Catalog.load(Page<Series>.self, operation, id: argument, cursor: cursor)
            received(page)
            return page
        }) { series in
            NavigationLink {
                EpisodesView(series: series)
            } label: {
                VStack(alignment: .leading) {
                    AsyncImage(url: series.coverUrl.flatMap(URL.init(string:))) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { Rectangle().fill(.quaternary).overlay(Image(systemName: "film")) }
                    .frame(width: 230, height: 280).clipped()
                    Text(series.title).lineLimit(2)
                    if let count = series.episodeCount, count > 0 { Text("共 \(count) 集").font(.caption) }
                }.frame(width: 230, alignment: .leading)
            }.buttonStyle(.card)
        }.id(operation + argument)
    }
}

func episodes(for series: Series) async throws -> [Episode] {
    var result = [Episode]()
    var ids = Set<String>()
    var visited = Set<String>()
    var cursor = ""
    repeat {
        visited.insert(cursor)
        let page = try await Catalog.load(Page<Episode>.self, "episodes", id: series.id, cursor: cursor)
        result += (page.items ?? []).filter { ids.insert($0.id).inserted }
        cursor = page.next
    } while !cursor.isEmpty && !visited.contains(cursor)
    return result.sorted { $0.number < $1.number }
}

struct EpisodesView: View {
    let series: Series
    @EnvironmentObject private var library: WatchLibrary
    @State private var items: [Episode] = []
    @State private var playing: Episode?
    @State private var detail: Series?
    @State private var seasons: [Album.Season] = []
    @State private var error = ""
    @State private var attempt = 0
    var body: some View {
        VStack(alignment: .leading) {
            if let synopsis = detail?.description ?? series.description { Text(synopsis).lineLimit(3) }
            HStack {
                Button(library.document.favorites.contains { $0.id == series.id } ? "取消收藏" : "收藏") {
                    library.toggle(detail ?? series)
                }
                if let record = library.document.history.first(where: { $0.id == series.id }),
                   let episode = items.first(where: { $0.number == record.lastEpisodeNumber && $0.playable != false }) {
                    Button("继续观看 · 第 \(episode.number) 集") { playing = episode }
                }
                NavigationLink("分享") { ShareView(title: series.title) }
                if seasons.count > 1 {
                    NavigationLink("切换季") {
                        List(seasons, id: \.seriesId) { season in
                            NavigationLink(season.title ?? "第 \(season.index ?? 1) 季") {
                                EpisodesView(series: Series(id: season.seriesId, title: season.title ?? series.title, coverUrl: nil, episodeCount: nil))
                            }
                        }
                    }
                }
            }
            if !error.isEmpty { Text(error); Button("重试") { attempt += 1 } }
            else if items.isEmpty { ProgressView("正在加载剧集") }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: 30) {
                    ForEach(items) { episode in
                        Button("第 \(episode.number) 集") { playing = episode }.disabled(episode.playable == false)
                    }
                }.padding()
            }
        }.navigationTitle(series.title)
        .fullScreenCover(item: $playing) { episode in
            EpisodePlayer(series: detail ?? series, items: items, start: episode)
        }
        .task(id: attempt) {
            error = ""
            do {
                items = try await episodes(for: series)
                if items.isEmpty { error = "暂无分集" }
            } catch { self.error = error.localizedDescription }
        }.task {
            detail = try? await Catalog.load(Series.self, "detail", id: series.id)
            if detail?.isMultiSeason == true {
                seasons = (try? await Catalog.load(Album.self, "seasons", id: series.id))?.seasons ?? []
            }
        }
    }
}

struct ShareView: View {
    let title: String
    var body: some View {
        VStack(spacing: 30) {
            Text("推荐《" + title + "》")
            let filter = CIFilter.qrCodeGenerator()
            let image: CGImage? = {
                filter.message = Data("我在用 ApexDrama 看《\(title)》 · https://github.com/Sxuan-Coder/open-apex-drama".utf8)
                guard let output = filter.outputImage else { return nil }
                return CIContext().createCGImage(output, from: output.extent)
            }()
            if let image {
                Image(decorative: image, scale: 1).interpolation(.none).resizable()
                    .frame(width: 360, height: 360).padding(30).background(.white)
            }
            Text("用手机扫描，获取剧名和项目地址")
        }
    }
}

struct FeedView: View {
    @State private var queue: [Series] = []
    @State private var cursor = ""
    @State private var seen = Set<String>()
    @State private var current: Series?
    @State private var presenting = false
    @State private var replaceOnDismiss = false
    @State private var items: [Episode] = []
    @State private var attempt = 0
    @State private var error = ""
    var body: some View {
        VStack {
            if let current {
                Text(current.title)
                Button("继续观看") { presenting = true }
            } else if error.isEmpty { ProgressView() }
            if !error.isEmpty { Text(error) }
            Button("换一部") { attempt += 1 }
        }.fullScreenCover(isPresented: $presenting, onDismiss: {
            if replaceOnDismiss { replaceOnDismiss = false; attempt += 1 }
        }) {
            if let current, let first = items.first(where: { $0.playable != false }) {
                EpisodePlayer(series: current, items: items, start: first) {
                    replaceOnDismiss = true
                    presenting = false
                }
            }
        }.task(id: attempt) {
            error = ""; current = nil
            do {
                if queue.isEmpty {
                    let page = try await Catalog.load(Page<Series>.self, "discover", cursor: cursor)
                    queue = (page.items ?? []).filter { seen.insert($0.id).inserted }
                    cursor = page.next
                }
                guard !queue.isEmpty else { seen.removeAll(); throw TVError(message: "暂无新推荐") }
                let series = queue.removeFirst()
                items = try await episodes(for: series)
                guard items.contains(where: { $0.playable != false }) else { throw TVError(message: "本剧暂无可播放分集") }
                current = series
                presenting = true
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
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
