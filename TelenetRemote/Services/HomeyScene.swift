import Foundation

/// Start een Homey-flow via een webhook wanneer een TV-box aangaat, bv. voor
/// cosy verlichting in de woonkamer.
///
/// In Homey: maak een flow met als trigger "Webhook event … has been received"
/// (Logica) en plak de URL `https://webhook.homey.app/<homey-id>/<event>` in de app.
enum HomeyScene {
    /// Homey-koppeling aan of uit (Instellingen → Extra's).
    static let integrationKey = "homey.enabled"
    static let enabledKey = "homey.cosyEnabled"
    static let webhookKey = "homey.webhookURL"
    static let boxKey = "homey.cosyBoxId"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: integrationKey) && UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// Wie Homey al had ingesteld vóór er een aan/uit-schakelaar was, houdt hem aan.
    static func migrate() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: integrationKey) == nil else { return }
        let webhook = defaults.string(forKey: webhookKey) ?? ""
        defaults.set(defaults.bool(forKey: enabledKey) || !webhook.isEmpty, forKey: integrationKey)
    }
    static var boxId: String? { UserDefaults.standard.string(forKey: boxKey) }

    static var webhookURL: URL? {
        guard let raw = UserDefaults.standard.string(forKey: webhookKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
    }

    /// Roept de webhook aan; geeft een leesbaar resultaat terug.
    @discardableResult
    static func trigger(tag: String? = nil) async -> String {
        guard var url = webhookURL else { return String(localized: "Vul eerst een geldige Homey-webhook-URL in (https://…).") }
        if let tag, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "tag", value: tag)]
            url = components.url ?? url
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(status) ? String(localized: "Homey-flow gestart.") : String(localized: "Homey antwoordde met fout \(String(status)).")
        } catch {
            return String(localized: "Homey niet bereikbaar: \(error.localizedDescription)")
        }
    }
}
