import AppIntents
import Foundation
import SwiftUI
import UIKit
import WidgetKit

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
            AppGroup.defaults.set(selectedBoxId, forKey: AppGroup.Key.selectedBoxId)
            if let id = selectedBoxId { requestUiStatus(id) }
            scheduleSnapshot()
        }
    }
    /// Favoriete zenders (ID's), gedeeld met widgets, Siri en de Watch.
    @Published private(set) var favoriteIds: [String] = AppGroup.favoriteIds
    /// Favorieten uit je profiel bij de tv-aanbieder, als standaard zolang je zelf niets koos.
    private var profileFavoriteIds: [String] = []
    @Published private(set) var isDemo = false
    @Published var recordings: [Recording] = []
    @Published var recordingQuota: RecordingQuota?
    @Published var recordingsError: String?
    @Published var loadingRecordings = false
    /// Korte bevestiging onderaan het scherm (bv. "Speelt af op Woonkamer").
    @Published var toast: String?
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

    var provider: Provider { Provider.current }

    /// Favorieten in de volgorde van de zenderlijst.
    var favoriteChannels: [Channel] {
        let ids = favoriteIds.isEmpty ? profileFavoriteIds : favoriteIds
        let set = Set(ids)
        return channels.filter { set.contains($0.id) }
    }

    func isFavorite(_ channel: Channel) -> Bool { favoriteIds.contains(channel.id) }

    func toggleFavorite(_ channel: Channel) {
        var ids = favoriteIds.isEmpty ? profileFavoriteIds : favoriteIds
        if let index = ids.firstIndex(of: channel.id) { ids.remove(at: index) } else { ids.append(channel.id) }
        favoriteIds = ids
        AppGroup.favoriteIds = ids
        scheduleSnapshot()
    }

    var currentChannel: Channel? {
        guard let id = selectedBoxId, let channelId = nowPlaying[id]?.channelId else { return nil }
        return channels.first { $0.id == channelId }
    }

    init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") || AppGroup.isDemo {
            startDemo()
            return
        }
        if HorizonAPI.storedRefreshToken != nil {
            Task { await start() }
        }
    }

    // MARK: - Aanmelden

    func login(refreshToken: String, provider: Provider) async {
        Provider.current = provider
        AppGroup.isDemo = false
        isDemo = false
        await api.resetSession()
        HorizonAPI.storedRefreshToken = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        await start()
    }

    func logout() {
        RemoteSender.live = nil
        isDemo = false
        AppGroup.isDemo = false
        recordings = []
        recordingQuota = nil
        SharedSnapshot.clear()
        WidgetCenter.shared.reloadAllTimelines()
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
        phase = .connecting(String(localized: "Aanmelden bij \(provider.displayName)…"))
        do {
            householdId = try await api.authenticate()

            phase = .connecting(String(localized: "TV-boxen ophalen…"))
            let customer = try await api.customer()
            boxes = customer.boxes
            profileFavoriteIds = customer.favoriteChannelIds
            let saved = AppGroup.defaults.string(forKey: AppGroup.Key.selectedBoxId)
            selectedBoxId = boxes.first(where: { $0.id == saved })?.id ?? boxes.first?.id

            dlog("boxen: \(boxes.map { "\($0.id) \($0.platform ?? "-")" })")
            guard !boxes.isEmpty else { throw HorizonError.noBox }
            phase = .connecting(String(localized: "Verbinden met je TV-box…"))
            try await connectMQTT()
            phase = .ready

            if let city = customer.cityId {
                channels = (try? await api.channels(cityId: city, language: customer.language)) ?? []
                RemoteShortcuts.updateAppShortcutParameters()
            }
            scheduleSnapshot()
            epgLanguage = customer.language
            startEPGUpdates()
        } catch HorizonError.invalidToken, HorizonError.notLoggedIn {
            HorizonAPI.storedRefreshToken = nil
            phase = .error(String(localized: "Je sessie is verlopen of ongeldig. Meld je opnieuw aan."))
        } catch {
            dlog("start() fout: \(error)")
            phase = .error(HorizonError.message(for: error))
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
            RemoteSender.live = { [weak self] command, boxId in
                self?.sendLive(command, boxId: boxId) ?? false
            }
        case .failed, .disconnected:
            mqttConnected = false
            RemoteSender.live = nil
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
            scheduleSnapshot()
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
            scheduleSnapshot()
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
        if isDemo {
            demoHandle(.key(key))
            return
        }
        guard let box = selectedBoxId else { return }
        publish(.key(key), to: box)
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

    /// Rechtstreeks naar een kanaal schakelen (zoals "Bekijk op TV" in de app van je aanbieder).
    func tune(to channel: Channel) {
        haptic(.medium)
        if isDemo {
            demoHandle(.tune(channelId: channel.id))
            return
        }
        guard let box = selectedBoxId else { return }
        publish(.tune(channelId: channel.id), to: box)
    }

    /// Speelt een opname af op de gekozen TV-box.
    func play(_ recording: Recording) {
        haptic(.medium)
        let name = selectedBox?.name ?? String(localized: "je TV-box")
        showToast(String(localized: "Speelt af op \(name)"))
        if isDemo { return }
        guard let box = selectedBoxId else { return }
        publish(.playRecording(id: recording.id), to: box)
    }

    private func publish(_ command: HorizonCommand, to box: String) {
        guard let mqtt, mqttConnected else {
            // Geen open verbinding (bv. net terug uit de achtergrond): stuur los.
            Task { [weak self] in
                do {
                    try await RemoteSender.shared.send(command, boxId: box)
                } catch {
                    self?.showToast(HorizonError.message(for: error))
                }
            }
            if phase == .ready { scheduleReconnect() }
            return
        }
        mqtt.publish("\(householdId)/\(box)",
                     json: command.payload(boxId: box, clientId: mqtt.clientId, deviceName: RemoteSender.deviceName))
    }

    /// Voor widgets, Siri en de Watch terwijl de app open is.
    private func sendLive(_ command: HorizonCommand, boxId: String?) -> Bool {
        guard let mqtt, mqttConnected, let box = boxId ?? selectedBoxId else { return false }
        mqtt.publish("\(householdId)/\(box)",
                     json: command.payload(boxId: box, clientId: mqtt.clientId, deviceName: RemoteSender.deviceName))
        return true
    }

    func showToast(_ message: String) {
        toast = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.toast == message { self?.toast = nil }
        }
    }

    // MARK: - Opnames

    func loadRecordings() async {
        if isDemo {
            recordings = Self.demoRecordings()
            recordingQuota = RecordingQuota(quota: 100_000, occupied: 38_000)
            return
        }
        loadingRecordings = true
        defer { loadingRecordings = false }
        do {
            recordings = try await api.recordings()
            recordingsError = nil
            recordingQuota = try? await api.recordingQuota()
        } catch {
            recordingsError = HorizonError.message(for: error)
        }
    }

    func episodes(of recording: Recording) async throws -> [Recording] {
        if isDemo { return Self.demoEpisodes(of: recording) }
        guard let showId = recording.showId else { return [] }
        return try await api.episodes(showId: showId, channelId: recording.channelId ?? "")
    }

    func channel(id: String?) -> Channel? {
        guard let id else { return nil }
        return channels.first { $0.id == id }
    }

    /// Programma's van een zender vanaf nu.
    func upcomingPrograms(channelId: String, from date: Date = Date()) -> [EPGProgram] {
        (programs[channelId] ?? []).filter { $0.end > date }
    }

    // MARK: - Gedeelde toestand (widgets, Watch, Siri)

    private var snapshotTask: Task<Void, Never>?

    private func scheduleSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            self.writeSnapshot()
        }
    }

    private func writeSnapshot() {
        if favoriteIds.isEmpty, !profileFavoriteIds.isEmpty { AppGroup.favoriteIds = profileFavoriteIds }
        let now = currentChannel.flatMap { nowAndNext(channelId: $0.id).now }
        let snapshot = SharedSnapshot(
            boxes: boxes.map { .init(id: $0.id, name: $0.name, power: (powerStates[$0.id] ?? .unknown).rawValue) },
            selectedBoxId: selectedBoxId,
            currentChannelName: currentChannel?.name,
            currentProgram: now?.title,
            channels: channels.filter { !$0.isRadio }.map {
                .init(id: $0.id, number: $0.number, name: $0.name, logoURL: $0.logoURL)
            }
        )
        let previous = SharedSnapshot.load()
        var comparable = snapshot
        comparable.updated = previous?.updated ?? snapshot.updated
        guard comparable != previous else { return }
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
        WatchBridge.shared.push(snapshot)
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

    // MARK: - Demo

    /// Demo-modus zonder account: voor de App Store-review, screenshots en om de app te
    /// proberen. Er gaat niets naar een echte TV-box.
    func startDemo() {
        isDemo = true
        AppGroup.isDemo = true
        boxes = [
            SetTopBox(id: "3C36E4-EOSSTB-DEMO0001", name: String(localized: "Woonkamer"), platform: "EOS2"),
            SetTopBox(id: "3C36E4-EOSSTB-DEMO0002", name: String(localized: "Slaapkamer"), platform: "EOS"),
        ]
        let names = ["Eén", "VTM", "Play4", "Play5", "VTM 2", "Canvas", "Ketnet", "Play6",
                     "Play7", "VTM 3", "VTM 4", "Kanaal Z", "VRT NWS", "Eclips TV",
                     "Play Sports 1", "Discovery", "National Geographic", "BBC One"]
        channels = names.enumerated().map { i, name in
            Channel(id: "demo-\(i + 1)", number: i + 1, name: name, logoURL: nil, isRadio: false)
        }
        if favoriteIds.isEmpty { profileFavoriteIds = ["demo-1", "demo-2", "demo-3", "demo-6", "demo-13"] }
        selectedBoxId = boxes.first?.id
        powerStates = [boxes[0].id: .running, boxes[1].id: .standby]
        nowPlaying = [boxes[0].id: NowPlaying(uiStatus: "mainUI", sourceType: "linear", channelId: "demo-1")]
        programs = Self.demoPrograms(channels: channels)
        mqttConnected = true
        phase = .ready
        scheduleSnapshot()
    }

    private func demoHandle(_ command: HorizonCommand) {
        guard let box = selectedBoxId else { return }
        switch command {
        case .tune(let channelId):
            nowPlaying[box] = NowPlaying(uiStatus: "mainUI", sourceType: "linear", channelId: channelId)
        case .key(.power):
            powerStates[box] = powerStates[box] == .running ? .standby : .running
        case .key(.channelUp), .key(.channelDown):
            guard let current = currentChannel, let index = channels.firstIndex(of: current) else { break }
            let step = command == .key(.channelUp) ? 1 : -1
            let next = channels[(index + step + channels.count) % channels.count]
            nowPlaying[box] = NowPlaying(uiStatus: "mainUI", sourceType: "linear", channelId: next.id)
        default:
            break
        }
        scheduleSnapshot()
    }

    private static func demoPrograms(channels: [Channel]) -> [String: [EPGProgram]] {
        let titles = ["Het Journaal", "Thuis", "De Afspraak", "Familie", "Dagelijkse kost", "Iedereen beroemd",
                      "Het weer", "Blokken", "De Slimste Mens ter Wereld", "Fifty-Fifty", "Sportweekend",
                      "Natuurdocumentaire", "Late Night", "Film: De zaak Alzheimer", "Nieuws"]
        let calendar = Calendar.current
        let start = calendar.date(bySettingHour: calendar.component(.hour, from: Date()), minute: 0, second: 0, of: Date()) ?? Date()
        var result: [String: [EPGProgram]] = [:]
        for (c, channel) in channels.enumerated() {
            var time = start.addingTimeInterval(-Double((c * 7) % 30) * 60)
            var list: [EPGProgram] = []
            for i in 0..<14 {
                let length = Double([30, 45, 60, 25, 90][(c + i) % 5]) * 60
                list.append(EPGProgram(title: titles[(c * 3 + i) % titles.count], start: time, end: time + length))
                time += length
            }
            result[channel.id] = list
        }
        return result
    }

    private static func demoRecordings() -> [Recording] {
        let day: TimeInterval = 86_400
        return [
            Recording(id: "demo-rec-1", title: "De Slimste Mens ter Wereld", subtitle: nil, channelId: "demo-2",
                      posterURL: nil, state: .recorded, kind: .show, start: Date() - day, duration: 3600,
                      showId: "show-1", episodeCount: 4),
            Recording(id: "demo-rec-2", title: "Film: De zaak Alzheimer", subtitle: nil, channelId: "demo-1",
                      posterURL: nil, state: .recorded, kind: .single, start: Date() - 2 * day, duration: 6600,
                      showId: nil, episodeCount: nil),
            Recording(id: "demo-rec-3", title: "Sportweekend", subtitle: nil, channelId: "demo-1",
                      posterURL: nil, state: .ongoing, kind: .single, start: Date() - 1200, duration: 5400,
                      showId: nil, episodeCount: nil),
            Recording(id: "demo-rec-4", title: "Natuurdocumentaire", subtitle: "S2 E5", channelId: "demo-6",
                      posterURL: nil, state: .recorded, kind: .single, start: Date() - 5 * day, duration: 3000,
                      showId: nil, episodeCount: nil),
        ]
    }

    private static func demoEpisodes(of recording: Recording) -> [Recording] {
        (1...(recording.episodeCount ?? 3)).map { n in
            Recording(id: "\(recording.id)-\(n)", title: recording.title, subtitle: "S1 E\(n)",
                      channelId: recording.channelId, posterURL: nil, state: .recorded, kind: .single,
                      start: Date() - Double(n) * 7 * 86_400, duration: 3600, showId: nil, episodeCount: nil)
        }
    }
}
