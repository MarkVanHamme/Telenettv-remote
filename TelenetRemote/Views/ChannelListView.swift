import SwiftUI

struct ChannelListView: View {
    @EnvironmentObject var remote: RemoteController
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var filtered: [Channel] {
        let list = remote.channels.filter { !$0.isRadio }
        guard !search.isEmpty else { return list }
        return list.filter {
            $0.name.localizedCaseInsensitiveContains(search) || "\($0.number)".hasPrefix(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let favoriteIds = Set(remote.favoriteChannels.map(\.id))
                let favs = filtered.filter { favoriteIds.contains($0.id) }
                if !favs.isEmpty && search.isEmpty {
                    Section("Favorieten") {
                        ForEach(favs) { row($0) }
                    }
                }
                Section(search.isEmpty ? "Alle zenders" : "Resultaten") {
                    ForEach(filtered) { row($0) }
                }
            }
            .overlay {
                if remote.channels.isEmpty {
                    ContentUnavailableView("Geen zenders geladen",
                                           systemImage: "tv.slash",
                                           description: Text("Gebruik het cijferklavier om van zender te wisselen."))
                }
            }
            .searchable(text: $search, prompt: "Zoek zender of nummer")
            .navigationTitle("Zenders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                }
            }
        }
    }

    private func row(_ channel: Channel) -> some View {
        Button {
            remote.tune(to: channel)
            dismiss()
        } label: {
            HStack(spacing: 14) {
                Text(verbatim: "\(channel.number)")
                    .font(.system(.body, design: .monospaced).bold())
                    .frame(width: 40, alignment: .trailing)
                    .foregroundStyle(.secondary)
                ChannelLogo(channel: channel)
                VStack(alignment: .leading, spacing: 1) {
                    Text(channel.name).foregroundStyle(.primary)
                    if let now = remote.nowAndNext(channelId: channel.id).now {
                        Text(now.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if channel.id == remote.currentChannel?.id {
                    Image(systemName: "play.circle.fill").foregroundStyle(Color.accentColor)
                }
            }
        }
        .swipeActions {
            Button {
                remote.toggleFavorite(channel)
            } label: {
                Label("Favoriet", systemImage: remote.isFavorite(channel) ? "star.slash" : "star")
            }
            .tint(.yellow)
        }
    }
}
