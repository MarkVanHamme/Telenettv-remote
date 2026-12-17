import SwiftUI

/// Programmagids: per zender wat er nu en straks speelt. Tik om meteen te schakelen.
struct GuideView: View {
    @EnvironmentObject var remote: RemoteController
    @State private var search = ""
    @State private var onlyFavorites = false
    @State private var scheduleChannel: Channel?

    private var list: [Channel] {
        var result = remote.channels.filter { !$0.isRadio }
        if onlyFavorites {
            let favorites = Set(remote.favoriteChannels.map(\.id))
            result = result.filter { favorites.contains($0.id) }
        }
        guard !search.isEmpty else { return result }
        return result.filter {
            $0.name.localizedCaseInsensitiveContains(search)
                || String($0.number).hasPrefix(search)
                || (remote.nowAndNext(channelId: $0.id).now?.title.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                List(list) { channel in
                    row(channel, date: context.date)
                }
                .listStyle(.plain)
            }
            .overlay {
                if remote.channels.isEmpty {
                    ContentUnavailableView("Geen zenders geladen", systemImage: "tv.slash",
                                           description: Text("Probeer later opnieuw of meld je opnieuw aan."))
                } else if list.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchable(text: $search, prompt: Text("Zoek zender of programma"))
            .navigationTitle("Gids")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle(isOn: $onlyFavorites) {
                        Label("Enkel favorieten", systemImage: onlyFavorites ? "star.fill" : "star")
                    }
                    .toggleStyle(.button)
                }
            }
            .navigationDestination(item: $scheduleChannel) { channel in
                ChannelScheduleView(channel: channel)
            }
        }
    }

    private func row(_ channel: Channel, date: Date) -> some View {
        let programs = remote.nowAndNext(channelId: channel.id, at: date)
        return Button {
            remote.tune(to: channel)
            remote.showToast(String(localized: "\(channel.name) staat op"))
        } label: {
            HStack(spacing: 12) {
                ChannelLogo(channel: channel, width: 54, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: "\(channel.number)")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(.secondary)
                        Text(channel.name).font(.subheadline.bold()).foregroundStyle(.primary)
                        if channel.id == remote.currentChannel?.id {
                            Image(systemName: "play.circle.fill").foregroundStyle(Color.accentColor).font(.caption)
                        }
                    }
                    if let now = programs.now {
                        Text(now.title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                        ProgressView(value: now.progress(at: date)).tint(.accentColor)
                    }
                    if let next = programs.next {
                        Text("Straks \(next.start.formatted(date: .omitted, time: .shortened)): \(next.title)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .swipeActions(edge: .trailing) {
            Button {
                remote.toggleFavorite(channel)
            } label: {
                Label("Favoriet", systemImage: remote.isFavorite(channel) ? "star.slash" : "star")
            }
            .tint(.yellow)
        }
        .swipeActions(edge: .leading) {
            Button {
                scheduleChannel = channel
            } label: {
                Label("Programma's", systemImage: "calendar")
            }
            .tint(.blue)
        }
        .contextMenu {
            Button { scheduleChannel = channel } label: { Label("Programma's", systemImage: "calendar") }
            Button { remote.toggleFavorite(channel) } label: {
                Label(remote.isFavorite(channel) ? "Verwijder uit favorieten" : "Voeg toe aan favorieten",
                      systemImage: "star")
            }
        }
    }
}

/// Alle programma's van één zender die in de gids geladen zijn (de komende uren).
struct ChannelScheduleView: View {
    @EnvironmentObject var remote: RemoteController
    let channel: Channel

    var body: some View {
        let programs = remote.upcomingPrograms(channelId: channel.id)
        List {
            Section {
                Button {
                    remote.tune(to: channel)
                    remote.showToast(String(localized: "\(channel.name) staat op"))
                } label: {
                    Label("Nu kijken op \(remote.selectedBox?.name ?? "")", systemImage: "play.tv.fill")
                }
            }
            Section("Programma's") {
                ForEach(programs, id: \.self) { program in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(program.start.formatted(date: .omitted, time: .shortened))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(program.title)
                            if program.start <= Date() {
                                Text("Nu bezig").font(.caption).foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if programs.isEmpty {
                ContentUnavailableView("Geen programma-info", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle(channel.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Zenderlogo met het zendernummer als terugval.
struct ChannelLogo: View {
    let channel: Channel
    var width: CGFloat = 48
    var height: CGFloat = 28

    var body: some View {
        AsyncImage(url: channel.logoURL) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Text(verbatim: channel.name.prefix(3).uppercased())
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .frame(width: width, height: height)
    }
}
