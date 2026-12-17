import Foundation

enum HorizonError: LocalizedError {
    case notLoggedIn
    case invalidToken
    case http(Int, String?)
    case missingService(String)
    case badResponse
    case offline
    case timeout
    case noBox
    case mqtt(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn:
            return String(localized: "Je bent niet aangemeld. Open de app en meld je aan.")
        case .invalidToken:
            return String(localized: "Je sessie is verlopen. Meld je opnieuw aan in de app.")
        case .http(let code, _) where code >= 500:
            return String(localized: "De server van je tv-aanbieder heeft een probleem (fout \(String(code))). Probeer het straks opnieuw.")
        case .http(let code, let msg):
            let detail = msg.map { ": \($0)" } ?? ""
            return String(localized: "De server weigerde het verzoek (fout \(String(code))\(detail)).")
        case .missingService:
            return String(localized: "Je tv-aanbieder heeft zijn diensten gewijzigd. Kijk of er een update van de app is.")
        case .badResponse:
            return String(localized: "Onverwacht antwoord van de server. Probeer het opnieuw.")
        case .offline:
            return String(localized: "Geen internetverbinding. Controleer je wifi of mobiele data.")
        case .timeout:
            return String(localized: "De verbinding duurde te lang. Probeer het opnieuw.")
        case .noBox:
            return String(localized: "Er is geen TV-box gevonden op je account.")
        case .mqtt(let detail):
            return String(localized: "Kon geen verbinding maken met je TV-box (\(detail)).")
        }
    }

    /// Maakt van een willekeurige fout een begrijpelijke melding.
    static func friendly(_ error: Error) -> HorizonError? {
        if let e = error as? HorizonError { return e }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
                 .internationalRoamingOff, .cannotFindHost, .dnsLookupFailed:
                return .offline
            case .timedOut:
                return .timeout
            default:
                return nil
            }
        }
        return nil
    }

    static func message(for error: Error) -> String {
        friendly(error)?.localizedDescription ?? error.localizedDescription
    }
}

