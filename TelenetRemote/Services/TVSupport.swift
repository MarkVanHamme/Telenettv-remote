import Foundation

// MARK: - Merken

/// TV-merken die de app via het thuisnetwerk kan bedienen (aan/uit en volume).
enum TVBrand: String, CaseIterable, Identifiable {
    case sony, samsung, lg, philips, bangOlufsen

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sony: return "Sony Bravia"
        case .samsung: return "Samsung"
        case .lg: return "LG"
        case .philips: return "Philips"
        case .bangOlufsen: return "Bang & Olufsen"
        }
    }

    /// Hoe de app toegang krijgt tot de TV.
    enum Pairing {
        /// Geen koppeling nodig.
        case none
        /// Een sleutel die je zelf op de TV instelt (Sony).
        case psk
        /// De TV vraagt op het scherm om toestemming (Samsung, LG).
        case prompt
        /// De TV toont een pincode die je in de app invult (Philips).
        case pin
    }

    var pairing: Pairing {
        switch self {
        case .sony: return .psk
        case .samsung, .lg: return .prompt
        case .philips: return .pin
        case .bangOlufsen: return .none
        }
    }

    /// Kan de app de TV aanzetten wanneer hij volledig in stand-by staat?
    var canPowerOn: Bool { self != .lg }

    var setupHint: String {
        switch self {
        case .sony:
            return String(localized: """
            Op de TV: Instellingen → Netwerk → Thuisnetwerk → IP-besturing. Kies bij \
            Authenticatie "Normaal en vooraf gedeelde sleutel", vul een sleutel in en zet \
            "Op afstand starten" aan.
            """)
        case .samsung:
            return String(localized: """
            Voor Samsung Smart TV's vanaf 2016. Zet op de TV bij Algemeen → Netwerk → \
            Expertinstellingen "IP-afstandsbediening" en "Inschakelen met mobiel" aan. Tik \
            daarna op Koppelen en kies Toestaan op je TV.
            """)
        case .lg:
            return String(localized: """
            Voor LG-TV's met webOS. Zet op de TV "Inschakelen via Wi-Fi" of "LG Connect Apps" \
            aan. Tik daarna op Koppelen en aanvaard de vraag op je TV. Een LG-TV kan de app \
            uitzetten maar niet aanzetten: hij gaat meestal mee aan met je TV-box via HDMI-CEC \
            (SIMPLINK).
            """)
        case .philips:
            return String(localized: """
            Voor Philips Android TV's en oudere Philips Smart TV's. Tik op Koppelen: de TV \
            toont een pincode die je hier invult.
            """)
        case .bangOlufsen:
            return String(localized: """
            Voor BeoVision-TV's met de BeoPlay-netwerkbediening (bv. BeoVision Eclipse, \
            Contour en Horizon). Er is geen koppeling nodig.
            """)
        }
    }
}

enum TVCommand {
    case volumeUp, volumeDown, mute
}

/// Gemeenschappelijke bediening voor alle TV-merken.
protocol TVClient: Sendable {
    /// Gooit `TVError.unreachable` als de TV niet antwoordt (meestal: hij staat uit).
    func isPoweredOn() async throws -> Bool
    func setPower(_ on: Bool) async throws
    func send(_ command: TVCommand) async throws
}

enum TVError: LocalizedError {
    case notConfigured
    case notPaired
    case unreachable
    case unauthorized
    case pairingRejected
    case pairingTimeout
    case cannotPowerOn(TVBrand)
    case api(Int, String?)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return String(localized: "Vul het IP-adres van je TV in bij Instellingen.")
        case .notPaired:
            return String(localized: "Koppel eerst je TV bij Instellingen.")
        case .unreachable:
            return String(localized: "TV niet bereikbaar. Zit je iPhone op je thuiswifi en klopt het IP-adres?")
        case .unauthorized:
            return String(localized: "De TV weigert de verbinding. Controleer de sleutel of koppel de TV opnieuw bij Instellingen.")
        case .pairingRejected:
            return String(localized: "De TV heeft de koppeling geweigerd.")
        case .pairingTimeout:
            return String(localized: "Geen antwoord van de TV. Aanvaard de vraag op je TV-scherm en probeer opnieuw.")
        case .cannotPowerOn(let brand):
            if brand == .lg {
                return String(localized: "Een LG-TV kan niet via het netwerk aangezet worden. Zet hem aan met je TV-box (HDMI-CEC) of de afstandsbediening van de TV.")
            }
            return String(localized: "De TV kon niet aangezet worden. Controleer of 'aanzetten via het netwerk' aan staat op de TV.")
        case .api(let code, let message):
            let detail = message.map { ": \($0)" } ?? ""
            return String(localized: "TV-fout \(String(code))\(detail)")
        }
    }
}

