import Foundation

enum BraviaError: LocalizedError {
    case notConfigured
    case unreachable
    case unauthorized
    case api(Int, String?)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return String(localized: "Vul het IP-adres en de sleutel van je TV in bij Instellingen.")
        case .unreachable:
            return String(localized: "TV niet bereikbaar. Zit je iPhone op je thuiswifi en staat 'Op afstand starten' aan op de TV?")
        case .unauthorized:
            return String(localized: "De TV weigert de sleutel. Controleer de vooraf gedeelde sleutel (PSK).")
        case .api(let code, let message):
            let detail = message.map { ": \($0)" } ?? ""
            return String(localized: "TV-fout \(String(code))\(detail)")
        }
    }
}

/// Bediening van een Sony Bravia (Android TV) via het lokale netwerk.
///
/// Gebruikt de "IP control"-API van de TV met een vooraf gedeelde sleutel (PSK):
/// - JSON-RPC op `http://<tv>/sony/<dienst>` voor aan/uit en ingangen
/// - IRCC (SOAP) op `http://<tv>/sony/IRCC` voor afstandsbedieningstoetsen zoals volume.
///   Die gaan via HDMI-CEC ook naar een aangesloten soundbar.
///
/// Op de TV: Netwerk → Thuisnetwerk → IP-besturing → Authenticatie "Normaal en vooraf
/// gedeelde sleutel", een sleutel invullen, en "Op afstand starten" aanzetten.
struct BraviaClient {
    let host: String
    let psk: String

    enum IRCC {
        static let volumeUp = "AAAAAQAAAAEAAAASAw=="
        static let volumeDown = "AAAAAQAAAAEAAAATAw=="
        static let mute = "AAAAAQAAAAEAAAAUAw=="
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    // MARK: - Commando's

    func isPoweredOn() async throws -> Bool {
        let result = try await call("system", "getPowerStatus")
        return ((result.first as? [String: Any])?["status"] as? String) == "active"
    }

    func setPower(_ on: Bool) async throws {
        try await call("system", "setPowerStatus", params: [["status": on]])
    }

    func setHDMIInput(port: Int) async throws {
        try await call("avContent", "setPlayContent", params: [["uri": "extInput:hdmi?port=\(port)"]])
    }

    func sendIRCC(_ code: String) async throws {
        var request = URLRequest(url: try url("/sony/IRCC"))
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("\"urn:schemas-sony-com:service:IRCC:1#X_SendIRCC\"", forHTTPHeaderField: "SOAPACTION")
        request.setValue(psk, forHTTPHeaderField: "X-Auth-PSK")
        request.httpBody = Data("""
        <?xml version="1.0"?>\
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
        s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
        <u:X_SendIRCC xmlns:u="urn:schemas-sony-com:service:IRCC:1">\
        <IRCCCode>\(code)</IRCCCode></u:X_SendIRCC></s:Body></s:Envelope>
        """.utf8)
        let (_, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 403 { throw BraviaError.unauthorized }
        guard (200..<300).contains(status) else { throw BraviaError.api(status, nil) }
    }

    // MARK: - Intern

    private func url(_ path: String) throws -> URL {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let url = URL(string: "http://\(trimmed)\(path)") else {
            throw BraviaError.notConfigured
        }
        return url
    }

    @discardableResult
    private func call(_ service: String, _ method: String,
                      params: [Any] = [], version: String = "1.0") async throws -> [Any] {
        var request = URLRequest(url: try url("/sony/\(service)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(psk, forHTTPHeaderField: "X-Auth-PSK")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "method": method, "id": 1, "params": params, "version": version,
        ])
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 403 { throw BraviaError.unauthorized }
        if let error = json?["error"] as? [Any] {
            let code = error.first as? Int ?? status
            if code == 403 { throw BraviaError.unauthorized }
            throw BraviaError.api(code, error.dropFirst().first as? String)
        }
        guard (200..<300).contains(status) else { throw BraviaError.api(status, nil) }
        return json?["result"] as? [Any] ?? []
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await Self.session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost,
                 .notConnectedToInternet, .dnsLookupFailed:
                throw BraviaError.unreachable
            default:
                throw error
            }
        }
    }
}
