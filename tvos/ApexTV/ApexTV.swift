import SwiftUI
import CoreImage.CIFilterBuiltins

@main struct ApexTV: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var library = WatchLibrary()
    var body: some Scene {
        WindowGroup {
            NavigationStack { MainMenu() }
                .preferredColorScheme(.dark).environmentObject(library)
                .task { library.schedule(foreground: true) }
                .onChange(of: phase) { if $0 == .active { library.schedule(foreground: true) } }
        }
    }
}

private enum Destination: String, CaseIterable {
    case home = "首页", feed = "看剧", categories = "分类", ranking = "榜单", search = "搜索", shelf = "我的"
    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .feed: "play.rectangle.fill"
        case .categories: "square.grid.2x2.fill"
        case .ranking: "chart.bar.fill"
        case .search: "magnifyingglass"
        case .shelf: "rectangle.stack.fill"
        }
    }
}

private struct MainMenu: View {
    @State private var selection = Destination.home
    @State private var showingMenu = false
    @FocusState private var focusedChannel: String?
    @FocusState private var menuFocus: Destination?
    @Namespace private var navigationScope
    @Environment(\.resetFocus) private var resetFocus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func closeMenu() {
        showingMenu = false
        resetFocus(in: navigationScope)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            VStack {
                switch selection {
                case .home: LibraryView(focusedChannel: $focusedChannel)
                case .feed: FeedView()
                case .categories: CategoryView()
                case .ranking: RankView()
                case .search: SearchView()
                case .shelf: ShelfView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.openTVMenu, { showingMenu = true })
            .onMoveCommand(perform: focusedChannel == nil || focusedChannel == LibraryView.channels.first ? { direction in
                if direction == .left { showingMenu = true }
            } : nil)
            .prefersDefaultFocus(!showingMenu, in: navigationScope)
            .disabled(showingMenu)
            .accessibilityHidden(showingMenu)

            if showingMenu {
                Color.black.opacity(0.28).ignoresSafeArea().allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 10) {
                    Label("ApexDrama", systemImage: "play.fill")
                        .font(.system(size: 28, weight: .bold)).padding(16)
                    ForEach(Destination.allCases, id: \.self) { item in
                        Button {
                            selection = item
                            closeMenu()
                        } label: {
                            Label(item.rawValue, systemImage: item.symbol)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16).font(.system(size: 26, weight: .semibold))
                        }
                        .buttonStyle(TileStyle(selected: selection == item, quiet: true))
                        .focused($menuFocus, equals: item)
                    }
                }
                .padding(18).frame(width: 274).cinemaGlass(radius: 32)
                .onAppear { menuFocus = selection }
                .onMoveCommand { if $0 == .right { closeMenu() } }
                .onExitCommand { closeMenu() }
                .transition(.move(edge: .leading).combined(with: .opacity))

            }
        }
        .focusScope(navigationScope)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showingMenu)
        .modifier(CinemaSurface())
    }
}

