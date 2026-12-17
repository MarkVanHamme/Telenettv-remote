import Foundation

/// Een TV-box (set-top box) gekoppeld aan het huishouden.
struct SetTopBox: Identifiable, Hashable {
    let id: String            // deviceId, bv. "3C36E4-EOSSTB-00xxxxxxxxxx"
    let name: String
    let platform: String?

    var modelDescription: String {
        switch platform {
        case "EOS", "HORIZON": return "Arris DCX960"
        case "EOS2": return "Humax 2008C"
        case "APOLLO": return "Arris VIP5002W"
        default: return platform ?? String(localized: "TV-box")
        }
    }
}

enum BoxPowerState: String {
    case running = "ONLINE_RUNNING"
    case standby = "ONLINE_STANDBY"
    case offline = "OFFLINE_NETWORK_STANDBY"
    case unknown

    var label: String {
        switch self {
        case .running: return String(localized: "Aan")
        case .standby: return String(localized: "Stand-by")
        case .offline: return String(localized: "Offline")
        case .unknown: return String(localized: "Onbekend")
        }
    }
}

struct Channel: Identifiable, Hashable {
    let id: String
    let number: Int
    let name: String
    let logoURL: URL?
    let isRadio: Bool
}

/// Een programma uit de programmagids (EPG).
struct EPGProgram: Hashable {
    let title: String
    let start: Date
    let end: Date

    /// Voortgang tussen 0 en 1 op het gegeven moment.
    func progress(at date: Date) -> Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(max(date.timeIntervalSince(start) / total, 0), 1)
    }

    var timeRange: String {
        "\(start.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))"
    }
}

/// Wat er momenteel op de box speelt (afgeleid uit `CPE.uiStatus`).
struct NowPlaying: Equatable {
    var uiStatus: String?
    var sourceType: String?
    var channelId: String?
    var appName: String?
}

/// Antwoord van `/auth-service/v1/authorization(/refresh)`.
struct AuthResponse: Decodable {
    let householdId: String
    let accessToken: String
    let refreshToken: String
    let refreshTokenExpiry: Int?
    let username: String?
}

struct AuthErrorResponse: Decodable {
    struct Inner: Decodable {
        let statusCode: Int?
        let message: String?
    }
    let error: Inner?
}

/// Een opname in de cloud-recorder.
struct Recording: Identifiable, Hashable {
    enum State: String {
        case recorded
        case ongoing
        case planned
        case unknown
    }

    enum Kind: String {
        case single
        case season
        case show
    }

    let id: String
    let title: String
    let subtitle: String?
    let channelId: String?
    let posterURL: URL?
    let state: State
    let kind: Kind
    let start: Date?
    let duration: Double?
    let showId: String?
    let episodeCount: Int?

    /// Reeksen en seizoenen bevatten afleveringen; enkel losse opnames kun je afspelen.
    var isGroup: Bool { kind != .single && showId != nil }
}

struct RecordingQuota: Equatable {
    let quota: Double
    let occupied: Double

    var fraction: Double { quota > 0 ? min(occupied / quota, 1) : 0 }
}

/// Een commando voor de TV-box, verstuurd via MQTT naar `{householdId}/{boxId}`.
enum HorizonCommand: Equatable {
    case key(RemoteKey)
    case tune(channelId: String)
    case playRecording(id: String)

    func payload(boxId: String, clientId: String, deviceName: String) -> [String: Any] {
        let id = MQTTClient.randomClientId(length: 8)
        switch self {
        case .key(let key):
            return [
                "type": "CPE.KeyEvent",
                "runtimeType": "key",
                "id": id,
                "source": boxId.lowercased(),
                "status": ["w3cKey": key.rawValue, "eventType": "keyDownUp"],
            ]
        case .tune(let channelId):
            return [
                "id": id,
                "type": "CPE.pushToTV",
                "source": ["clientId": clientId, "friendlyDeviceName": deviceName],
                "status": [
                    "sourceType": "linear",
                    "source": ["channelId": channelId],
                    "relativePosition": 0,
                    "speed": 1,
                ],
            ]
        case .playRecording(let recordingId):
            return [
                "id": id,
                "type": "CPE.pushToTV",
                "source": ["clientId": clientId, "friendlyDeviceName": deviceName],
                "status": [
                    "sourceType": "nDVR",
                    "source": ["recordingId": recordingId],
                    "relativePosition": 0,
                ],
            ]
        }
    }
}
