import CryptoKit
import Foundation

// MARK: - Samsung

/// Samsung Smart TV (Tizen, 2016 en later) via de websocket-API op poort 8002.
/// De eerste keer vraagt de TV op het scherm om toestemming en geeft dan een token.
actor SamsungTV: TVClient {
    private static let appName = "Belgian TV Remote"

    private let host: String
    private var token: String?
    private let onToken: @Sendable (String) -> Void
    private let transport = LocalTVSession(timeout: 60)
    private var socket: URLSessionWebSocketTask?

    init(host: String, token: String?, onToken: @escaping @Sendable (String) -> Void) {
        self.host = host
        self.token = token
        self.onToken = onToken
    }

    /// Maakt een nieuwe verbinding; de TV vraagt om toestemming als er nog geen token is.
    func pair() async throws {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        _ = try await connect()
    }

    func isPoweredOn() async throws -> Bool {
        guard let url = URL(string: "http://\(host):8001/api/v2/") else { throw TVError.notConfigured }
        let (status, object) = try await LocalTVSession.shared.json("GET", url)
        guard status == 200 else { throw TVError.unreachable }
        // Toestellen vanaf 2018 melden "on" of "standby"; oudere antwoorden enkel als ze aan staan.
        let state = findJSONValue(object, key: "PowerState") as? String
        return state.map { $0 == "on" } ?? true
    }

    func setPower(_ on: Bool) async throws {
        do {
            try await key("KEY_POWER")
        } catch TVError.unreachable where on {
            throw TVError.cannotPowerOn(.samsung)
        }
    }

    func send(_ command: TVCommand) async throws {
        switch command {
        case .volumeUp: try await key("KEY_VOLUP")
        case .volumeDown: try await key("KEY_VOLDOWN")
        case .mute: try await key("KEY_MUTE")
        }
    }

    private func key(_ code: String) async throws {
        let message: [String: Any] = [
            "method": "ms.remote.control",
            "params": ["Cmd": "Click", "DataOfCmd": code, "Option": "false", "TypeOfRemote": "SendRemoteKey"],
        ]
        let ws = try await connect()
        do {
            try await ws.sendJSON(message)
        } catch {
            // Oude verbinding was verbroken: één keer opnieuw proberen.
            socket = nil
            try await connect().sendJSON(message)
        }
    }

    private func connect() async throws -> URLSessionWebSocketTask {
        if let socket, socket.state == .running { return socket }
        var components = URLComponents()
        components.scheme = "wss"
        components.host = host
        components.port = 8002
        components.path = "/api/v2/channels/samsung.remote.control"
        var query = [URLQueryItem(name: "name", value: Data(Self.appName.utf8).base64EncodedString())]
        if let token { query.append(URLQueryItem(name: "token", value: token)) }
        components.queryItems = query
        guard let url = components.url else { throw TVError.notConfigured }

        let ws = transport.urlSession.webSocketTask(with: url)
        ws.resume()
        let hadToken = token != nil
        while true {
            let message: [String: Any]
            do {
                // Zonder token wacht de TV tot je op het scherm op Toestaan tikt.
                message = try await ws.receiveJSON(timeout: hadToken ? 8 : 45)
            } catch {
                throw hadToken ? TVError.unreachable : TVError.pairingTimeout
            }
            switch message["event"] as? String {
            case "ms.channel.connect":
                let data = message["data"] as? [String: Any]
                let newToken = (data?["token"] as? String) ?? (data?["token"] as? Int).map(String.init)
                if let newToken, newToken != token {
                    token = newToken
                    onToken(newToken)
                }
                socket = ws
                return ws
            case "ms.channel.unauthorized":
                ws.cancel(with: .goingAway, reason: nil)
                throw TVError.pairingRejected
            case "ms.channel.timeOut":
                ws.cancel(with: .goingAway, reason: nil)
                throw TVError.pairingTimeout
            default:
                continue
            }
        }
    }
}

// MARK: - LG

