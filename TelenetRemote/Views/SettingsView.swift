import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var remote: RemoteController
    @EnvironmentObject var tv: TVController
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hapticsEnabled") private var hapticsEnabled = true
    @State private var confirmLogout = false
    @State private var tvResult: String?
    @State private var testingTV = false
    @State private var pin = ""
    @AppStorage(HomeyScene.integrationKey) private var homeyIntegration = false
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

                if remote.isDemo {
                    Section {
                        Label("Demomodus: er gaat niets naar een echte TV-box.", systemImage: "play.circle")
                        Button("Stop de demo en meld je aan") { dismiss(); remote.logout() }
                    }
                }

                Section("Bediening") {
                    Toggle("Trillen bij toetsdruk", isOn: $hapticsEnabled)
                    LabeledContent("Verbinding", value: remote.mqttConnected ? String(localized: "Verbonden") : String(localized: "Niet verbonden"))
                    Button("Opnieuw verbinden") {
                        Task { await remote.start() }
                    }
                }

                Section {
                    Toggle("TV bedienen", isOn: $tv.enabled)
                    Toggle("Homey", isOn: $homeyIntegration)
                } header: {
                    Text("Extra's")
                } footer: {
                    Text("Zet enkel aan wat je thuis hebt. Met TV bedienen krijg je knoppen voor aan/uit en het volume van je tv; Homey start een flow wanneer je TV-box aangaat.")
                }

                if tv.enabled {
                    tvSection
                }

                if homeyIntegration {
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
                }

                Section {
                    NavigationLink {
                        HelpView()
                    } label: {
                        Label("Hulp en veelgestelde vragen", systemImage: "questionmark.circle")
                    }
                    Link(destination: URL(string: "https://github.com/MarkVanHamme/Telenettv-remote/blob/HEAD/PRIVACY.md")!) {
                        Label("Privacybeleid", systemImage: "hand.raised")
                    }
                }

                Section("Over") {
                    if !remote.isDemo {
                        LabeledContent("Tv-aanbieder", value: remote.provider.displayName)
                    }
                    LabeledContent("Gemaakt door", value: "In The Spotlights BV")
                    LabeledContent("Versie", value: appVersion)
                }

                Section {
                    Button("Afmelden", role: .destructive) { confirmLogout = true }
                } footer: {
                    Text("Deze app is onafhankelijk en niet verbonden aan Telenet, BASE of Liberty Global. Ze gebruikt hetzelfde cloudplatform als de tv-app van je aanbieder.")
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

    // MARK: - TV

    @ViewBuilder
    private var tvSection: some View {
        Section {
            Picker("Merk", selection: $tv.brand) {
                ForEach(TVBrand.allCases) { brand in
                    Text(verbatim: brand.displayName).tag(brand)
                }
            }
            TextField("IP-adres, bv. 192.168.1.50", text: $tv.host)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            switch tv.brand.pairing {
            case .psk:
                SecureField("Vooraf gedeelde sleutel (PSK)", text: $tv.psk)
            case .prompt, .pin:
                pairingRows
            case .none:
                EmptyView()
            }

            if tv.brand == .sony {
                Picker("Ingang van de TV-box", selection: $tv.hdmiPort) {
                    Text("Niet wijzigen").tag(0)
                    ForEach(1...4, id: \.self) { Text(verbatim: "HDMI \($0)").tag($0) }
                }
            }

            Button {
                testingTV = true
                Task {
                    tvResult = await tv.testConnection()
                    testingTV = false
                }
            } label: {
                HStack {
                    Text("Test verbinding")
                    if testingTV { Spacer(); ProgressView() }
                }
            }
            .disabled(!tv.isConfigured || testingTV)

            if let tvResult {
                Text(tvResult).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Je TV")
        } footer: {
            Text(verbatim: tv.brand.setupHint + " " + String(localized: "Werkt alleen als je iPhone op je thuiswifi zit. Geef de TV in je router liefst een vast IP-adres."))
        }
        .onChange(of: tv.brand) { _, _ in
            tvResult = nil
            pin = ""
        }
    }

    @ViewBuilder
    private var pairingRows: some View {
        if tv.philipsPairing != nil {
            TextField("Pincode van het TV-scherm", text: $pin)
                .keyboardType(.numberPad)
            Button {
                Task { tvResult = await tv.finishPairing(pin: pin); pin = "" }
            } label: {
                HStack {
                    Text("Bevestig pincode")
                    if tv.isPairing { Spacer(); ProgressView() }
                }
            }
            .disabled(pin.isEmpty || tv.isPairing)
            Button("Annuleren", role: .cancel) { tv.cancelPairing(); tvResult = nil }
        } else if tv.isPaired {
            LabeledContent("Koppeling", value: String(localized: "Gekoppeld"))
            Button("Koppeling verwijderen", role: .destructive) {
                tv.unpair()
                tvResult = nil
            }
        } else {
            Button {
                Task { tvResult = await tv.pair() }
            } label: {
                HStack {
                    Text("Koppelen")
                    if tv.isPairing { Spacer(); ProgressView() }
                }
            }
            .disabled(!tv.hasHost || tv.isPairing)
            if tv.isPairing, tv.brand.pairing == .prompt {
                Text("Kijk naar je TV en kies Toestaan.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