/// REST-client voor het Liberty Global "Horizon / Spark" platform dat Telenet gebruikt.
///
/// Flow:
/// 1. refresh token  -> access token + householdId (`/auth-service/v1/authorization/refresh`)
/// 2. backoffice.json -> URL's van alle diensten (o.a. mqttBroker)
/// 3. `/v1/mqtt/token` -> wachtwoord voor de MQTT-broker
/// 4. `/v1/customer/{householdId}` -> lijst met gekoppelde TV-boxen
actor HorizonAPI {
    static var baseURL: URL { Provider.current.baseURL }
    static var country: String { Provider.current.country }
    private static let refreshKey = "telenet.refreshToken"
    private static let sessionKey = "horizon.session"

    /// Access token + huishouden, gedeeld met de widgets zodat die niet telkens het
    /// (roterende) refresh token hoeven te gebruiken.
    private struct Session: Codable {
        var householdId: String
        var accessToken: String
        var fetched: Date
    }

    private let session: URLSession
    private let cookies: HTTPCookieStorage
    private var services: [String: String] = [:]

    private(set) var householdId: String?
    private var profileId: String?
    private var language = "nl"
    private var accessToken: String?
    private var accessTokenFetched: Date?

    init() {
        let config = URLSessionConfiguration.ephemeral
        cookies = config.httpCookieStorage ?? HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        session = URLSession(configuration: config)
    }

    // MARK: - Refresh token opslag

    static var storedRefreshToken: String? {
        get { Keychain.get(refreshKey) }
        set { Keychain.set(newValue, for: refreshKey) }
    }

    // MARK: - Authenticatie

    @discardableResult
    func authenticate() async throws -> String {
        guard let refresh = Self.storedRefreshToken, !refresh.isEmpty else {
            throw HorizonError.notLoggedIn
        }
        var request = URLRequest(url: Self.baseURL.appending(path: "/auth-service/v1/authorization/refresh"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["refreshToken": refresh])

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let err = try? JSONDecoder().decode(AuthErrorResponse.self, from: data)
            if status == 401 || err?.error?.statusCode == 97401 || err?.error?.statusCode == 97402 {
                throw HorizonError.invalidToken
            }
            throw HorizonError.http(status, err?.error?.message)
        }
        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        householdId = auth.householdId
        accessToken = auth.accessToken
        accessTokenFetched = Date()
        // Het platform roteert refresh tokens: altijd het nieuwe bewaren.
        Self.storedRefreshToken = auth.refreshToken
        storeSession()
        return auth.householdId
    }

    private func storeSession() {
        guard let hh = householdId, let token = accessToken, let fetched = accessTokenFetched,
              let data = try? JSONEncoder().encode(Session(householdId: hh, accessToken: token, fetched: fetched))
        else { return }
        Keychain.set(String(decoding: data, as: UTF8.self), for: Self.sessionKey)
    }

    private func loadStoredSession() {
        guard accessToken == nil, let raw = Keychain.get(Self.sessionKey),
              let session = try? JSONDecoder().decode(Session.self, from: Data(raw.utf8)) else { return }
        householdId = session.householdId
        accessToken = session.accessToken
        accessTokenFetched = session.fetched
    }

    private func ensureAuthenticated() async throws {
        loadStoredSession()
        // Access tokens zijn ±2 uur geldig; we vernieuwen ruim op tijd.
        if accessToken == nil || (accessTokenFetched.map { Date().timeIntervalSince($0) > 3000 } ?? true) {
            try await authenticate()
        }
    }

    /// Huishouden-ID, zo nodig na aanmelden.
    func ensureHousehold() async throws -> String {
        try await ensureAuthenticated()
        guard let hh = householdId else { throw HorizonError.notLoggedIn }
        return hh
    }

    // MARK: - Generieke GET

    private func get(_ url: URL, retry: Bool = true) async throws -> Any {
        try await ensureAuthenticated()
        injectAccessCookie(for: url)
        let request = URLRequest(url: url)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && retry {
            accessToken = nil
            accessTokenFetched = nil
            Keychain.set(nil, for: Self.sessionKey)
            try await authenticate()
            return try await get(url, retry: false)
        }
        guard (200..<300).contains(status) else { throw HorizonError.http(status, nil) }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// Het platform verwacht het access token als `ACCESSTOKEN` cookie. De auth-service
    /// zet die normaal zelf, maar voor andere hosts voegen we hem voor de zekerheid toe.
    private func injectAccessCookie(for url: URL) {
        guard let token = accessToken, let host = url.host else { return }
        let existing = cookies.cookies(for: url) ?? []
        if existing.contains(where: { $0.name == "ACCESSTOKEN" && $0.value == token }) { return }
        if let cookie = HTTPCookie(properties: [
            .name: "ACCESSTOKEN", .value: token, .domain: host, .path: "/", .secure: "TRUE",
        ]) {
            cookies.setCookie(cookie)
        }
    }

    // MARK: - Configuratie

    func serviceURL(_ name: String) async throws -> String {
        if services.isEmpty {
            let url = Self.baseURL.appending(path: "/\(Self.country)/en/config-service/conf/web/backoffice.json")
            guard let json = try await get(url) as? [String: Any] else { throw HorizonError.badResponse }
            for (key, value) in json {
                if let dict = value as? [String: Any], let u = dict["URL"] as? String {
                    services[key] = u
                }
            }
        }
        guard let url = services[name] else { throw HorizonError.missingService(name) }
        return url
    }

    func mqttBrokerURL() async throws -> URL {
        let raw = try await serviceURL("mqttBroker")
        guard let url = URL(string: raw) else { throw HorizonError.badResponse }
        return url
    }

    func mqttToken() async throws -> String {
        let base = try await serviceURL("authorizationService")
        guard let url = URL(string: base + "/v1/mqtt/token"),
              let json = try await get(url) as? [String: Any],
              let token = json["token"] as? String else { throw HorizonError.badResponse }
        return token
    }

    // MARK: - Klantgegevens

    struct CustomerInfo {
        var boxes: [SetTopBox]
        var cityId: Int?
        var language: String
        var profileId: String?
        var favoriteChannelIds: [String]
    }

    func customer() async throws -> CustomerInfo {
        try await ensureAuthenticated()
        guard let hh = householdId else { throw HorizonError.notLoggedIn }
        let base = try await serviceURL("personalizationService")
        guard let url = URL(string: base + "/v1/customer/\(hh)?with=profiles%2Cdevices"),
              let json = try await get(url) as? [String: Any] else { throw HorizonError.badResponse }

        let devices = (json["assignedDevices"] as? [[String: Any]]) ?? []
        let boxes: [SetTopBox] = devices.compactMap { d in
            guard let id = d["deviceId"] as? String else { return nil }
            let settings = d["settings"] as? [String: Any]
            let name = (settings?["deviceFriendlyName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return SetTopBox(id: id, name: name, platform: d["platformType"] as? String)
        }
        let profiles = (json["profiles"] as? [[String: Any]]) ?? []
        let profile = profiles.first
        let lang = (profile?["options"] as? [String: Any])?["lang"] as? String ?? "nl"
        let favorites = (profile?["favoriteChannels"] as? [String]) ?? []
        profileId = profile?["profileId"] as? String
        self.language = lang
        return CustomerInfo(boxes: boxes, cityId: json["cityId"] as? Int, language: lang,
                            profileId: profileId, favoriteChannelIds: favorites)
    }

    func channels(cityId: Int, language: String) async throws -> [Channel] {
        let base = try await serviceURL("linearService")
        guard let url = URL(string: base + "/v2/channels?cityId=\(cityId)&language=\(language)&productClass=Orion-DASH"),
              let list = try await get(url) as? [[String: Any]] else { throw HorizonError.badResponse }
        return list.compactMap { c in
            guard let id = c["id"] as? String, let name = c["name"] as? String else { return nil }
            let number = (c["logicalChannelNumber"] as? Int) ?? Int("\(c["logicalChannelNumber"] ?? "")") ?? 0
            let logo = ((c["logo"] as? [String: Any])?["focused"] as? String).flatMap(URL.init(string:))
            return Channel(id: id, number: number, name: name, logoURL: logo, isRadio: (c["isRadio"] as? Bool) ?? false)
        }
        .sorted { $0.number < $1.number }
    }

    /// Lengte van één blok in de programmagids (6 uur, uitgelijnd op UTC 00/06/12/18 u).
    static let epgSegmentDuration: TimeInterval = 6 * 3600

    static func epgSegmentStart(for date: Date) -> Date {
        let t = (date.timeIntervalSince1970 / epgSegmentDuration).rounded(.down) * epgSegmentDuration
        return Date(timeIntervalSince1970: t)
    }

    /// Haalt één blok van de programmagids op: per zender-ID de programma's in dat blok.
    /// Dit is een publiek, statisch bestand (geen aanmelding nodig).
    func epgSegment(start: Date, language: String) async throws -> [String: [EPGProgram]] {
        let base = try await serviceURL("epgPackager-lite")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHH'0000'"
        guard let url = URL(string: "\(base)/\(Self.country)/\(language)/events/segments/\(formatter.string(from: start))") else {
            throw HorizonError.badResponse
        }
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw HorizonError.http(status, nil) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["entries"] as? [[String: Any]] else { throw HorizonError.badResponse }

        var result: [String: [EPGProgram]] = [:]
        for entry in entries {
            guard let channelId = entry["channelId"] as? String,
                  let events = entry["events"] as? [[String: Any]] else { continue }
            result[channelId] = events.compactMap { event in
                guard let title = event["title"] as? String,
                      let start = (event["startTime"] as? NSNumber)?.doubleValue,
                      let end = (event["endTime"] as? NSNumber)?.doubleValue, end > start else { return nil }
                return EPGProgram(title: title,
                                  start: Date(timeIntervalSince1970: start),
                                  end: Date(timeIntervalSince1970: end))
            }
        }
        return result
    }

    // MARK: - Opnames

    /// Alle opnames (losse opnames, seizoenen en reeksen), nieuwste eerst.
    func recordings() async throws -> [Recording] {
        let hh = try await ensureHousehold()
        if profileId == nil { _ = try? await customer() }
        let base = try await serviceURL("recordingService")
        let query = "isAdult=false&offset=0&limit=100&sort=time&sortOrder=desc"
            + "&profileId=\(profileId ?? "")&language=\(language)"
        guard let url = URL(string: "\(base)/customers/\(hh)/recordings?\(query)") else { throw HorizonError.badResponse }
        return Self.parseRecordings(try await get(url))
    }

    /// Afleveringen van een opgenomen reeks of seizoen.
    func episodes(showId: String, channelId: String) async throws -> [Recording] {
        let hh = try await ensureHousehold()
        if profileId == nil { _ = try? await customer() }
        let base = try await serviceURL("recordingService")
        let query = "source=recording&isAdult=false&offset=0&limit=100&profileId=\(profileId ?? "")"
            + "&language=\(language)&channelId=\(channelId)&sort=time&sortOrder=asc"
        let encodedShow = showId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? showId
        guard let url = URL(string: "\(base)/customers/\(hh)/episodes/shows/\(encodedShow)?\(query)") else {
            throw HorizonError.badResponse
        }
        return Self.parseRecordings(try await get(url))
    }

    /// Gebruikte en totale opnameruimte (in MB).
    func recordingQuota() async throws -> RecordingQuota {
        let hh = try await ensureHousehold()
        let base = try await serviceURL("recordingService")
        guard let url = URL(string: "\(base)/customers/\(hh)/quota"),
              let json = try await get(url) as? [String: Any] else { throw HorizonError.badResponse }
        return RecordingQuota(quota: Self.number(json["quota"]) ?? 0, occupied: Self.number(json["occupied"]) ?? 0)
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private static func date(_ value: Any?) -> Date? {
        if let n = number(value) { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
        guard let s = value as? String else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: s)
    }

    static func parseRecordings(_ json: Any) -> [Recording] {
        let list: [[String: Any]]
        if let dict = json as? [String: Any] {
            list = (dict["data"] as? [[String: Any]]) ?? (dict["episodes"] as? [[String: Any]]) ?? []
        } else {
            list = (json as? [[String: Any]]) ?? []
        }
        return list.compactMap { (r: [String: Any]) -> Recording? in
            guard let id = r["id"] as? String ?? r["episodeId"] as? String else { return nil }
            let type = (r["type"] as? String ?? "single").lowercased()
            let episode = r["mostRelevantEpisode"] as? [String: Any]
            let season = (r["seasonNumber"] as? Int)
            let episodeNumber = (r["episodeNumber"] as? Int)
            var subtitle = r["episodeTitle"] as? String
            if subtitle == nil, let season, let episodeNumber {
                subtitle = "S\(season) E\(episodeNumber)"
            }
            return Recording(
                id: id,
                title: r["title"] as? String ?? r["showTitle"] as? String ?? "?",
                subtitle: subtitle,
                channelId: r["channelId"] as? String ?? episode?["channelId"] as? String,
                posterURL: ((r["poster"] as? [String: Any])?["url"] as? String).flatMap(URL.init(string:)),
                state: Recording.State(rawValue: (r["recordingState"] as? String ?? "").lowercased()) ?? .unknown,
                kind: Recording.Kind(rawValue: type) ?? .single,
                start: Self.date(r["startTime"]) ?? Self.date(episode?["startTime"]),
                duration: Self.number(r["duration"]),
                showId: r["showId"] as? String,
                episodeCount: r["noOfEpisodes"] as? Int
            )
        }
    }

    /// Vergeet de huidige sessie (bv. bij aanmelden met een ander account of een andere aanbieder).
    func resetSession() {
        Keychain.set(nil, for: Self.sessionKey)
        accessToken = nil
        accessTokenFetched = nil
        householdId = nil
        profileId = nil
        services = [:]
        cookies.cookies?.forEach(cookies.deleteCookie)
    }

    func logout() {
        Self.storedRefreshToken = nil
        Keychain.set(nil, for: Self.sessionKey)
        profileId = nil
        accessToken = nil
        householdId = nil
        services = [:]
        cookies.cookies?.forEach(cookies.deleteCookie)
    }
}
