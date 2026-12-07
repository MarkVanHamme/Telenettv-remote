import Foundation
import SwiftUI
import UIKit

/// Centrale app-state: aanmelden, MQTT-verbinding, boxen en het versturen van toetsen.
@MainActor
final class RemoteController: ObservableObject {
    enum Phase: Equatable {
        case loggedOut
        case connecting(String)
        case ready
        case error(String)
    }

    @Published var phase: Phase = .loggedOut
    @Published var boxes: [SetTopBox] = []
    @Published var selectedBoxId: String? {
        didSet {
            UserDefaults.standard.set(selectedBoxId, forKey: "selectedBoxId")
            if let id = selectedBoxId { requestUiStatus(id) }
        }
    }
    @Published var powerStates: [String: BoxPowerState] = [:]
    @Published var nowPlaying: [String: NowPlaying] = [:]
    @Published var channels: [Channel] = []
    /// Programmagids per zender-ID, gesorteerd op begintijd.
    @Published private(set) var programs: [String: [EPGProgram]] = [:]
    @Published var mqttConnected = false
    /// Toont uitleg wanneer je de aan/uit-toets gebruikt terwijl de box offline is.
    @Published var showOfflinePowerNotice = false

    @AppStorage("hapticsEnabled") var hapticsEnabled = true

    private let api = HorizonAPI()
    private var mqtt: MQTTClient?
    private var householdId = ""
    private var reconnectAttempts = 0
    private var reconnectTask: Task<Void, Never>?
    private var epgLanguage = "nl"
    private var loadedEPGSegments: Set<Date> = []
    private var loadingEPGSegments: Set<Date> = []
    private var epgTimer: Task<Void, Never>?

    var selectedBox: SetTopBox? { boxes.first { $0.id == selectedBoxId } }
    var selectedPowerState: BoxPowerState { selectedBoxId.flatMap { powerStates[$0] } ?? .unknown }

