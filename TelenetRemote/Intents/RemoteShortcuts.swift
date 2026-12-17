import AppIntents

/// Zinnen waarmee je de app via Siri bedient, zonder ze eerst in te stellen.
struct RemoteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TuneChannelIntent(),
            phrases: [
                "Zet \(\.$channel) op met \(.applicationName)",
                "Schakel naar \(\.$channel) met \(.applicationName)",
                "Kijk naar \(\.$channel) met \(.applicationName)",
            ],
            shortTitle: "Zender kiezen",
            systemImageName: "tv"
        )
        AppShortcut(
            intent: PowerIntent(),
            phrases: [
                "Zet de TV-box aan met \(.applicationName)",
                "Zet de TV-box uit met \(.applicationName)",
                "TV-box aan of uit met \(.applicationName)",
            ],
            shortTitle: "Aan/uit",
            systemImageName: "power"
        )
        AppShortcut(
            intent: PlayPauseIntent(),
            phrases: [
                "Pauzeer de tv met \(.applicationName)",
                "Speel de tv verder af met \(.applicationName)",
            ],
            shortTitle: "Pauze",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: ChannelUpIntent(),
            phrases: ["Volgende zender met \(.applicationName)"],
            shortTitle: "Zender +",
            systemImageName: "chevron.up"
        )
        AppShortcut(
            intent: ChannelDownIntent(),
            phrases: ["Vorige zender met \(.applicationName)"],
            shortTitle: "Zender −",
            systemImageName: "chevron.down"
        )
    }
}
