import SwiftUI

/// Horizontale rij met je favoriete zenders (met logo). Tik om meteen te schakelen.
struct FavoritesRow: View {
    @EnvironmentObject var remote: RemoteController

    var body: some View {
        let favorites = remote.favoriteChannels
        if favorites.isEmpty {
            if !remote.channels.isEmpty {
                Label("Veeg in de gids over een zender om een favoriet toe te voegen.", systemImage: "star")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(favorites) { channel in
                        Button {
                            remote.tune(to: channel)
                        } label: {
                            VStack(spacing: 4) {
                                ChannelLogo(channel: channel, width: 64, height: 36)
                                Text(verbatim: "\(channel.number)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color(.secondarySystemBackground))
                                    .overlay {
                                        if channel.id == remote.currentChannel?.id {
                                            RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 2)
                                        }
                                    }
                            )
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(Text(verbatim: channel.name))
                    }
                }
            }
        }
    }
}