    var currentChannel: Channel? {
        guard let id = selectedBoxId, let channelId = nowPlaying[id]?.channelId else { return nil }
        return channels.first { $0.id == channelId }
    }

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            loadDemo()
            return
        }
        #endif
        if HorizonAPI.storedRefreshToken != nil {
            Task { await start() }
        }
    }

    // MARK: - Aanmelden

    func login(refreshToken: String) async {
        HorizonAPI.storedRefreshToken = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        await start()
    }

    func logout() {
        reconnectTask?.cancel()
        epgTimer?.cancel()
        programs = [:]
        loadedEPGSegments = []
        mqtt?.disconnect()
        mqtt = nil
        Task { await api.logout() }
        boxes = []
        channels = []
        powerStates = [:]
        nowPlaying = [:]
        mqttConnected = false
        phase = .loggedOut
    }

    func start() async {
        phase = .connecting("Aanmelden bij Telenet…")
        do {
            householdId = try await api.authenticate()

            phase = .connecting("TV-boxen ophalen…")
            let customer = try await api.customer()
            boxes = customer.boxes
            let saved = UserDefaults.standard.string(forKey: "selectedBoxId")
            selectedBoxId = boxes.first(where: { $0.id == saved })?.id ?? boxes.first?.id

            dlog("boxen: \(boxes.map { "\($0.id) \($0.platform ?? "-")" })")
            phase = .connecting("Verbinden met je TV-box…")
            try await connectMQTT()
            phase = .ready

            if let city = customer.cityId {
                channels = (try? await api.channels(cityId: city, language: customer.language)) ?? []
            }
            epgLanguage = customer.language
            startEPGUpdates()
        } catch HorizonError.invalidToken, HorizonError.notLoggedIn {
            HorizonAPI.storedRefreshToken = nil
            phase = .error("Je Telenet-sessie is verlopen of ongeldig. Meld je opnieuw aan.")
        } catch {
            dlog("start() fout: \(error)")
            phase = .error(error.localizedDescription)
        }
    }

    // MARK: - MQTT

    private func connectMQTT() async throws {
        let url = try await api.mqttBrokerURL()
        let token = try await api.mqttToken()

        mqtt?.disconnect()
        let client = MQTTClient(url: url, clientId: MQTTClient.randomClientId(),
                                username: householdId, password: token)
        client.onStateChange = { [weak self, weak client] state in
            guard let self, let client, client === self.mqtt else { return }
            self.mqttStateChanged(state)
        }
        client.onMessage = { [weak self, weak client] topic, payload in
            guard let self, let client, client === self.mqtt else { return }
            self.handleMessage(topic: topic, payload: payload)
        }
        mqtt = client
        client.connect()
    }

    private func mqttStateChanged(_ state: MQTTClient.State) {
        dlog("MQTT state: \(state)")
        switch state {
        case .connected:
            mqttConnected = true
            reconnectAttempts = 0
            onMQTTConnected()
        case .failed, .disconnected:
            mqttConnected = false
            if case .failed = state, phase == .ready { scheduleReconnect() }
        case .connecting:
            break
        }
    }

    private func onMQTTConnected() {
        guard let mqtt else { return }
        let hh = householdId
        mqtt.subscribe([
            hh,
            "\(hh)/\(mqtt.clientId)",
            "\(hh)/+/status",
        ])
        // Na het abonneren stuurt de broker meteen alle bewaarde statusberichten door.
        // Publiceren we tegelijk iets (waarvan we de echo terugkrijgen), dan schrijft de
        // broker die twee stromen door elkaar en raakt de WebSocket-framing corrupt. Wacht
        // daarom tot de bewaarde berichten binnen zijn voor we ons aanmelden.
        Task { [weak self, weak mqtt] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, let mqtt, mqtt === self.mqtt, self.mqttConnected else { return }
            // Meld deze app aan als "HGO"-client (zoals de Telenet TV-app dat doet).
            mqtt.publish("\(hh)/\(mqtt.clientId)/status", json: [
                "source": mqtt.clientId,
                "state": BoxPowerState.running.rawValue,
                "deviceType": "HGO",
            ])
            // Geen getUiStatus naar boxen die niet aan staan; zodra een box via `/status`
            // meldt dat hij aan staat, vragen we het op.
            self.boxes.filter { self.powerStates[$0.id] == .running }.forEach { self.requestUiStatus($0.id) }
        }
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectAttempts += 1
        let delay = min(pow(2.0, Double(reconnectAttempts)), 60)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            try? await self.connectMQTT() // haalt telkens een vers MQTT-token op
        }
    }

    /// Opnieuw verbinden wanneer de app terug op de voorgrond komt.
    func appBecameActive() {
        guard phase == .ready, !mqttConnected else { return }
        reconnectAttempts = 0
        scheduleReconnect()
    }

    private func handleMessage(topic: String, payload: Data) {
        dlog("MQTT <- \(topic): \(String(decoding: payload.prefix(600), as: UTF8.self))")
        guard let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return }

        if topic.hasSuffix("/status"), let source = json["source"] as? String,
           boxes.contains(where: { $0.id == source }) {
            let raw = (json["state"] as? String ?? "").uppercased()
            let state = BoxPowerState(rawValue: raw) ?? (raw.hasPrefix("OFFLINE") ? .offline : .unknown)
            let previous = powerStates[source]
            powerStates[source] = state
            // Box gaat aan (van stand-by/offline naar aan): eventueel Homey-scène starten.
            // Bij het opstarten van de app (nog geen vorige status) gebeurt er niets.
            if state == .running, previous == .standby || previous == .offline,
               HomeyScene.isEnabled, source == (HomeyScene.boxId ?? selectedBoxId) {
                let name = boxes.first { $0.id == source }?.name ?? source
                dlog("Box \(name) ging aan: Homey-scène starten")
                Task { [weak self] in
                    let result = await HomeyScene.trigger(tag: name)
                    self?.dlog("Homey: \(result)")
                }
            }
            if state == .running { requestUiStatus(source) }
            return
        }

        if json["type"] as? String == "CPE.uiStatus", let source = json["source"] as? String {
            let status = json["status"] as? [String: Any] ?? [:]
            let player = status["playerState"] as? [String: Any]
            let apps = status["appsState"] as? [String: Any]
            nowPlaying[source] = NowPlaying(
                uiStatus: status["uiStatus"] as? String,
                sourceType: player?["sourceType"] as? String,
                channelId: (player?["source"] as? [String: Any])?["channelId"] as? String,
                appName: apps?["appName"] as? String
            )
        }
    }

    private func requestUiStatus(_ boxId: String) {
        guard let mqtt, mqttConnected, powerStates[boxId] == .running else { return }
        dlog("MQTT -> getUiStatus \(boxId)")
        mqtt.publish("\(householdId)/\(boxId)", json: [
            "id": MQTTClient.randomClientId(length: 8),
            "type": "CPE.getUiStatus",
            "source": mqtt.clientId,
        ])
    }

    // MARK: - Programmagids

    /// Huidig en volgend programma op een zender.
    func nowAndNext(channelId: String, at date: Date = Date()) -> (now: EPGProgram?, next: EPGProgram?) {
        guard let list = programs[channelId] else { return (nil, nil) }
        guard let index = list.firstIndex(where: { $0.end > date }) else { return (nil, nil) }
        let candidate = list[index]
        if candidate.start <= date {
            return (candidate, index + 1 < list.count ? list[index + 1] : nil)
        }
        return (nil, candidate) // gat in de gids: nog niets bezig, wel iets straks
    }

    /// Laadt het huidige en het volgende blok van de gids en houdt die bij.
    private func startEPGUpdates() {
        epgTimer?.cancel()
        epgTimer = Task { [weak self] in
            while !Task.isCancelled {
                self?.loadEPGIfNeeded()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    private func loadEPGIfNeeded(at date: Date = Date()) {
        let current = HorizonAPI.epgSegmentStart(for: date)
        let segments = [current, current.addingTimeInterval(HorizonAPI.epgSegmentDuration)]
        for segment in segments where !loadedEPGSegments.contains(segment) && !loadingEPGSegments.contains(segment) {
            loadingEPGSegments.insert(segment)
            Task { [weak self] in
                guard let self else { return }
                defer { self.loadingEPGSegments.remove(segment) }
                do {
                    let data = try await self.api.epgSegment(start: segment, language: self.epgLanguage)
                    self.loadedEPGSegments.insert(segment)
                    self.mergeEPG(data, now: date)
                } catch {
                    self.dlog("EPG-blok \(segment) laden mislukt: \(error)")
                }
            }
        }
    }

    private func mergeEPG(_ data: [String: [EPGProgram]], now: Date) {
        var updated = programs
        let cutoff = now.addingTimeInterval(-3600) // oude programma's opruimen
        for (channelId, list) in data {
            var seen = Set<Date>()
            updated[channelId] = ((updated[channelId] ?? []) + list)
                .filter { $0.end > cutoff }
                .sorted { $0.start < $1.start }
                .filter { seen.insert($0.start).inserted }
        }
        loadedEPGSegments = loadedEPGSegments.filter { $0.addingTimeInterval(HorizonAPI.epgSegmentDuration) > cutoff }
        programs = updated
    }

    // MARK: - Commando's

    func send(_ key: RemoteKey) {
        haptic(key == .power ? .heavy : .light)
        dlog("toets \(key.rawValue) (mqtt verbonden: \(mqttConnected))")
        // Een box in diepe stand-by is niet via de cloud bereikbaar; we sturen de toets
        // toch (voor het geval de status verouderd is), maar leggen uit waarom er niets gebeurt.
        if key == .power, selectedPowerState == .offline { showOfflinePowerNotice = true }
        guard let mqtt, let box = selectedBoxId else { return }
        mqtt.publish("\(householdId)/\(box)", json: [
            "type": "CPE.KeyEvent",
            "runtimeType": "key",
            "id": MQTTClient.randomClientId(length: 8),
            "source": box.lowercased(),
            "status": ["w3cKey": key.rawValue, "eventType": "keyDownUp"],
        ])
    }

    /// Tik een kanaalnummer in (bv. "12" -> toetsen 1, 2).
    func sendDigits(_ number: String) {
        Task {
            for ch in number {
                guard let n = ch.wholeNumberValue else { continue }
                send(.digit(n))
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Rechtstreeks naar een kanaal schakelen (zoals "Bekijk op TV" in de Telenet-app).
    func tune(to channel: Channel) {
        haptic(.medium)
        guard let mqtt, let box = selectedBoxId else { return }
        mqtt.publish("\(householdId)/\(box)", json: [
            "id": MQTTClient.randomClientId(length: 8),
            "type": "CPE.pushToTV",
            "source": ["clientId": mqtt.clientId, "friendlyDeviceName": "iPhone"],
            "status": [
                "sourceType": "linear",
                "source": ["channelId": channel.id],
                "relativePosition": 0,
                "speed": 1,
            ],
        ])
    }

    private func dlog(_ message: @autoclosure () -> String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[TVRemote] \(message())\n".utf8))
        #endif
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    #if DEBUG
    /// Demo-modus zonder Telenet-account (voor screenshots en de simulator).
    private func loadDemo() {
        boxes = [
            SetTopBox(id: "3C36E4-EOSSTB-DEMO0001", name: "Woonkamer", platform: "EOS2"),
            SetTopBox(id: "3C36E4-EOSSTB-DEMO0002", name: "Slaapkamer", platform: "EOS"),
        ]
        let names = ["Eén", "VTM", "Play4", "Play5", "VTM 2", "Canvas", "Ketnet", "Play6",
                     "Play7", "VTM 3", "VTM 4", "Kanaal Z", "VRT NWS", "Eclips TV",
                     "Play Sports 1", "Discovery", "National Geographic", "BBC One"]
        channels = names.enumerated().map { i, name in
            Channel(id: "demo-\(i + 1)", number: i + 1, name: name, logoURL: nil, isRadio: false)
        }
        selectedBoxId = boxes.first?.id
        powerStates = [boxes[0].id: .running, boxes[1].id: .standby]
        nowPlaying = [boxes[0].id: NowPlaying(uiStatus: "mainUI", sourceType: "linear", channelId: "demo-1")]
        mqttConnected = true
        phase = .ready
    }
    #endif
}
