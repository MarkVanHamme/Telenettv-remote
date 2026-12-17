import AppIntents
import Foundation

// Opdrachten voor Siri, de Opdrachten-app, interactieve widgets en het Bedieningspaneel.
// Dit bestand zit zowel in de app als in de widget-extensie.

// MARK: - Zender als entiteit (voor "Zet Eén op")

struct ChannelEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = TypeDisplayRepresentation(name: "Zender")
    static var defaultQuery = ChannelQuery()

    let id: String
    let number: Int
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(String(number))")
    }

    init(id: String, number: Int, name: String) {
        self.id = id
        self.number = number
        self.name = name
    }

    init(_ info: SharedSnapshot.ChannelInfo) {
        self.init(id: info.id, number: info.number, name: info.name)
    }
}

struct ChannelQuery: EntityStringQuery {
    private var all: [ChannelEntity] {
        (SharedSnapshot.load()?.channels ?? []).map(ChannelEntity.init)
    }

    func entities(for identifiers: [String]) async throws -> [ChannelEntity] {
        all.filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [ChannelEntity] {
        let query = string.trimmingCharacters(in: .whitespaces)
        if let number = Int(query) { return all.filter { $0.number == number } }
        let folded = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return all.filter {
            $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(folded)
        }
    }

    func suggestedEntities() async throws -> [ChannelEntity] {
        let snapshot = SharedSnapshot.load()
        let favorites = snapshot?.favorites ?? []
        let list = favorites.isEmpty ? Array((snapshot?.channels ?? []).prefix(30)) : favorites
        return list.map(ChannelEntity.init)
    }
}

// MARK: - Toetsen als keuzelijst

enum RemoteButtonKind: String, AppEnum {
    case power, playPause, channelUp, channelDown, ok, back, menu, guide
    case up, down, left, right, record, stop, rewind, fastForward, info, tv

    static var typeDisplayRepresentation: TypeDisplayRepresentation = TypeDisplayRepresentation(name: "Toets")

    static var caseDisplayRepresentations: [RemoteButtonKind: DisplayRepresentation] = [
        .power: DisplayRepresentation(title: "Aan/uit", image: .init(systemName: "power")),
        .playPause: DisplayRepresentation(title: "Afspelen/pauze", image: .init(systemName: "playpause.fill")),
        .channelUp: DisplayRepresentation(title: "Zender omhoog", image: .init(systemName: "chevron.up")),
        .channelDown: DisplayRepresentation(title: "Zender omlaag", image: .init(systemName: "chevron.down")),
        .ok: DisplayRepresentation(title: "OK"),
        .back: DisplayRepresentation(title: "Terug", image: .init(systemName: "arrow.uturn.backward")),
        .menu: DisplayRepresentation(title: "Menu", image: .init(systemName: "house.fill")),
        .guide: DisplayRepresentation(title: "Gids", image: .init(systemName: "list.bullet.rectangle")),
        .up: DisplayRepresentation(title: "Omhoog"),
        .down: DisplayRepresentation(title: "Omlaag"),
        .left: DisplayRepresentation(title: "Links"),
        .right: DisplayRepresentation(title: "Rechts"),
        .record: DisplayRepresentation(title: "Opnemen", image: .init(systemName: "record.circle")),
        .stop: DisplayRepresentation(title: "Stop", image: .init(systemName: "stop.fill")),
        .rewind: DisplayRepresentation(title: "Terugspoelen", image: .init(systemName: "backward.fill")),
        .fastForward: DisplayRepresentation(title: "Vooruitspoelen", image: .init(systemName: "forward.fill")),
        .info: DisplayRepresentation(title: "Info", image: .init(systemName: "info.circle")),
        .tv: DisplayRepresentation(title: "Live tv", image: .init(systemName: "tv")),
    ]

    var key: RemoteKey {
        switch self {
        case .power: return .power
        case .playPause: return .playPause
        case .channelUp: return .channelUp
        case .channelDown: return .channelDown
        case .ok: return .ok
        case .back: return .back
        case .menu: return .menu
        case .guide: return .guide
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .record: return .record
        case .stop: return .stop
        case .rewind: return .rewind
        case .fastForward: return .fastForward
        case .info: return .info
        case .tv: return .tv
        }
    }
}

// MARK: - Fouten

struct RemoteIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }

    init(_ error: Error) { message = HorizonError.message(for: error) }
}

private var boxName: String {
    SharedSnapshot.load()?.selectedBox?.name ?? String(localized: "je TV-box")
}

// MARK: - Opdrachten

struct PowerIntent: AppIntent {
    static var title: LocalizedStringResource = "TV-box aan/uit"
    static var description = IntentDescription("Zet je TV-box aan of in stand-by.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await RemoteIntents.perform(.key(.power))
        return .result(dialog: "Aan/uit gestuurd naar \(boxName).")
    }
}

struct PlayPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Afspelen of pauzeren"
    static var description = IntentDescription("Pauzeert of hervat wat er op de TV-box speelt.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await RemoteIntents.perform(.key(.playPause))
        return .result(dialog: "Gepauzeerd of hervat.")
    }
}

struct ChannelUpIntent: AppIntent {
    static var title: LocalizedStringResource = "Volgende zender"
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        try await RemoteIntents.perform(.key(.channelUp))
        return .result()
    }
}

struct ChannelDownIntent: AppIntent {
    static var title: LocalizedStringResource = "Vorige zender"
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        try await RemoteIntents.perform(.key(.channelDown))
        return .result()
    }
}

struct PressKeyIntent: AppIntent {
    static var title: LocalizedStringResource = "Druk op een toets"
    static var description = IntentDescription("Stuurt één toets van de afstandsbediening naar je TV-box.")
    static var openAppWhenRun = false

    @Parameter(title: "Toets")
    var button: RemoteButtonKind

    init() {}

    init(button: RemoteButtonKind) {
        self.button = button
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Druk op \(\.$button)")
    }

    func perform() async throws -> some IntentResult {
        try await RemoteIntents.perform(.key(button.key))
        return .result()
    }
}

struct TuneChannelIntent: AppIntent {
    static var title: LocalizedStringResource = "Zender kiezen"
    static var description = IntentDescription("Schakelt je TV-box meteen naar een zender.")
    static var openAppWhenRun = false

    @Parameter(title: "Zender")
    var channel: ChannelEntity

    init() {}

    init(channel: ChannelEntity) {
        self.channel = channel
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Zet \(\.$channel) op")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await RemoteIntents.perform(.tune(channelId: channel.id))
        return .result(dialog: "\(channel.name) staat op.")
    }
}

/// Opent de app (bv. vanuit het Bedieningspaneel).
struct OpenRemoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Open de afstandsbediening"
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult { .result() }
}

enum RemoteIntents {
    static func perform(_ command: HorizonCommand) async throws {
        do {
            try await RemoteSender.shared.send(command)
        } catch {
            throw RemoteIntentError(error)
        }
    }
}
