import SwiftUI

enum Cinema {
    static let accent = Color(red: 1, green: 0.39, blue: 0.32)
    static let canvas = Color(red: 0.046, green: 0.047, blue: 0.066)
    static let panel = Color(red: 0.095, green: 0.095, blue: 0.12)
    static let line = Color.white.opacity(0.12)
    static let optionHeight: CGFloat = 54
    static let columns = Array(repeating: GridItem(.flexible(), spacing: 34, alignment: .top), count: 5)
}

struct CinemaSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(LinearGradient(colors: [Cinema.panel, Cinema.canvas, .black],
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
    var radius: CGFloat = 14
    var quiet = false
    var scalesOnFocus = true
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration, selected: selected, radius: radius, quiet: quiet, scalesOnFocus: scalesOnFocus)
    }
    private struct Tile: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        let radius: CGFloat
        let quiet: Bool
        let scalesOnFocus: Bool
        @Environment(\.accessibilityReduceMotion) var reduceMotion
        @Environment(\.isEnabled) var enabled
        @Environment(\.isFocused) var focused
        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(focused ? Color.white : selected ? Cinema.accent.opacity(0.26) : quiet ? .clear : Cinema.panel,
                            in: RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(focused ? .white : selected ? Cinema.accent : quiet ? .clear : Cinema.line,
                                                                             lineWidth: focused ? 3 : 1))
                .opacity(enabled ? 1 : 0.48)
                .scaleEffect(scalesOnFocus ? (configuration.isPressed ? 0.98 : focused ? 1.025 : 1) : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
        }
    }
}

struct TVHeading: View {
    let title: String
    var body: some View { Text(title).font(.system(size: 52, weight: .bold)).tracking(-1.5).lineLimit(1) }
}

struct Pill: View {
    let title: String
    var icon: String?
    var body: some View {
        HStack(spacing: 12) {
            if let icon { Image(systemName: icon) }
            Text(title).lineLimit(1)
        }.font(.system(size: 26, weight: .semibold)).padding(.horizontal, 23).padding(.vertical, 13)
    }
}

struct TVAction: View {
    let title: String
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { Pill(title: title, icon: icon) }
            .buttonStyle(TileStyle())
    }
}

struct EpisodeNumberLabel: View {
    let number: Int

    var body: some View {
        Text("\(number)").font(.system(size: 28, weight: .semibold)).monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: Cinema.optionHeight)
            .accessibilityLabel("第 \(number) 集")
    }
}

struct PosterArt: View {
    let series: Series
    var alignment: Alignment = .center
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Color(red: 0.27, green: 0.20, blue: 0.26), Cinema.panel],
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
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PosterArt(series: series).aspectRatio(0.73, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if let rank {
                        Text(String(format: "%02d", rank)).font(.system(size: 36, weight: .heavy, design: .rounded))
                            .monospacedDigit().padding(12).foregroundStyle(.white)
                            .background(rank <= 3 ? Color(red: 0.55, green: 0.18, blue: 0.13) : .black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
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
            VStack(alignment: .leading, spacing: 7) {
                Text(series.title).font(.system(size: 27, weight: .semibold)).lineLimit(2, reservesSpace: true)
                if let caption = caption ?? series.episodeCount.flatMap({ $0 > 0 ? "共 \($0) 集" : nil }) {
                    Text(caption).font(.system(size: 22)).opacity(0.72).lineLimit(1)
                }
            }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
        }.clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct Spotlight<Actions: View>: View {
    let series: Series
    var height: CGFloat = 320
    @ViewBuilder let actions: () -> Actions
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    Cinema.panel.frame(width: geo.size.width * 0.38)
                    PosterArt(series: series, alignment: .top)
                }
                LinearGradient(stops: [.init(color: Cinema.canvas, location: 0),
                                       .init(color: Cinema.canvas, location: 0.36),
                                       .init(color: Cinema.canvas.opacity(0.88), location: 0.60),
                                       .init(color: .clear, location: 0.84)],
                               startPoint: .leading, endPoint: .trailing)
                VStack(alignment: .leading, spacing: 14) {
                        if let count = series.episodeCount, count > 0 {
                            Label("共 \(count) 集", systemImage: "rectangle.stack").font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                        }
                        Text(series.title).font(.system(size: height > 340 && series.title.count <= 16 ? 60 : 48, weight: .bold)).lineLimit(2)
                        if let synopsis = series.description, !synopsis.isEmpty {
                            Text(synopsis).foregroundStyle(.white.opacity(0.78)).font(.system(size: 24)).lineLimit(2)
                        }
                        actions()
                }.frame(width: geo.size.width * 0.56, alignment: .leading).padding(.leading, 46)
            }.frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Cinema.line))
        }.frame(height: height)
    }
}
