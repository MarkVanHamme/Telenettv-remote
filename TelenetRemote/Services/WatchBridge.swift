import Foundation
import WatchConnectivity

/// Verbindt de Apple Watch-app met de iPhone. De Watch stuurt commando's; de iPhone
/// (die desnoods op de achtergrond gewekt wordt) zet ze door naar de TV-box.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Stuurt de laatst gekende toestand (box, favorieten) naar de Watch.
    func push(_ snapshot: SharedSnapshot) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        let favorites = snapshot.favorites.isEmpty ? Array(snapshot.channels.prefix(12)) : snapshot.favorites
        let context: [String: Any] = [
            "box": snapshot.selectedBox?.name ?? "",
            "power": snapshot.selectedBox?.power ?? "",
            "channel": snapshot.currentChannelName ?? "",
            "favorites": favorites.map { ["id": $0.id, "name": $0.name, "number": $0.number] },
            "loggedIn": HorizonAPI.storedRefreshToken != nil || AppGroup.isDemo,
        ]
        try? WCSession.default.updateApplicationContext(context)
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        if activationState == .activated, let snapshot = SharedSnapshot.load() { push(snapshot) }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        guard let command = Self.command(from: message) else {
            replyHandler(["error": String(localized: "Onbekend commando.")])
            return
        }
        Task {
            do {
                try await RemoteSender.shared.send(command)
                replyHandler(["ok": true])
            } catch {
                replyHandler(["error": HorizonError.message(for: error)])
            }
        }
    }

    private static func command(from message: [String: Any]) -> HorizonCommand? {
        if let raw = message["key"] as? String, let key = RemoteKey(rawValue: raw) { return .key(key) }
        if let channel = message["tune"] as? String { return .tune(channelId: channel) }
        return nil
    }
}
