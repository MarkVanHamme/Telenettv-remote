import Foundation

/// Gedeelde opslag tussen de app, de widgets/bedieningselementen en Siri-opdrachten.
enum AppGroup {
    static let id = "group.be.telenetremote.app"
    /// Een App Group kan ook als keychain-toegangsgroep dienen.
    static let keychainGroup = id
    static let defaults: UserDefaults = UserDefaults(suiteName: id) ?? .standard

    enum Key {
        static let provider = "provider"
        static let selectedBoxId = "selectedBoxId"
        static let favorites = "favoriteChannels"
        static let snapshot = "snapshot"
        static let demo = "demoMode"
    }

    /// Instellingen uit versie 1.0 (gewone UserDefaults) overzetten naar de App Group.
    static func migrateFromStandardDefaults() {
        let standard = UserDefaults.standard
        guard standard.bool(forKey: "migratedToAppGroup") == false else { return }
        for key in [Key.selectedBoxId, Key.favorites] {
            if let value = standard.string(forKey: key), defaults.string(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        standard.set(true, forKey: "migratedToAppGroup")
    }

    static var isDemo: Bool {
        get { defaults.bool(forKey: Key.demo) }
        set { defaults.set(newValue, forKey: Key.demo) }
    }

    static var favoriteIds: [String] {
        get { (defaults.string(forKey: Key.favorites) ?? "").split(separator: ",").map(String.init) }
        set { defaults.set(newValue.joined(separator: ","), forKey: Key.favorites) }
    }
}

/// Tv-aanbieders op het Horizon/EOS-platform waarmee de app werkt.
enum Provider: String, CaseIterable, Identifiable, Codable {
    case telenet
    case base

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .telenet: return "Telenet"
        case .base: return "BASE"
        }
    }

    var baseURL: URL {
        switch self {
        case .telenet: return URL(string: "https://spark-prod-be.gnp.cloud.telenet.tv")!
        case .base: return URL(string: "https://spark-prod-be.gnp.cloud.base.tv")!
        }
    }

    /// Landcode in de URL's van het platform.
    var country: String { "be" }

    /// De website waarop je je aanmeldt (de app leest daar het sessietoken uit).
    var webLoginURL: URL {
        switch self {
        case .telenet: return URL(string: "https://www.telenet.tv/")!
        case .base: return URL(string: "https://www.base.tv/")!
        }
    }

    var webLoginHost: String { webLoginURL.host ?? "" }

    static var current: Provider {
        get { Provider(rawValue: AppGroup.defaults.string(forKey: AppGroup.Key.provider) ?? "") ?? .telenet }
        set { AppGroup.defaults.set(newValue.rawValue, forKey: AppGroup.Key.provider) }
    }
}

/// Wat de app laatst wist, zodat widgets, de Watch en Siri het kunnen tonen of gebruiken.
struct SharedSnapshot: Codable, Equatable {
    struct Box: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var power: String
    }

    struct ChannelInfo: Codable, Equatable, Identifiable, Hashable {
        var id: String
        var number: Int
        var name: String
        var logoURL: URL?
    }

    var boxes: [Box] = []
    var selectedBoxId: String?
    var currentChannelName: String?
    var currentProgram: String?
    var channels: [ChannelInfo] = []
    var updated = Date()

    var selectedBox: Box? { boxes.first { $0.id == selectedBoxId } ?? boxes.first }

    var favorites: [ChannelInfo] {
        let ids = AppGroup.favoriteIds
        let byId = Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byId[$0] }
    }

    static func load() -> SharedSnapshot? {
        guard let data = AppGroup.defaults.data(forKey: AppGroup.Key.snapshot) else { return nil }
        return try? JSONDecoder().decode(SharedSnapshot.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        AppGroup.defaults.set(data, forKey: AppGroup.Key.snapshot)
    }

    static func clear() {
        AppGroup.defaults.removeObject(forKey: AppGroup.Key.snapshot)
    }
}