struct LibraryView: View {
    static let channels = ["推荐", "短剧", "漫剧", "电影", "最近更新"]
    let focusedChannel: FocusState<String?>.Binding
    @Namespace private var channelSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var channel = "推荐"
    @State private var refresh = 0
    @State private var day = 0
    private func date(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date() }
    private var dateKey: String {
        let c = Calendar(identifier: .gregorian).dateComponents([.day, .month, .year], from: date(day))
        return String(format: "%04d%02d%02d", c.year!, c.month!, c.day!)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                NavigationHeading(title: "首页")
                Spacer()
                Button { refresh += 1 } label: { Pill(title: "换一换", icon: "arrow.clockwise") }.buttonStyle(TileStyle(quiet: true))
            }
            HStack(spacing: 4) {
                ForEach(Self.channels, id: \.self) { item in
                    Button { channel = item } label: {
                        Pill(title: item)
                            .background {
                                if channel == item {
                                    Capsule().fill(.white.opacity(0.22))
                                        .matchedGeometryEffect(id: "channel", in: channelSelection)
                                }
                            }
                    }
                    .buttonStyle(TileStyle(radius: 44, quiet: true))
                    .focused(focusedChannel, equals: item)
                    .accessibilityAddTraits(channel == item ? .isSelected : [])
                }
            }
            .padding(6)
            .cinemaGlass(radius: 44)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: channel)
            if channel == "最近更新" {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(-7...7, id: \.self) { d in
                                Button { day = d } label: {
                                    Pill(title: d == 0 ? "今天" : date(d).formatted(.dateTime.month().day()))
                                }.buttonStyle(TileStyle(selected: day == d)).id(d)
                            }
                        }.padding(8)
                    }.onAppear { proxy.scrollTo(day, anchor: .center) }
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
        VStack(alignment: .leading, spacing: 22) {
            NavigationHeading(title: "搜索")
            HStack(spacing: 18) {
                Image(systemName: "magnifyingglass").foregroundStyle(Cinema.accent)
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
            Text(submitted.isEmpty ? "热搜榜" : "“\(submitted)”的搜索结果").font(.title3.bold())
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
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                NavigationHeading(title: "分类")
                Spacer()
                if !rows.isEmpty {
                NavigationLink {
                    ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        TVHeading(title: "分类筛选")
                        ForEach(rows, id: \.key) { row in
                            VStack(alignment: .leading, spacing: 16) {
                                Text(row.name).font(.title3.bold())
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 20)], spacing: 16) {
                                ForEach(row.options, id: \.value) { option in
                                    let values = selected[row.key] ?? []
                                    let active = option.value.isEmpty ? values.isEmpty : values.contains(option.value)
                                    Button {
                                        if option.value.isEmpty { selected[row.key] = nil }
                                        else if active { selected[row.key] = values.filter { $0 != option.value } }
                                        else { selected[row.key] = values + [option.value] }
                                    } label: { Pill(title: option.name, icon: active ? "checkmark" : nil).frame(maxWidth: .infinity) }.buttonStyle(TileStyle(selected: active))
                                }
                                }
                            }
                        }
                    }.padding(18)
                    }.modifier(CinemaSurface())
                } label: { Pill(title: "筛选条件", icon: "slider.horizontal.3") }.buttonStyle(TileStyle())
                }
            }
            let tags = rows.flatMap { row in row.options.filter { selected[row.key]?.contains($0.value) == true }.map(\.name) }
            if !tags.isEmpty {
                HStack { Text(tags.joined(separator: "  ·  ")).lineLimit(1); Button("清除筛选") { selected = [:] } }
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
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                NavigationHeading(title: label)
                Spacer()
                Button { selecting = true } label: { Pill(title: "切换榜单", icon: "list.bullet") }
                    .buttonStyle(TileStyle()).disabled(groups.isEmpty)
            }
            SeriesGrid(operation: "rank", argument: (try? jsonArgument(["content": content, "board": board])) ?? "") { page in
                if let contents = page.contents, !contents.isEmpty { groups = contents }
            }
        }.sheet(isPresented: $selecting) {
            ScrollView { VStack(alignment: .leading, spacing: 26) {
                TVHeading(title: "选择榜单")
                ForEach(groups, id: \.id) { group in
                    VStack(alignment: .leading) {
                        Text(group.name).font(.title3.bold())
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250))], spacing: 20) {
                        ForEach(group.boards ?? [], id: \.id) { choice in
                            Button {
                                content = group.id; board = choice.id; label = group.name + " · " + choice.name; selecting = false
                            } label: { Pill(title: choice.name).frame(maxWidth: .infinity) }.buttonStyle(TileStyle(selected: board == choice.id && content == group.id))
                        }
                        }
                    }
                }
            }.padding(60) }.modifier(CinemaSurface())
        }
    }
}

