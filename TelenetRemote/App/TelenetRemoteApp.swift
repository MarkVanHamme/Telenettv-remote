import SwiftUI

@main
struct TelenetRemoteApp: App {
    @StateObject private var remote: RemoteController
    @StateObject private var tv = TVController()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Instellingen en het sessietoken uit versie 1.0 delen met widgets en Siri.
        AppGroup.migrateFromStandardDefaults()
        Keychain.migrate("telenet.refreshToken")
        HomeyScene.migrate()
        WatchBridge.shared.activate()
        _remote = StateObject(wrappedValue: RemoteController())
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(remote)
                .environmentObject(tv)
                .preferredColorScheme(.dark)
                .tint(.accentColor)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                remote.appBecameActive()
                Task { await tv.refreshStatus() }
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var remote: RemoteController

    var body: some View {
        switch remote.phase {
        case .loggedOut, .error:
            LoginView()
        case .connecting(let message):
            VStack(spacing: 16) {
                ProgressView().controlSize(.large)
                Text(message).foregroundStyle(.secondary)
            }
        case .ready:
            if remote.boxes.isEmpty {
                ContentUnavailableView {
                    Label("Geen TV-box gevonden", systemImage: "tv.slash")
                } description: {
                    Text("Er is geen compatibele TV-box gekoppeld aan dit account.")
                } actions: {
                    Button("Afmelden") { remote.logout() }
                }
            } else {
                MainView()
            }
        }
    }
}

/// Tabbladen: bediening, gids en opnames. Op een iPad staat de gids naast de bediening.
struct MainView: View {
    @EnvironmentObject var remote: RemoteController
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tab = MainView.initialTab

    private static var initialTab: String {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "demoTab") ?? "remote"
        #else
        return "remote"
        #endif
    }

    var body: some View {
        TabView(selection: $tab) {
            Group {
                if sizeClass == .regular {
                    HStack(spacing: 0) {
                        RemoteView()
                            .frame(width: 440)
                        Divider()
                        GuideView()
                    }
                } else {
                    RemoteView()
                }
            }
            .tabItem { Label("Bediening", systemImage: "appletvremote.gen4.fill") }
            .tag("remote")

            GuideView()
                .tabItem { Label("Gids", systemImage: "list.bullet.rectangle.portrait") }
                .tag("guide")

            RecordingsView()
                .tabItem { Label("Opnames", systemImage: "recordingtape") }
                .tag("recordings")
        }
        .overlay(alignment: .bottom) {
            if let toast = remote.toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: remote.toast)
    }
}
