import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct WatchRemoteApp: App {
    @StateObject private var session = WatchSession()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(session)
        }
    }
}

/// Praat met de iPhone-app, die de commando's naar de TV-box doorstuurt.
final class WatchSession: NSObject, ObservableObject, WCSessionDelegate {
    struct Favorite: Identifiable, Hashable {
        let id: String
        let name: String
        let number: Int
    }

    @Published var boxName = ""
    @Published var channelName = ""
    @Published var power = ""
    @Published var favorites: [Favorite] = []
    @Published var loggedIn = true
    @Published var message: String?
    @Published var busy = false

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ key: String) {
        WKInterfaceDevice.current().play(.click)
        send(["key": key])
    }

    func tune(_ favorite: Favorite) {
        WKInterfaceDevice.current().play(.click)
        send(["tune": favorite.id])
        channelName = favorite.name
    }

    private func send(_ payload: [String: Any]) {
        let session = WCSession.default
        guard session.activationState == .activated else {
            message = String(localized: "Nog niet verbonden met je iPhone.")
            return
        }
        guard session.isReachable else {
            message = String(localized: "iPhone niet bereikbaar. Houd hem in de buurt.")
            WKInterfaceDevice.current().play(.failure)
            return
        }
        busy = true
        session.sendMessage(payload, replyHandler: { reply in
            DispatchQueue.main.async {
                self.busy = false
                if let error = reply["error"] as? String {
                    self.message = error
                    WKInterfaceDevice.current().play(.failure)
                } else {
                    self.message = nil
                }
            }
        }, errorHandler: { error in
            DispatchQueue.main.async {
                self.busy = false
                self.message = error.localizedDescription
                WKInterfaceDevice.current().play(.failure)
            }
        })
    }

    private func apply(_ context: [String: Any]) {
        DispatchQueue.main.async {
            self.boxName = context["box"] as? String ?? ""
            self.channelName = context["channel"] as? String ?? ""
            self.power = context["power"] as? String ?? ""
            self.loggedIn = context["loggedIn"] as? Bool ?? true
            self.favorites = (context["favorites"] as? [[String: Any]] ?? []).compactMap { (item: [String: Any]) -> Favorite? in
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                return Favorite(id: id, name: name, number: item["number"] as? Int ?? 0)
            }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        apply(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(applicationContext)
    }
}

struct WatchRootView: View {
    @EnvironmentObject var session: WatchSession

    var body: some View {
        if !session.loggedIn {
            VStack(spacing: 8) {
                Image(systemName: "iphone").font(.title)
                Text("Meld je aan in de app op je iPhone.")
                    .multilineTextAlignment(.center)
                    .font(.footnote)
            }
        } else {
            TabView {
                NavigationPadView()
                MediaView()
                FavoritesView()
            }
            .tabViewStyle(.verticalPage)
        }
    }
}

private struct StatusHeader: View {
    @EnvironmentObject var session: WatchSession

    var body: some View {
        VStack(spacing: 1) {
            if let message = session.message {
                Text(message).font(.caption2).foregroundStyle(.orange).lineLimit(2).multilineTextAlignment(.center)
            } else {
                Text(session.channelName.isEmpty ? session.boxName : session.channelName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct KeyButton: View {
    @EnvironmentObject var session: WatchSession
    let key: String
    let symbol: String
    var tint: Color = .gray.opacity(0.35)
    var label: LocalizedStringKey

    var body: some View {
        Button { session.send(key) } label: {
            Image(systemName: symbol).font(.title3.bold())
        }
        .tint(tint)
        .accessibilityLabel(Text(label))
    }
}

struct NavigationPadView: View {
    @EnvironmentObject var session: WatchSession

    var body: some View {
        VStack(spacing: 4) {
            StatusHeader()
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    KeyButton(key: "Power", symbol: "power", tint: .red, label: "Aan/uit")
                    KeyButton(key: "ArrowUp", symbol: "chevron.up", label: "Omhoog")
                    KeyButton(key: "Escape", symbol: "arrow.uturn.backward", label: "Terug")
                }
                GridRow {
                    KeyButton(key: "ArrowLeft", symbol: "chevron.left", label: "Links")
                    Button { session.send("Enter") } label: { Text("OK").font(.headline) }
                        .tint(.yellow)
                    KeyButton(key: "ArrowRight", symbol: "chevron.right", label: "Rechts")
                }
                GridRow {
                    KeyButton(key: "MediaTopMenu", symbol: "house.fill", label: "Menu")
                    KeyButton(key: "ArrowDown", symbol: "chevron.down", label: "Omlaag")
                    KeyButton(key: "Guide", symbol: "list.bullet.rectangle", label: "Gids")
                }
            }
        }
        .buttonStyle(.bordered)
    }
}

struct MediaView: View {
    var body: some View {
        VStack(spacing: 4) {
            StatusHeader()
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    KeyButton(key: "ChannelUp", symbol: "plus", label: "Zender omhoog")
                    KeyButton(key: "MediaPlayPause", symbol: "playpause.fill", tint: .yellow.opacity(0.6),
                              label: "Afspelen/pauze")
                }
                GridRow {
                    KeyButton(key: "ChannelDown", symbol: "minus", label: "Zender omlaag")
                    KeyButton(key: "MediaRecord", symbol: "record.circle", label: "Opnemen")
                }
                GridRow {
                    KeyButton(key: "MediaRewind", symbol: "backward.fill", label: "Terugspoelen")
                    KeyButton(key: "MediaFastForward", symbol: "forward.fill", label: "Vooruitspoelen")
                }
            }
        }
        .buttonStyle(.bordered)
    }
}

struct FavoritesView: View {
    @EnvironmentObject var session: WatchSession

    var body: some View {
        List {
            if session.favorites.isEmpty {
                Text("Voeg favorieten toe in de app op je iPhone.").font(.footnote)
            }
            ForEach(session.favorites) { favorite in
                Button { session.tune(favorite) } label: {
                    HStack {
                        Text(verbatim: "\(favorite.number)").foregroundStyle(.secondary).monospacedDigit()
                        Text(favorite.name)
                    }
                }
            }
        }
        .navigationTitle("Favorieten")
    }
}