// MARK: - Netwerk

/// URLSession voor TV's op het thuisnetwerk. Aanvaardt de zelfondertekende certificaten
/// die TV's gebruiken (enkel voor adressen op het lokale netwerk) en kan inloggen met
/// HTTP Digest (Philips).
final class LocalTVSession: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = LocalTVSession()

    private let credential: URLCredential?
    /// De sessie die certificaten en logins afhandelt (de delegate is `self`).
    private(set) var urlSession: URLSession!

    init(user: String? = nil, password: String? = nil, timeout: TimeInterval = 5) {
        if let user, let password {
            credential = URLCredential(user: user, password: password, persistence: .forSession)
        } else {
            credential = nil
        }
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }

    private func handle(_ challenge: URLAuthenticationChallenge,
                        _ completion: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            if Self.isLocal(space.host), let trust = space.serverTrust {
                completion(.useCredential, URLCredential(trust: trust))
            } else {
                completion(.performDefaultHandling, nil)
            }
        case NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodHTTPBasic:
            if let credential, challenge.previousFailureCount == 0 {
                completion(.useCredential, credential)
            } else {
                completion(.performDefaultHandling, nil)
            }
        default:
            completion(.performDefaultHandling, nil)
        }
    }

    /// Enkel privé-adressen (thuisnetwerk) krijgen een uitzondering op certificaatcontrole.
    static func isLocal(_ host: String) -> Bool {
        if host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }

    // MARK: HTTP

    /// Doet een JSON-verzoek; geeft de HTTP-status en het gedecodeerde antwoord terug.
    func json(_ method: String, _ url: URL, body: Any? = nil) async throws -> (Int, Any?) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        return (status, object)
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await urlSession.data(for: request)
        } catch let error as URLError {
            throw Self.map(error)
        }
    }

    static func map(_ error: URLError) -> Error {
        switch error.code {
        case .timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost,
             .notConnectedToInternet, .dnsLookupFailed, .secureConnectionFailed, .cancelled:
            return TVError.unreachable
        case .userAuthenticationRequired, .userCancelledAuthentication:
            return TVError.unauthorized
        default:
            return error
        }
    }
}

/// Voert `operation` uit, maar geeft na `seconds` op. `onTimeout` moet de operatie
/// afbreken (bv. de websocket sluiten), anders blijft ze op de achtergrond lopen.
func withTimeout<T: Sendable>(_ seconds: Double,
                              onTimeout: @escaping @Sendable () -> Void,
                              _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            onTimeout()
            throw TVError.unreachable
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw TVError.unreachable }
        return result
    }
}

extension URLSessionWebSocketTask {
    func sendJSON(_ object: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        do {
            try await send(.string(String(decoding: data, as: UTF8.self)))
        } catch {
            throw TVError.unreachable
        }
    }

    /// Wacht op het volgende JSON-bericht. Bij een fout of na `timeout` seconden wordt de
    /// verbinding gesloten en volgt `TVError.unreachable`.
    func receiveJSON(timeout: Double) async throws -> [String: Any] {
        let message: URLSessionWebSocketTask.Message
        do {
            message = try await withTimeout(timeout, onTimeout: { [weak self] in
                self?.cancel(with: .goingAway, reason: nil)
            }) { [self] in
                try await self.receive()
            }
        } catch {
            cancel(with: .goingAway, reason: nil)
            throw TVError.unreachable
        }
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: data = Data()
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

/// Zoekt een sleutel op in geneste JSON (eerste treffer).
func findJSONValue(_ object: Any?, key: String) -> Any? {
    if let dict = object as? [String: Any] {
        if let value = dict[key] { return value }
        for value in dict.values {
            if let found = findJSONValue(value, key: key) { return found }
        }
    } else if let array = object as? [Any] {
        for value in array {
            if let found = findJSONValue(value, key: key) { return found }
        }
    }
    return nil
}
