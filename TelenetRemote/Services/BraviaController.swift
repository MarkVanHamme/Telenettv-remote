import Foundation
import SwiftUI
import UIKit

/// App-state voor de Sony Bravia-TV: instellingen, aan/uit-status en commando's.
@MainActor
final class BraviaController: ObservableObject {
    private static let hostKey = "bravia.host"
    private static let pskKey = "bravia.psk"
    private static let hdmiKey = "bravia.hdmiPort"

    @Published var host: String {
        didSet { UserDefaults.standard.set(host, forKey: Self.hostKey) }
    }
    @Published var psk: String {
        didSet { Keychain.set(psk.isEmpty ? nil : psk, for: Self.pskKey) }
    }
    /// HDMI-ingang van de TV-box; 0 = ingang niet wijzigen bij aanzetten.
    @Published var hdmiPort: Int {
        didSet { UserDefaults.standard.set(hdmiPort, forKey: Self.hdmiKey) }
    }

    @Published private(set) var isOn: Bool?
    @Published private(set) var busy = false
    @Published var lastError: String?

    @AppStorage("hapticsEnabled") private var hapticsEnabled = true

    var isConfigured: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && !psk.isEmpty
    }

    private var client: BraviaClient { BraviaClient(host: host, psk: psk) }

    init() {
        host = UserDefaults.standard.string(forKey: Self.hostKey) ?? ""
        psk = Keychain.get(Self.pskKey) ?? ""
        hdmiPort = UserDefaults.standard.integer(forKey: Self.hdmiKey)
    }

    // MARK: - Commando's

    func refreshStatus() async {
        guard isConfigured else { isOn = nil; return }
        do {
            isOn = try await client.isPoweredOn()
            lastError = nil
        } catch {
            isOn = nil
        }
    }

    /// Zet de TV aan of uit. Bij aanzetten schakelt hij (indien ingesteld) naar de Telenet-box.
    func togglePower() {
        haptic(.heavy)
        run {
            // Status opvragen; lukt dat niet, dan gaan we ervan uit dat hij uit staat.
            let on = (try? await self.client.isPoweredOn()) ?? false
            try await self.client.setPower(!on)
            self.isOn = !on
            if !on, self.hdmiPort > 0 {
                // De TV heeft even nodig na het opstarten voor hij een ingang aanvaardt.
                try? await Task.sleep(for: .seconds(4))
                try? await self.client.setHDMIInput(port: self.hdmiPort)
            }
        }
    }

    func volumeUp() { key(BraviaClient.IRCC.volumeUp) }
    func volumeDown() { key(BraviaClient.IRCC.volumeDown) }
    func toggleMute() { key(BraviaClient.IRCC.mute) }

    /// Controleert de instellingen; geeft een leesbaar resultaat terug.
    func testConnection() async -> String {
        guard isConfigured else { return BraviaError.notConfigured.localizedDescription }
        do {
            let on = try await client.isPoweredOn()
            isOn = on
            lastError = nil
            return on ? String(localized: "Verbonden: TV staat aan.") : String(localized: "Verbonden: TV staat in stand-by.")
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Intern

    private func key(_ code: String) {
        haptic(.light)
        run { try await self.client.sendIRCC(code) }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard isConfigured else {
            lastError = BraviaError.notConfigured.localizedDescription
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