/// LG-TV met webOS via de SSAP-websocket (wss op poort 3001, of ws op 3000 bij oudere
/// toestellen). De eerste keer vraagt de TV op het scherm om toestemming en geeft dan een
/// client-sleutel.
actor LGTV: TVClient {
    private let host: String
    private var clientKey: String?
    private let onKey: @Sendable (String) -> Void
    private let transport = LocalTVSession(timeout: 90)
    private var socket: URLSessionWebSocketTask?
    private var counter = 0

    init(host: String, clientKey: String?, onKey: @escaping @Sendable (String) -> Void) {
        self.host = host
        self.clientKey = clientKey
        self.onKey = onKey
    }

    func pair() async throws {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        _ = try await connect()
    }

    func isPoweredOn() async throws -> Bool {
        // Zonder koppeling niet verbinden: dat zou telkens een vraag op de TV tonen.
        guard clientKey != nil else { throw TVError.notPaired }
        let payload = try await request("com.webos.service.tvpower/power/getPowerState")
        let state = payload["state"] as? String
        // "Active" = beeld aan. Bij oudere toestellen ontbreekt dit: verbonden = aan.
        return state.map { $0 == "Active" } ?? true
    }

    func setPower(_ on: Bool) async throws {
        guard !on else { throw TVError.cannotPowerOn(.lg) }
        try await fire("system/turnOff")
    }

    func send(_ command: TVCommand) async throws {
        switch command {
        case .volumeUp: try await fire("audio/volumeUp")
        case .volumeDown: try await fire("audio/volumeDown")
        case .mute:
            let status = try await request("audio/getStatus")
            let muted = status["mute"] as? Bool ?? findJSONValue(status, key: "muteStatus") as? Bool ?? false
            try await fire("audio/setMute", ["mute": !muted])
        }
    }

    // MARK: Verzoeken

    /// Stuurt een verzoek zonder op het antwoord te wachten (sneller voor volumetoetsen).
    private func fire(_ uri: String, _ payload: [String: Any] = [:]) async throws {
        _ = try await sendRequest(uri, payload)
    }

    private func request(_ uri: String, _ payload: [String: Any] = [:]) async throws -> [String: Any] {
        let (ws, id) = try await sendRequest(uri, payload)
        let response = try await receive(ws, id: id, timeout: 5)
        if response["type"] as? String == "error" {
            throw TVError.api(0, response["error"] as? String)
        }
        return response["payload"] as? [String: Any] ?? [:]
    }

    private func sendRequest(_ uri: String, _ payload: [String: Any]) async throws -> (URLSessionWebSocketTask, String) {
        counter += 1
        let id = "req_\(counter)"
        let message: [String: Any] = ["id": id, "type": "request", "uri": "ssap://\(uri)", "payload": payload]
        var ws = try await connect()
        do {
            try await ws.sendJSON(message)
        } catch {
            socket = nil
            ws = try await connect()
            try await ws.sendJSON(message)
        }
        return (ws, id)
    }

    /// Leest berichten tot het antwoord met `id` binnenkomt.
    private func receive(_ ws: URLSessionWebSocketTask, id: String, timeout: Double) async throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw TVError.unreachable }
            let message = try await ws.receiveJSON(timeout: remaining)
            if message["id"] as? String == id { return message }
        }
    }

    // MARK: Verbinden en koppelen

    private func connect() async throws -> URLSessionWebSocketTask {
        if let socket, socket.state == .running { return socket }
        var lastError: Error = TVError.unreachable
        for address in ["wss://\(host):3001", "ws://\(host):3000"] {
            guard let url = URL(string: address) else { continue }
            do {
                let ws = try await register(url)
                socket = ws
                return ws
            } catch TVError.pairingRejected {
                throw TVError.pairingRejected
            } catch TVError.pairingTimeout {
                throw TVError.pairingTimeout
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func register(_ url: URL) async throws -> URLSessionWebSocketTask {
        let ws = transport.urlSession.webSocketTask(with: url)
        ws.resume()
        do {
            // Nieuwere webOS-versies willen eerst de systeeminfo zien.
            try await ws.sendJSON(["id": "get_sys_info", "type": "request",
                                   "uri": "ssap://system/getSystemInfo", "payload": [String: Any]()])
            _ = try await receive(ws, id: "get_sys_info", timeout: 4)

            var response = try await registerOnce(ws, signed: true)
            if response["type"] as? String == "error" {
                // Nieuwere firmware weigert het ondertekende manifest.
                response = try await registerOnce(ws, signed: false)
            }
            if response["type"] as? String == "response",
               (response["payload"] as? [String: Any])?["pairingType"] as? String == "PROMPT" {
                do {
                    response = try await receive(ws, id: "register_0", timeout: 60)
                } catch {
                    throw TVError.pairingTimeout
                }
            }
            guard response["type"] as? String == "registered" else { throw TVError.pairingRejected }
            if let key = (response["payload"] as? [String: Any])?["client-key"] as? String, key != clientKey {
                clientKey = key
                onKey(key)
            }
            return ws
        } catch {
            ws.cancel(with: .goingAway, reason: nil)
            throw error
        }
    }

    private func registerOnce(_ ws: URLSessionWebSocketTask, signed: Bool) async throws -> [String: Any] {
        var payload = LGManifest.registration(signed: signed)
        if let clientKey { payload["client-key"] = clientKey }
        try await ws.sendJSON(["type": "register", "id": "register_0", "payload": payload])
        return try await receive(ws, id: "register_0", timeout: 10)
    }
}

/// Het registratiemanifest dat ook de officiële LG-apps en Home Assistant gebruiken.
private enum LGManifest {
    static let signature =
        "eyJhbGdvcml0aG0iOiJSU0EtU0hBMjU2Iiwia2V5SWQiOiJ0ZXN0LXNpZ25pbm" +
        "ctY2VydCIsInNpZ25hdHVyZVZlcnNpb24iOjF9.hrVRgjCwXVvE2OOSpDZ58hR" +
        "+59aFNwYDyjQgKk3auukd7pcegmE2CzPCa0bJ0ZsRAcKkCTJrWo5iDzNhMBWRy" +
        "aMOv5zWSrthlf7G128qvIlpMT0YNY+n/FaOHE73uLrS/g7swl3/qH/BGFG2Hu4" +
        "RlL48eb3lLKqTt2xKHdCs6Cd4RMfJPYnzgvI4BNrFUKsjkcu+WD4OO2A27Pq1n" +
        "50cMchmcaXadJhGrOqH5YmHdOCj5NSHzJYrsW0HPlpuAx/ECMeIZYDh6RMqaFM" +
        "2DXzdKX9NmmyqzJ3o/0lkk/N97gfVRLW5hA29yeAwaCViZNCP8iC9aO0q9fQoj" +
        "oa7NQnAtw=="

    static let permissions = [
        "LAUNCH", "LAUNCH_WEBAPP", "APP_TO_APP", "CLOSE", "TEST_OPEN", "TEST_PROTECTED",
        "CONTROL_AUDIO", "CONTROL_DISPLAY", "CONTROL_INPUT_JOYSTICK",
        "CONTROL_INPUT_MEDIA_RECORDING", "CONTROL_INPUT_MEDIA_PLAYBACK", "CONTROL_INPUT_TV",
        "CONTROL_POWER", "CONTROL_TV_SCREEN", "READ_APP_STATUS", "READ_CURRENT_CHANNEL",
        "READ_INPUT_DEVICE_LIST", "READ_NETWORK_STATE", "READ_RUNNING_APPS",
        "READ_TV_CHANNEL_LIST", "WRITE_NOTIFICATION_TOAST", "READ_POWER_STATE",
        "READ_COUNTRY_INFO", "CONTROL_INPUT_TEXT", "CONTROL_MOUSE_AND_KEYBOARD",
        "READ_INSTALLED_APPS", "READ_SETTINGS",
    ]

    static let signedPermissions = [
        "TEST_SECURE", "CONTROL_INPUT_TEXT", "CONTROL_MOUSE_AND_KEYBOARD", "READ_INSTALLED_APPS",
        "READ_LGE_SDX", "READ_NOTIFICATIONS", "SEARCH", "WRITE_SETTINGS",
        "WRITE_NOTIFICATION_ALERT", "CONTROL_POWER", "READ_CURRENT_CHANNEL",
        "READ_RUNNING_APPS", "READ_UPDATE_INFO", "UPDATE_FROM_REMOTE_APP",
        "READ_LGE_TV_INPUT_EVENTS", "READ_TV_CURRENT_TIME",
    ]

    static func registration(signed: Bool) -> [String: Any] {
        var manifest: [String: Any] = ["appVersion": "1.1", "manifestVersion": 1]
        if signed {
            manifest["permissions"] = permissions
            manifest["signatures"] = [["signature": signature, "signatureVersion": 1]]
            manifest["signed"] = [
                "appId": "com.lge.test",
                "created": "20140509",
                "localizedAppNames": ["": "LG Remote App"],
                "localizedVendorNames": ["": "LG Electronics"],
                "permissions": signedPermissions,
                "serial": "2f930e2d2cfe083771f68e4fe7bb07",
                "vendorId": "com.lge",
            ] as [String: Any]
        } else {
            manifest["permissions"] = Array(Set(permissions + signedPermissions)).sorted()
        }
        return ["forcePairing": false, "pairingType": "PROMPT", "manifest": manifest]
    }
}

// MARK: - Philips

/// Gegevens om met een Philips-TV te praten. API 6 (Android TV) gebruikt HTTPS met een
/// login die je bij het koppelen krijgt; API 1 (oudere Smart TV's) heeft geen login nodig.
struct PhilipsCredentials: Codable, Sendable {
    var api: Int
    var user: String?
    var password: String?
}

/// Een gestarte koppeling die wacht op de pincode van het TV-scherm.
struct PhilipsPairing: Sendable {
    let deviceId: String
    let authKey: String
    let timestamp: Int
    let device: [String: String]
}

/// Philips-TV via de JointSpace-API (poort 1926 met HTTPS, of 1925 bij oudere toestellen).
struct PhilipsTV: TVClient {
    /// Gedeelde sleutel voor de handtekening bij het koppelen (JointSpace-documentatie).
    private static let sharedKey = Data(base64Encoded:
        "ZmVay1EQVFOaZhwQ4Kv81ypLAZNczV9sG4KkseXWn1NEk6cXmPKO/MCa9sryslvLCFMnNe4Z4CPXzToowvhHvA==")!

    let host: String
    let credentials: PhilipsCredentials
    private let transport: LocalTVSession

    init(host: String, credentials: PhilipsCredentials) {
        self.host = host
        self.credentials = credentials
        transport = LocalTVSession(user: credentials.user, password: credentials.password)
    }

    func isPoweredOn() async throws -> Bool {
        do {
            let state = try await call("GET", "powerstate") as? [String: Any]
            return (state?["powerstate"] as? String).map { $0 == "On" } ?? true
        } catch TVError.api {
            // API 1 kent geen powerstate: antwoordt hij, dan staat hij aan.
            return true
        }
    }

    func setPower(_ on: Bool) async throws {
        do {
            _ = try await call("POST", "powerstate", ["powerstate": on ? "On" : "Standby"])
        } catch {
            do {
                try await key("Standby")
            } catch TVError.unreachable where on {
                throw TVError.cannotPowerOn(.philips)
            }
        }
    }

    func send(_ command: TVCommand) async throws {
        switch command {
        case .volumeUp: try await key("VolumeUp")
        case .volumeDown: try await key("VolumeDown")
        case .mute: try await key("Mute")
        }
    }

    private func key(_ name: String) async throws {
        _ = try await call("POST", "input/key", ["key": name])
    }

    private func call(_ method: String, _ path: String, _ body: Any? = nil) async throws -> Any? {
        guard let url = Self.url(host: host, api: credentials.api, path: path) else { throw TVError.notConfigured }
        let (status, object) = try await transport.json(method, url, body: body)
        if status == 401 || status == 403 { throw TVError.unauthorized }
        guard (200..<300).contains(status) else { throw TVError.api(status, nil) }
        return object
    }

    private static func url(host: String, api: Int, path: String) -> URL? {
        api >= 6
            ? URL(string: "https://\(host):1926/6/\(path)")
            : URL(string: "http://\(host):1925/1/\(path)")
    }

    // MARK: Koppelen

    /// Zoekt uit welke API de TV spreekt. Geeft `nil` terug als er geen koppeling nodig is
    /// (API 1), anders de gestarte koppeling: de TV toont dan een pincode.
    static func startPairing(host: String) async throws -> PhilipsPairing? {
        let session = LocalTVSession.shared
        var system: [String: Any]?
        if let url = url(host: host, api: 6, path: "system"),
           let result = try? await session.json("GET", url), result.0 == 200 {
            system = result.1 as? [String: Any]
        } else if let url = url(host: host, api: 1, path: "system"),
                  let result = try? await session.json("GET", url), result.0 == 200 {
            return nil
        } else {
            throw TVError.unreachable
        }

        let deviceId = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let device = [
            "device_name": "iPhone",
            "device_os": "iOS",
            "type": "native",
            "id": deviceId,
            "app_id": "be.telenetremote.app",
            "app_name": "Belgian TV Remote",
        ]
        var access: [String: Any] = ["scope": ["read", "write", "control"]]
        if let featuring = system?["featuring"] { access["featuring"] = featuring }

        guard let url = url(host: host, api: 6, path: "pair/request") else { throw TVError.notConfigured }
        let (_, object) = try await session.json("POST", url, body: ["access": access, "device": device])
        let response = object as? [String: Any]
        guard response?["error_id"] as? String == "SUCCESS",
              let authKey = response?["auth_key"] as? String,
              let timestamp = (response?["timestamp"] as? Int) ?? Int(response?["timestamp"] as? String ?? "")
        else {
            throw TVError.api(0, response?["error_text"] as? String ?? response?["error_id"] as? String)
        }
        return PhilipsPairing(deviceId: deviceId, authKey: authKey, timestamp: timestamp, device: device)
    }

    /// Rondt de koppeling af met de pincode van het TV-scherm.
    static func finishPairing(host: String, pairing: PhilipsPairing, pin: String) async throws -> PhilipsCredentials {
        let code = HMAC<Insecure.SHA1>.authenticationCode(
            for: Data("\(pairing.timestamp)\(pin)".utf8), using: SymmetricKey(data: sharedKey))
        let auth: [String: Any] = [
            "auth_appId": "1",
            "auth_timestamp": pairing.timestamp,
            "auth_signature": Data(code).base64EncodedString(),
            "pin": pin,
        ]
        let session = LocalTVSession(user: pairing.deviceId, password: pairing.authKey)
        guard let url = url(host: host, api: 6, path: "pair/grant") else { throw TVError.notConfigured }
        let (status, object) = try await session.json("POST", url, body: ["auth": auth, "device": pairing.device])
        let response = object as? [String: Any]
        guard response?["error_id"] as? String == "SUCCESS" else {
            if status == 401 || status == 403 { throw TVError.pairingRejected }
            throw TVError.api(status, response?["error_text"] as? String ?? response?["error_id"] as? String)
        }
        return PhilipsCredentials(api: 6, user: pairing.deviceId, password: pairing.authKey)
    }
}

// MARK: - Bang & Olufsen

/// Bang & Olufsen BeoVision via de BeoPlay-API op poort 8080 (geen koppeling nodig).
struct BeoTV: TVClient {
    let host: String

    func isPoweredOn() async throws -> Bool {
        let object = try await call("GET", "BeoDevice/powerManagement/standby")
        return (findJSONValue(object, key: "powerState") as? String) == "on"
    }

    func setPower(_ on: Bool) async throws {
        if on {
            // B&O kent geen apart "aan"-commando; de aan/uit-toets van de afstandsbediening.
            do {
                _ = try await call("POST", "BeoZone/Zone/Device/TogglePower", ["toBeReleased": false])
            } catch {
                throw TVError.cannotPowerOn(.bangOlufsen)
            }
        } else {
            _ = try await call("PUT", "BeoDevice/powerManagement/standby", ["standby": ["powerState": "standby"]])
        }
    }

    func send(_ command: TVCommand) async throws {
        let volume = try await call("GET", "BeoZone/Zone/Sound/Volume")
        switch command {
        case .volumeUp, .volumeDown:
            let level = (findJSONValue(volume, key: "level") as? Int) ?? 0
            let maximum = (findJSONValue(volume, key: "maximum") as? Int) ?? 90
            let step = command == .volumeUp ? 2 : -2
            let newLevel = min(max(level + step, 0), maximum)
            _ = try await call("PUT", "BeoZone/Zone/Sound/Volume/Speaker/Level", ["level": newLevel])
        case .mute:
            let muted = (findJSONValue(volume, key: "muted") as? Bool) ?? false
            _ = try await call("PUT", "BeoZone/Zone/Sound/Volume/Speaker/Muted", ["muted": !muted])
        }
    }

    private func call(_ method: String, _ path: String, _ body: Any? = nil) async throws -> Any? {
        guard let url = URL(string: "http://\(host):8080/\(path)") else { throw TVError.notConfigured }
        let (status, object) = try await LocalTVSession.shared.json(method, url, body: body)
        guard (200..<300).contains(status) else { throw TVError.api(status, nil) }
        return object
    }
}