struct SeriesGrid: View {
    let operation: String
    var argument = ""
    var received: (Page<Series>) -> Void = { _ in }
    var body: some View {
        CataloguePage(operation: operation, argument: argument, received: received)
            .id(operation + argument)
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
    @State private var group = 0
    @State private var choosingRange = false
    private func rangeLabel(_ index: Int) -> String {
        "\(items[index * 50].number) – \(items[min(items.count, (index + 1) * 50) - 1].number) 集"
    }
    private var record: WatchEntry? { library.document.history.first { $0.id == series.id } }
    private var start: Episode? {
        items.first { $0.number == record?.lastEpisodeNumber && $0.playable != false } ?? items.first { $0.playable != false }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Spotlight(series: detail ?? series, height: 408) {
                    HStack(spacing: 14) {
                        if let start {
                            Button { playing = start } label: {
                                Pill(title: record == nil ? "立即播放" : "继续第 \(start.number) 集", icon: "play.fill")
                            }.buttonStyle(TileStyle(selected: true))
                        }
                        let saved = library.document.favorites.contains { $0.id == series.id }
                        Button { library.toggle(detail ?? series) } label: {
                            Pill(title: saved ? "已收藏" : "收藏", icon: saved ? "star.fill" : "star")
                        }.buttonStyle(TileStyle(selected: saved))
                        NavigationLink { ShareView(title: series.title).frame(maxWidth: .infinity, maxHeight: .infinity).modifier(CinemaSurface()) } label: {
                            Pill(title: "分享", icon: "square.and.arrow.up")
                        }.buttonStyle(TileStyle())
                    }
                }
                if seasons.count > 1 {
                    Text("系列剧集").font(.title3.bold())
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(seasons, id: \.seriesId) { season in
                                NavigationLink {
                                    EpisodesView(series: Series(id: season.seriesId, title: season.title ?? series.title, coverUrl: nil, episodeCount: nil))
                                } label: { Pill(title: season.title ?? "第 \(season.index ?? 1) 季") }
                                .buttonStyle(TileStyle(selected: season.seriesId == series.id))
                            }
                        }.padding(8)
                    }
                }
                HStack {
                    Text("选集").font(.title2.bold())
                    Spacer()
                    if items.count > 50 {
                        Button { choosingRange = true } label: { Pill(title: rangeLabel(group), icon: "square.grid.3x3") }
                            .buttonStyle(TileStyle())
                            .sheet(isPresented: $choosingRange) {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 30) {
                                        TVHeading(title: "集数范围")
                                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 20)], spacing: 20) {
                                            ForEach(0..<((items.count + 49) / 50), id: \.self) { i in
                                                Button { group = i; choosingRange = false } label: {
                                                    Pill(title: rangeLabel(i)).frame(maxWidth: .infinity)
                                                }.buttonStyle(TileStyle(selected: group == i))
                                            }
                                        }
                                    }.padding(52)
                                }.modifier(CinemaSurface())
                            }
                    }
                }
                if !error.isEmpty { Text(error); Button("重试") { attempt += 1 } }
                else if items.isEmpty { ProgressView("正在加载剧集") }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)], spacing: 16) {
                    ForEach(Array(items.dropFirst(min(group * 50, items.count)).prefix(50))) { episode in
                        Button { playing = episode } label: {
                            Text("\(episode.number)").font(.system(size: 30, weight: .semibold)).monospacedDigit()
                                .padding(16).frame(maxWidth: .infinity)
                        }.buttonStyle(TileStyle(selected: record?.lastEpisodeNumber == episode.number))
                            .disabled(episode.playable == false).accessibilityLabel("第 \(episode.number) 集")
                    }
                }
            }.padding(18)
        }.modifier(CinemaSurface())
        .fullScreenCover(item: $playing) { episode in
            EpisodePlayer(series: detail ?? series, items: items, start: episode)
        }
        .task(id: attempt) {
            error = ""
            do {
                items = try await episodes(for: series)
                if let index = items.firstIndex(where: { $0.number == record?.lastEpisodeNumber }) { group = index / 50 }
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
            Text(title).font(.title2.bold()).multilineTextAlignment(.center).lineLimit(2)
            let filter = CIFilter.qrCodeGenerator()
            let image: CGImage? = {
                filter.message = Data("我在用 ApexDrama 看《\(title)》 · https://github.com/Sxuan-Coder/open-apex-drama".utf8)
                guard let output = filter.outputImage else { return nil }
                return CIContext().createCGImage(output, from: output.extent)
            }()
            if let image {
                Image(decorative: image, scale: 1).interpolation(.none).resizable()
                    .frame(width: 300, height: 300).padding(28).background(.white, in: RoundedRectangle(cornerRadius: 20))
            }
            Label("手机扫码分享剧集", systemImage: "qrcode.viewfinder").font(.headline).foregroundStyle(.secondary)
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
        VStack(alignment: .leading, spacing: 28) {
            NavigationHeading(title: "看剧")
            if let current {
                Spotlight(series: current, height: 530) {
                    HStack {
                        Button { presenting = true } label: { Pill(title: "继续观看", icon: "play.fill") }
                        Button { attempt += 1 } label: { Pill(title: "换一部", icon: "shuffle") }
                    }.buttonStyle(TileStyle())
                }
            } else if error.isEmpty { ProgressView("正在加载推荐") }
            if !error.isEmpty {
                Text(error)
                Button { attempt += 1 } label: { Pill(title: "换一部", icon: "shuffle") }.buttonStyle(TileStyle())
            }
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
private struct CataloguePage: View {
    let operation: String
    let argument: String
    let received: (Page<Series>) -> Void
    @EnvironmentObject private var library: WatchLibrary
    @State private var items: [Series] = []
    @State private var cursor = ""
    @State private var exhausted = false
    @State private var visited = Set<String>()
    @State private var busy = true
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if operation == "discover", let featured = items.first {
                    Spotlight(series: featured) {
                        NavigationLink { EpisodesView(series: featured) } label: { Pill(title: "查看剧集", icon: "play.fill") }
                            .buttonStyle(TileStyle())
                    }
                    if argument.isEmpty, let recent = library.document.history.first(where: { $0.progressSeconds > 0 && ($0.durationSeconds == 0 || $0.progressSeconds < $0.durationSeconds) }) {
                        NavigationLink { EpisodesView(series: recent.series) } label: {
                            HStack(spacing: 20) {
                                Image(systemName: "play.circle.fill").font(.title2)
                                Text("继续观看").font(.headline)
                                Text(recent.title).lineLimit(1)
                                Spacer()
                                Text("第 \(recent.lastEpisodeNumber) 集").font(.caption)
                                Image(systemName: "chevron.right")
                            }.padding(18)
                        }.buttonStyle(TileStyle())
                    }
                    Text("频道精选").font(.title3.bold())
                }
                LazyVGrid(columns: Cinema.columns, alignment: .leading, spacing: 32) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, series in
                        NavigationLink { EpisodesView(series: series) } label: {
                            PosterCard(series: series, rank: operation == "rank" ? (series.position.flatMap { $0 > 0 ? $0 : nil } ?? index + 1) : nil)
                        }.buttonStyle(TileStyle())
                    }
                }
            }.padding(12)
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
                let page = try await Catalog.load(Page<Series>.self, operation, id: argument, cursor: cursor)
                try Task.checkCancellation()
                received(page)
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
