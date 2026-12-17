import Foundation

/// Verstuurt losse commando's naar de TV-box zonder de app te openen: voor widgets,
/// bedieningselementen in het Bedieningspaneel, Siri/Opdrachten en de Apple Watch.
///
/// Draait de app zelf met een open verbinding, dan gaat het commando daarlangs (sneller).
/// Anders maakt de sender kort een eigen MQTT-verbinding: aanmelden, publiceren, sluiten.
actor RemoteSender {
    static let shared = RemoteSender()

    /// Wordt door de app ingevuld zolang ze verbonden is. Geeft `true` als het commando
    /// via de bestaande verbinding vertrokken is.
    @MainActor static var live: (@MainActor (HorizonCommand, String?) -> Bool)?

    private let api = HorizonAPI()

    func send(_ command: HorizonCommand, boxId: String? = nil) async throws {
        try await send([command], boxId: boxId)
    }

    func send(_ commands: [HorizonCommand], boxId: String? = nil) async throws {
        if AppGroup.isDemo { return }
        if await Self.sendLive(commands, boxId: boxId) { return }

        let householdId = try await api.ensureHousehold()
        let box = try await resolveBox(boxId)
        let url = try await api.mqttBrokerURL()
        let token = try await api.mqttToken()

        let client = MQTTClient(url: url, clientId: MQTTClient.randomClientId(),
                                username: householdId, password: token)
        try await connect(client)
        for (index, command) in commands.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(250)) }
            client.publish("\(householdId)/\(box)",
                           json: command.payload(boxId: box, clientId: client.clientId, deviceName: Self.deviceName))
        }
        // Even wachten zodat de berichten zeker vertrokken zijn voor we de verbinding sluiten.
        try? await Task.sleep(for: .milliseconds(600))
        client.disconnect()
    }

    @MainActor private static func sendLive(_ commands: [HorizonCommand], boxId: String?) async -> Bool {
        guard let live else { return false }
        for (index, command) in commands.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(250)) }
            if !live(command, boxId) { return index > 0 }
        }
        return true
    }

    private func resolveBox(_ boxId: String?) async throws -> String {
        if let boxId { return boxId }
        if let saved = AppGroup.defaults.string(forKey: AppGroup.Key.selectedBoxId) { return saved }
        if let first = try await api.customer().boxes.first?.id { return first }
        throw HorizonError.noBox
    }

    private func connect(_ client: MQTTClient) async throws {
        let gate = ResumeOnce()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    gate.set(continuation)
                    Task { @MainActor in
                        client.onStateChange = { state in
                            switch state {
                            case .connected: gate.resume(with: .success(()))
                            case .failed(let reason): gate.resume(with: .failure(HorizonError.mqtt(reason)))
                            case .disconnected: gate.resume(with: .failure(HorizonError.mqtt("verbroken")))
                            case .connecting: break
                            }
                        }
                        client.connect()
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                gate.resume(with: .failure(HorizonError.timeout))
                throw HorizonError.timeout
            }
            try await group.next()
            group.cancelAll()
        }
    }

    static var deviceName: String {
        #if os(watchOS)
        return "Apple Watch"
        #else
        return "iPhone"
        #endif
    }
}

/// Zorgt dat een continuation precies één keer wordt hervat.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var pending: Result<Void, Error>?

    func set(_ continuation: CheckedContinuation<Void, Error>) {
        lock.lock()
        if let pending {
            self.pending = nil
            lock.unlock()
            continuation.resume(with: pending)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func resume(with result: Result<Void, Error>) {
        lock.lock()
        if let continuation {
            self.continuation = nil
            lock.unlock()
            continuation.resume(with: result)
        } else {
            if pending == nil { pending = result }
            lock.unlock()
        }
    }
}
