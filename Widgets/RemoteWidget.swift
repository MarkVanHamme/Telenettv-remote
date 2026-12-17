import AppIntents
import SwiftUI
import WidgetKit

extension Color {
    /// Geel accent van de app.
    static let remoteAccent = Color(red: 1.0, green: 0.82, blue: 0.0)
}

struct RemoteEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedSnapshot?
}

struct RemoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> RemoteEntry {
        RemoteEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (RemoteEntry) -> Void) {
        completion(RemoteEntry(date: Date(), snapshot: SharedSnapshot.load() ?? (context.isPreview ? .preview : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RemoteEntry>) -> Void) {
        // De app ververst de widget zelf zodra er iets verandert.
        let entry = RemoteEntry(date: Date(), snapshot: SharedSnapshot.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(3600))))
    }
}

extension SharedSnapshot {
    static var preview: SharedSnapshot {
        SharedSnapshot(
            boxes: [.init(id: "preview", name: String(localized: "Woonkamer"), power: "ONLINE_RUNNING")],
            selectedBoxId: "preview",
            currentChannelName: "Eén",
            currentProgram: nil,
            channels: [
                .init(id: "1", number: 1, name: "Eén"), .init(id: "2", number: 2, name: "VTM"),
                .init(id: "3", number: 3, name: "Play4"), .init(id: "6", number: 6, name: "Canvas"),
            ]
        )
    }
}

struct RemoteWidget: Widget {
    let kind = "RemoteWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RemoteProvider()) { entry in
            RemoteWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.black }
        }
        .configurationDisplayName("Afstandsbediening")
        .description("Aan/uit, zender +/−, pauze en je favoriete zenders.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct RemoteWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RemoteEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            Button(intent: PowerIntent()) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "power").font(.title2.bold())
                }
            }
            .buttonStyle(.plain)
            .widgetAccentable()
        case .accessoryRectangular:
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.snapshot?.selectedBox?.name ?? String(localized: "TV-box")).font(.headline)
                    Text(entry.snapshot?.currentChannelName ?? String(localized: "Afstandsbediening"))
                        .font(.caption)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(intent: PowerIntent()) { Image(systemName: "power") }
                    .buttonStyle(.plain)
                    .widgetAccentable()
            }
        case .systemMedium:
            HStack(spacing: 12) {
                controls
                Divider().overlay(Color.white.opacity(0.2))
                favorites
            }
        default:
            controls
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Circle().fill(powerColor).frame(width: 7, height: 7)
            Text(entry.snapshot?.selectedBox?.name ?? String(localized: "Meld je aan in de app"))
                .font(.caption.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var powerColor: Color {
        switch entry.snapshot?.selectedBox?.power {
        case "ONLINE_RUNNING": return .green
        case "ONLINE_STANDBY": return .orange
        case .some: return .red
        case .none: return .gray
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            header
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    key(PowerIntent(), "power", tint: .red.opacity(0.8))
                    key(PlayPauseIntent(), "playpause.fill", tint: .remoteAccent, foreground: .black)
                }
                GridRow {
                    key(ChannelDownIntent(), "chevron.down")
                    key(ChannelUpIntent(), "chevron.up")
                }
            }
        }
    }

    private func key(_ intent: some AppIntent, _ symbol: String, tint: Color = Color.white.opacity(0.14),
                     foreground: Color = .white) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(foreground)
                .background(tint, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private var favorites: some View {
        let list = Array(favoriteList.prefix(4))
        return VStack(alignment: .leading, spacing: 6) {
            Text("Favorieten").font(.caption.bold()).foregroundStyle(.secondary)
            if list.isEmpty {
                Text("Voeg favorieten toe in de app.").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ForEach(list) { channel in
                    Button(intent: TuneChannelIntent(channel: ChannelEntity(channel))) {
                        HStack(spacing: 6) {
                            Text(verbatim: "\(channel.number)")
                                .font(.caption2.monospacedDigit().bold())
                                .foregroundStyle(.secondary)
                                .frame(width: 22, alignment: .trailing)
                            Text(channel.name).font(.caption.bold()).foregroundStyle(.white).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxHeight: .infinity)
                        .background(Color.white.opacity(entry.snapshot?.currentChannelName == channel.name ? 0.25 : 0.1),
                                    in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var favoriteList: [SharedSnapshot.ChannelInfo] {
        guard let snapshot = entry.snapshot else { return [] }
        return snapshot.favorites
    }
}
