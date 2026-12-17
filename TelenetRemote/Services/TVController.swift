import Foundation
import SwiftUI
import UIKit

/// App-state voor de bediening van de TV zelf (aan/uit en volume) via het thuisnetwerk.
/// Optioneel: staat uit tot de gebruiker hem aanzet bij Instellingen en een merk kiest.
@MainActor
final class TVController: ObservableObject {
    private enum Keys {
        static let enabled = "tv.enabled"
        static let brand = "tv.brand"
        static let host = "tv.host"
        static let hdmi = "tv.hdmiPort"
        static let psk = "bravia.psk"                 // keychain, naam uit versie 1.0
        static let samsungToken = "tv.samsung.token"  // keychain
        static let lgKey = "tv.lg.clientKey"          // keychain
        static let philips = "tv.philips.credentials" // keychain (JSON)
    }

    private let defaults = UserDefaults.standard

    @Published var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Keys.enabled)
            isOn = nil
            lastError = nil
        }
    }
    @Published var brand: TVBrand {
        didSet {
            defaults.set(brand.rawValue, forKey: Keys.brand)
            philipsPairing = nil
            isOn = nil
            lastError = nil
            resetClient()
        }
    }
    @Published var host: String {
        didSet {
            defaults.set(host, forKey: Keys.host)
            resetClient()
        }
    }
    /// Vooraf gedeelde sleutel (enkel Sony).
    @Published var psk: String {
        didSet {
            Keychain.set(psk.isEmpty ? nil : psk, for: Keys.psk)
            resetClient()
        }
    }
    /// HDMI-ingang van de TV-box; 0 = ingang niet wijzigen bij aanzetten (enkel Sony).
    @Published var hdmiPort: Int {
        didSet { defaults.set(hdmiPort, forKey: Keys.hdmi) }
    }

    @Published private(set) var isOn: Bool?
    @Published private(set) var busy = false
    @Published private(set) var isPaired = false
    @Published private(set) var isPairing = false
    /// Gestarte Philips-koppeling die op de pincode wacht.
    @Published private(set) var philipsPairing: PhilipsPairing?
    @Published var lastError: String?

    @AppStorage("hapticsEnabled") private var hapticsEnabled = true

    private var cachedClient: TVClient?

    init() {
        // Versie 1.0 kende enkel Sony Bravia: die instellingen overnemen.
        if defaults.object(forKey: Keys.brand) == nil,
           let oldHost = defaults.string(forKey: "bravia.host"), !oldHost.isEmpty {
            defaults.set(oldHost, forKey: Keys.host)
            defaults.set(true, forKey: Keys.enabled)
            defaults.set(TVBrand.sony.rawValue, forKey: Keys.brand)
            defaults.set(defaults.integer(forKey: "bravia.hdmiPort"), forKey: Keys.hdmi)
        }
        enabled = defaults.bool(forKey: Keys.enabled)
        brand = TVBrand(rawValue: defaults.string(forKey: Keys.brand) ?? "") ?? .sony
        host = defaults.string(forKey: Keys.host) ?? ""
        psk = Keychain.get(Keys.psk) ?? ""
        hdmiPort = defaults.integer(forKey: Keys.hdmi)
        refreshPaired()
    }

    var hasHost: Bool { !trimmedHost.isEmpty }

    /// Klaar om te gebruiken: aangezet, IP-adres ingevuld en (waar nodig) gekoppeld.
    var isConfigured: Bool {
        guard enabled, hasHost else { return false }
        switch brand.pairing {
        case .psk: return !psk.isEmpty
        case .pin: return isPaired
        case .prompt, .none: return true
        }
    }

    private var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var philipsCredentials: PhilipsCredentials? {
        guard let json = Keychain.get(Keys.philips) else { return nil }
        return try? JSONDecoder().decode(PhilipsCredentials.self, from: Data(json.utf8))
    }

    private var client: TVClient {
        if let cachedClient { return cachedClient }
        let host = trimmedHost
        let client: TVClient
        switch brand {
        case .sony:
            client = BraviaClient(host: host, psk: psk)
        case .samsung:
            client = SamsungTV(host: host, token: Keychain.get(Keys.samsungToken)) { [weak self] token in
                Keychain.set(token, for: Keys.samsungToken)
                Task { @MainActor in self?.refreshPaired() }
            }
        case .lg:
            client = LGTV(host: host, clientKey: Keychain.get(Keys.lgKey)) { [weak self] key in
                Keychain.set(key, for: Keys.lgKey)
                Task { @MainActor in self?.refreshPaired() }
            }
        case .philips:
            client = PhilipsTV(host: host, credentials: philipsCredentials ?? PhilipsCredentials(api: 6))
        case .bangOlufsen:
            client = BeoTV(host: host)
        }
        cachedClient = client
        return client
    }

    private func resetClient() {
        cachedClient = nil
        refreshPaired()
    }

    private func refreshPaired() {
        switch brand {
        case .sony: isPaired = !psk.isEmpty
        case .samsung: isPaired = Keychain.get(Keys.samsungToken) != nil
        case .lg: isPaired = Keychain.get(Keys.lgKey) != nil
        case .philips: isPaired = philipsCredentials != nil
        case .bangOlufsen: isPaired = true
        }
    }

    // MARK: - Commando's

    func refreshStatus() async {
        guard isConfigured else { isOn = nil; return }
        do {
            isOn = try await client.isPoweredOn()
        } catch TVError.unreachable {
            isOn = false
        } catch {
            isOn = nil
        }
    }

    /// Zet de TV aan of uit. Een Sony schakelt bij aanzetten (indien ingesteld) naar de TV-box.
    func togglePower() {
        haptic(.heavy)
        run {
            let client = self.client
            // Status opvragen; lukt dat niet, dan gaan we ervan uit dat hij uit staat.
            let on = (try? await client.isPoweredOn()) ?? false
            try await client.setPower(!on)
            self.isOn = !on
            if !on, self.hdmiPort > 0, let sony = client as? BraviaClient {
                // De TV heeft even nodig na het opstarten voor hij een ingang aanvaardt.
                try? await Task.sleep(for: .seconds(4))
                try? await sony.setHDMIInput(port: self.hdmiPort)
            }
        }
    }

    func volumeUp() { command(.volumeUp) }
    func volumeDown() { command(.volumeDown) }
    func toggleMute() { command(.mute) }

    /// Controleert de instellingen; geeft een leesbaar resultaat terug.
    func testConnection() async -> String {
        guard isConfigured else {
            return (hasHost ? TVError.notPaired : TVError.notConfigured).localizedDescription
        }
        do {
            let on = try await client.isPoweredOn()
            isOn = on
            lastError = nil
            return on ? String(localized: "Verbonden: TV staat aan.") : String(localized: "Verbonden: TV staat in stand-by.")
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Koppelen

    /// Koppelt de TV. Samsung en LG tonen een vraag op het scherm; Philips toont een pincode
    /// (daarna `finishPairing(pin:)`). Geeft een leesbaar resultaat terug.
    func pair() async -> String {
        guard hasHost else { return TVError.notConfigured.localizedDescription }
        isPairing = true
        defer { isPairing = false }
        do {
            switch brand {
            case .samsung:
                try await (client as? SamsungTV)?.pair()
            case .lg:
                try await (client as? LGTV)?.pair()
            case .philips:
                if let pairing = try await PhilipsTV.startPairing(host: trimmedHost) {
                    philipsPairing = pairing
                    return String(localized: "Vul de pincode in die op je TV verschijnt.")
                }
                storePhilips(PhilipsCredentials(api: 1))
            case .sony, .bangOlufsen:
                break
            }
            refreshPaired()
            await refreshStatus()
            return String(localized: "Gekoppeld met je TV.")
        } catch {
            return error.localizedDescription
        }
    }

    func finishPairing(pin: String) async -> String {
        guard let pairing = philipsPairing else { return TVError.notPaired.localizedDescription }
        isPairing = true
        defer { isPairing = false }
        do {
            let credentials = try await PhilipsTV.finishPairing(
                host: trimmedHost, pairing: pairing, pin: pin.trimmingCharacters(in: .whitespaces))
            storePhilips(credentials)
            philipsPairing = nil
            await refreshStatus()
            return String(localized: "Gekoppeld met je TV.")
        } catch {
            return error.localizedDescription
        }
    }

    func cancelPairing() {
        philipsPairing = nil
    }

    func unpair() {
        switch brand {
        case .samsung: Keychain.set(nil, for: Keys.samsungToken)
        case .lg: Keychain.set(nil, for: Keys.lgKey)
        case .philips: Keychain.set(nil, for: Keys.philips)
        case .sony, .bangOlufsen: break
        }
        isOn = nil
        resetClient()
    }

    private func storePhilips(_ credentials: PhilipsCredentials) {
        let json = (try? JSONEncoder().encode(credentials)).map { String(decoding: $0, as: UTF8.self) }
        Keychain.set(json, for: Keys.philips)
        resetClient()
    }

    // MARK: - Intern

    private func command(_ command: TVCommand) {
        haptic(.light)
        run { try await self.client.send(command) }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard isConfigured else {
            lastError = TVError.notConfigured.localizedDescription
            return
        }
        Task {
            busy = true
            defer { busy = false }
            do {
                try await work()
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
