import SwiftUI

struct LoginView: View {
    @EnvironmentObject var remote: RemoteController
    @State private var provider = Provider.current
    @State private var showWebLogin = false
    @State private var showManual = false
    @State private var showHelp = false
    @State private var manualToken = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Spacer(minLength: 32)

                Image(systemName: "appletvremote.gen4.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(Color.accentColor)

                VStack(spacing: 8) {
                    Text(verbatim: "Belgian TV Remote")
                        .font(.largeTitle.bold())
                    Text("Bedien je TV-box vanaf je iPhone, iPad en Apple Watch.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if case .error(let message) = remote.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }

                VStack(spacing: 10) {
                    Text("Je tv-aanbieder")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Picker("Je tv-aanbieder", selection: $provider) {
                        ForEach(Provider.allCases) { Text(verbatim: $0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Button {
                    showWebLogin = true
                } label: {
                    Label("Aanmelden bij \(provider.displayName)", systemImage: "person.crop.circle")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)

                Button {
                    remote.startDemo()
                } label: {
                    Label("Probeer de demo", systemImage: "play.circle")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)

                DisclosureGroup(isExpanded: $showManual) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Lukt aanmelden niet? Meld je op je computer aan op \(provider.webLoginHost), open de ontwikkelaarstools (tabblad Netwerk) en zoek het verzoek \"authorization/refresh\". Kopieer de waarde van \"refreshToken\" uit het antwoord.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        TextField(text: $manualToken, axis: .vertical) { Text(verbatim: "refreshToken") }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced))
                            .lineLimit(3...6)
                            .padding(10)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))

                        Button("Gebruik dit token") {
                            Task { await remote.login(refreshToken: manualToken, provider: provider) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(manualToken.trimmingCharacters(in: .whitespacesAndNewlines).count < 20)
                    }
                    .padding(.top, 8)
                } label: {
                    Text("Token handmatig invoeren")
                        .font(.subheadline)
                }
                .tint(.secondary)

                Button("Hulp en veelgestelde vragen") { showHelp = true }
                    .font(.subheadline)

                Text("Werkt met TV-boxen op het EOS/Horizon-platform. De app verbindt via de cloud van je aanbieder, dus je hoeft niet op hetzelfde wifi-netwerk te zitten. Je wachtwoord wordt nooit door de app bewaard, enkel een sessietoken in de Keychain. Dit is geen officiële app van je tv-aanbieder.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showWebLogin) {
            NavigationStack {
                TelenetLoginWebView(startURL: provider.webLoginURL) { token in
                    showWebLogin = false
                    Task { await remote.login(refreshToken: token, provider: provider) }
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(Text(verbatim: provider.displayName))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Annuleer") { showWebLogin = false }
                    }
                }
            }
        }
        .sheet(isPresented: $showHelp) {
            NavigationStack {
                HelpView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Klaar") { showHelp = false } }
                    }
            }
        }
    }
}
