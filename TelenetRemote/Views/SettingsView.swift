import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var remote: RemoteController
    @EnvironmentObject var bravia: BraviaController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @State private var confirmLogout = false
    @State private var braviaTestResult: String?
    @State private var testingBravia = false
    @AppStorage(HomeyScene.enabledKey) private var homeyEnabled = false
    @AppStorage(HomeyScene.webhookKey) private var homeyWebhook = ""
    @AppStorage(HomeyScene.boxKey) private var homeyBoxId = ""
    @State private var homeyTestResult: String?
    @State private var testingHomey = false

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("TV-boxen") {
                    ForEach(remote.boxes) { box in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(box.name)
                                Text(box.modelDescription).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text((remote.powerStates[box.id] ?? .unknown).label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if box.id == remote.selectedBoxId {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { remote.selectedBoxId = box.id }
                    }
                }

                Section("Bediening") {
                    Toggle("Trillen bij toetsdruk", isOn: $hapticsEnabled)
                    LabeledContent("Verbinding", value: remote.mqttConnected ? "Verbonden" : "Niet verbonden")
                    Button("Opnieuw verbinden") {
                        Task { await remote.start() }
                    }
                }

                Section {
                    TextField("IP-adres, bv. 192.168.1.50", text: $bravia.host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Vooraf gedeelde sleutel (PSK)", text: $bravia.psk)
                    Picker("Ingang Telenet-box", selection: $bravia.hdmiPort) {
                        Text("Niet wijzigen").tag(0)
                        ForEach(1...4, id: \.self) { Text("HDMI \($0)").tag($0) }
                    }
                    Button {
                        testingBravia = true
                        Task {
                            braviaTestResult = await bravia.testConnection()
                            testingBravia = false
                        }
                    } label: {
                        HStack {
                            Text("Test verbinding")
                            if testingBravia { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(!bravia.isConfigured || testingBravia)
                    if let braviaTestResult {
                        Text(braviaTestResult).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Sony Bravia-TV")
                } footer: {
                    Text("""
                    Op de TV: Instellingen → Netwerk → Thuisnetwerk → IP-besturing. Kies bij \
                    Authenticatie "Normaal en vooraf gedeelde sleutel", vul een sleutel in en zet \
                    "Op afstand starten" aan. Werkt alleen als je iPhone op je thuiswifi zit. \
                    Geef de TV in je router liefst een vast IP-adres.
                    """)
                }

                Section {
                    Toggle("Cosy verlichting bij aanzetten", isOn: $homeyEnabled)
                    if homeyEnabled {
                        Picker("TV-box", selection: $homeyBoxId) {
                            Text("Geselecteerde box").tag("")
                            ForEach(remote.boxes) { box in Text(box.name).tag(box.id) }
                        }
                        TextField("https://webhook.homey.app/…", text: $homeyWebhook, axis: .vertical)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.footnote)
                        Button {
                            testingHomey = true
                            Task {
                                homeyTestResult = await HomeyScene.trigger(tag: "test")
                                testingHomey = false
                            }
                        } label: {
                            HStack {
                                Text("Test nu")
                                if testingHomey { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(homeyWebhook.isEmpty || testingHomey)
                        if let homeyTestResult {
                            Text(homeyTestResult).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Homey")
                } footer: {
                    Text("""
                    Wanneer de gekozen TV-box aangaat (van stand-by naar aan), start de app je \
                    Homey-flow via een webhook — bv. spots op 20% en de Hue-lampen aan. Werkt \
                    terwijl de app open is, ook als je de box met de gewone afstandsbediening aanzet.
                    """)
                }

                Section("Over") {
                    LabeledContent("Gemaakt door", value: "In The Spotlights BV")
                    LabeledContent("Versie", value: appVersion)
                }

                Section {
                    Button("Afmelden", role: .destructive) { confirmLogout = true }
                } footer: {
                    Text("Deze app is niet officieel en niet verbonden aan Telenet. Ze gebruikt hetzelfde cloudplatform als de Telenet TV-app.")
                }
            }
            .navigationTitle("Instellingen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Klaar") { dismiss() } }
            }
            .confirmationDialog("Afmelden?", isPresented: $confirmLogout) {
                Button("Afmelden", role: .destructive) {
                    dismiss()
                    remote.logout()
                }
            }
        }
    }
}
