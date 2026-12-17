import SwiftUI

/// Je opnames in de cloud. Tik op een opname om ze af te spelen op de TV-box.
struct RecordingsView: View {
    @EnvironmentObject var remote: RemoteController
    @State private var search = ""

    private var filtered: [Recording] {
        guard !search.isEmpty else { return remote.recordings }
        return remote.recordings.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let quota = remote.recordingQuota, quota.quota > 0 {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: quota.fraction).tint(quota.fraction > 0.9 ? .red : .accentColor)
                            Text("\(quota.fraction.formatted(.percent.precision(.fractionLength(0)))) van je opnameruimte gebruikt")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    ForEach(filtered) { recording in
                        if recording.isGroup {
                            NavigationLink(value: recording) { RecordingRow(recording: recording) }
                        } else {
                            Button { remote.play(recording) } label: { RecordingRow(recording: recording) }
                                .disabled(recording.state == .planned)
                        }
                    }
                } footer: {
                    if !remote.recordings.isEmpty {
                        Text("Een opname plannen doe je met de opnametoets (●) terwijl je naar het programma kijkt, of via de gids op je TV-box.")
                    }
                }
            }
            .navigationDestination(for: Recording.self) { recording in
                EpisodesView(group: recording)
            }
            .overlay {
                if remote.loadingRecordings && remote.recordings.isEmpty {
                    ProgressView()
                } else if let error = remote.recordingsError, remote.recordings.isEmpty {
                    ContentUnavailableView {
                        Label("Opnames niet beschikbaar", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Opnieuw proberen") { Task { await remote.loadRecordings() } }
                    }
                } else if remote.recordings.isEmpty && !remote.loadingRecordings {
                    ContentUnavailableView("Nog geen opnames", systemImage: "recordingtape",
                                           description: Text("Programma's die je opneemt, verschijnen hier."))
                }
            }
            .searchable(text: $search, prompt: Text("Zoek in opnames"))
            .refreshable { await remote.loadRecordings() }
            .task { if remote.recordings.isEmpty { await remote.loadRecordings() } }
            .navigationTitle("Opnames")
        }
    }
}

struct RecordingRow: View {
    @EnvironmentObject var remote: RemoteController
    let recording: Recording

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: recording.posterURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    Color(.tertiarySystemBackground)
                    Image(systemName: recording.isGroup ? "square.stack.fill" : "play.rectangle.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 84, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(recording.title).font(.subheadline.bold()).foregroundStyle(.primary).lineLimit(2)
                if let subtitle = recording.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if let count = recording.episodeCount, recording.isGroup {
                        Text("\(String(count)) afleveringen")
                    } else if let start = recording.start {
                        Text(start.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    }
                    if let channel = remote.channel(id: recording.channelId) {
                        Text(verbatim: "· \(channel.name)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                stateBadge
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var stateBadge: some View {
        switch recording.state {
        case .ongoing:
            Label("Wordt opgenomen", systemImage: "record.circle")
                .font(.caption2.bold())
                .foregroundStyle(.red)
        case .planned:
            Label("Gepland", systemImage: "clock")
                .font(.caption2.bold())
                .foregroundStyle(.orange)
        default:
            EmptyView()
        }
    }
}

struct EpisodesView: View {
    @EnvironmentObject var remote: RemoteController
    let group: Recording
    @State private var episodes: [Recording] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List(episodes) { episode in
            Button { remote.play(episode) } label: { RecordingRow(recording: episode) }
                .disabled(episode.state == .planned)
        }
        .overlay {
            if loading {
                ProgressView()
            } else if let error {
                ContentUnavailableView("Afleveringen niet geladen", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            }
        }
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                episodes = try await remote.episodes(of: group)
            } catch {
                self.error = HorizonError.message(for: error)
            }
            loading = false
        }
    }
}
