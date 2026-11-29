import SwiftUI

enum Cinema {
    static let accent = Color(red: 0.53, green: 0.83, blue: 0.94)
    static let canvas = Color(red: 0.026, green: 0.033, blue: 0.054)
    static let panel = Color(red: 0.075, green: 0.091, blue: 0.13)
    static let line = Color.white.opacity(0.12)
    static let columns = Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: 6)
}

struct CinemaSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LinearGradient(colors: [Color(red: 0.032, green: 0.10, blue: 0.12), Cinema.canvas, Color(red: 0.045, green: 0.047, blue: 0.09)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
            .foregroundStyle(.white)
    }
}

extension View {
    @ViewBuilder
    func cinemaGlass(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(tvOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

struct TileStyle: ButtonStyle {
    var selected = false
    var radius: CGFloat = 24
    var quiet = false
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration, selected: selected, radius: radius, quiet: quiet)
    }
    private struct Tile: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        let radius: CGFloat
        let quiet: Bool
        @Environment(\.isFocused) var focused
        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(focused ? Color.white : selected ? Cinema.accent.opacity(0.26) : quiet ? .clear : Cinema.panel,
                            in: RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(focused ? .white : selected ? Cinema.accent : quiet ? .clear : Cinema.line,
                                                                             lineWidth: focused ? 3 : 1))
                .scaleEffect(configuration.isPressed ? 0.98 : focused ? 1.025 : 1)
                .animation(.easeOut(duration: 0.14), value: focused)
        }
    }
}

private struct OpenTVMenuKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var openTVMenu: () -> Void {
        get { self[OpenTVMenuKey.self] }
        set { self[OpenTVMenuKey.self] = newValue }
    }
}

struct NavigationHeading: View {
    let title: String
    @Environment(\.openTVMenu) private var openMenu

    var body: some View {
        HStack(spacing: 20) {
            Button(action: openMenu) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 24, weight: .medium))
                    .frame(width: 56, height: 52)
            }
            .buttonStyle(TileStyle(radius: 18, quiet: true))
            .cinemaGlass(radius: 18)
            .accessibilityLabel("打开导航")
            TVHeading(title: title)
        }
    }
}

struct TVHeading: View {
    let title: String
    var body: some View { Text(title).font(.system(size: 44, weight: .semibold)).tracking(-1.5).lineLimit(1) }
}

struct Pill: View {
    let title: String
    var icon: String?
    var body: some View {
        HStack(spacing: 12) {
            if let icon { Image(systemName: icon) }
            Text(title).lineLimit(1)
        }.font(.system(size: 24, weight: .medium)).padding(.horizontal, 21).padding(.vertical, 13)
    }
}

struct PosterArt: View {
    let series: Series
    var alignment: Alignment = .center
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Color(red: 0.14, green: 0.17, blue: 0.22), Cinema.panel],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "film.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.35))
                AsyncImage(url: series.coverUrl.flatMap(URL.init(string:))) { phase in
                    if let image = phase.image { image.resizable().scaledToFill().frame(width: g.size.width, height: g.size.height, alignment: alignment).clipped() }
                }
            }.frame(width: g.size.width, height: g.size.height).clipped()
        }
    }
}

struct PosterCard: View {
    let series: Series
    var rank: Int?
    var caption: String?
    var progress: Double?
    @Environment(\.isFocused) private var focused
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PosterArt(series: series).aspectRatio(2.0 / 3, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if let rank {
                        Text(String(format: "%02d", rank)).font(.system(size: 36, weight: .heavy, design: .rounded))
                            .monospacedDigit().padding(12).foregroundStyle(.white)
                            .background(rank <= 3 ? Cinema.accent : .black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                            .padding(10)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let progress { GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.55))
                            Rectangle().fill(Cinema.accent).frame(width: g.size.width * min(1, max(0, progress)))
                        }
                    }.frame(height: 6) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(focused ? 0.95 : 0.09), lineWidth: focused ? 4 : 1))
            VStack(alignment: .leading, spacing: 7) {
                Text(series.title).font(.system(size: 25, weight: .medium)).lineLimit(1)
                if let caption = caption ?? series.episodeCount.flatMap({ $0 > 0 ? "共 \($0) 集" : nil }) {
                    Text(caption).font(.system(size: 22)).opacity(0.72).lineLimit(1)
                }
            }.padding(.horizontal, 5).padding(.top, 12).frame(maxWidth: .infinity, alignment: .leading)
        }.foregroundStyle(.white).scaleEffect(focused ? 1.035 : 1)
    }
}

struct Spotlight<Actions: View>: View {
    let series: Series
    var height: CGFloat = 320
    var posterLeading = false
    @ViewBuilder let actions: () -> Actions

    private var cover: some View {
        PosterArt(series: series, alignment: .top)
            .frame(width: (height - 52) * 2 / 3, height: height - 52)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
    }

    var body: some View {
        HStack(spacing: 48) {
            if posterLeading { cover }
            VStack(alignment: .leading, spacing: 15) {
                if let count = series.episodeCount, count > 0 {
                    Text("共 \(count) 集").font(.system(size: 22, weight: .medium)).foregroundStyle(Cinema.accent)
                }
                Text(series.title).font(.system(size: posterLeading ? 56 : 44, weight: .bold)).lineLimit(2)
                if let synopsis = series.description, !synopsis.isEmpty {
                    Text(synopsis).font(.system(size: 24)).foregroundStyle(.white.opacity(0.72)).lineLimit(posterLeading ? 3 : 2)
                }
                actions()
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !posterLeading { cover }
        }
        .padding(.horizontal, 38).frame(height: height)
        .background(LinearGradient(colors: [Cinema.panel, Cinema.canvas], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Cinema.line))
    }
}
