import SwiftUI

/// Hulp en veelgestelde vragen.
struct HelpView: View {
    private struct Item: Identifiable {
        let id = UUID()
        let question: LocalizedStringKey
        let answer: LocalizedStringKey
    }

    private let start: [Item] = [
        Item(question: "Welke TV-boxen werken met de app?",
             answer: "De app werkt met de TV-box van Telenet en BASE op het EOS/Horizon-platform (de Arris DCX960 en de Humax 2008C). Oudere Digicorders worden niet ondersteund."),
        Item(question: "Hoe meld ik me aan?",
             answer: "Kies je tv-aanbieder en tik op Aanmelden. Je meldt je aan op de gewone website van je aanbieder; de app bewaart enkel een sessietoken in de Keychain van je iPhone, nooit je wachtwoord."),
        Item(question: "Het aanmelden lukt niet",
             answer: "Probeer eerst opnieuw met een goede internetverbinding. Lukt het nog niet, gebruik dan \"Token handmatig invoeren\": meld je op je computer aan op de website van je aanbieder, open de ontwikkelaarstools (tabblad Netwerk), zoek het verzoek \"authorization/refresh\" en kopieer de waarde van \"refreshToken\"."),
        Item(question: "Moet ik op hetzelfde wifi zitten?",
             answer: "Nee. De app praat met je TV-box via de cloud van je aanbieder, net als \"Bekijk op TV\" in hun eigen app. Enkel de optionele bediening van je tv (Sony, Samsung, LG, Philips of Bang & Olufsen) werkt alleen op je thuiswifi."),
    ]

    private let use: [Item] = [
        Item(question: "De box gaat niet aan vanuit de app",
             answer: "Staat je box in diepe stand-by (eco), dan is hij niet met het internet verbonden en kan niemand hem op afstand aanzetten. Kies in de instellingen van de box een energiestand waarbij hij verbonden blijft (actieve stand-by)."),
        Item(question: "Toetsen reageren traag of niet",
             answer: "Kijk bovenaan of het bolletje groen is. Is het grijs, dan is de verbinding weg: ga naar Instellingen en tik op \"Opnieuw verbinden\". Een trage mobiele verbinding kan ook vertraging geven."),
        Item(question: "Kan ik het volume regelen?",
             answer: "Het volume zit in je tv of soundbar, niet in de TV-box. Zet bij Instellingen → Extra's \"TV bedienen\" aan en kies je merk (Sony, Samsung, LG, Philips of Bang & Olufsen): dan verschijnen er volumeknoppen."),
        Item(question: "Favorieten",
             answer: "Veeg in de gids of de zenderlijst over een zender om hem aan je favorieten toe te voegen. Favorieten verschijnen bovenaan de bediening, in de widget, op je Apple Watch en bij Siri."),
        Item(question: "Opnames",
             answer: "Onder Opnames zie je je opnames in de cloud. Tik erop om ze af te spelen op de gekozen TV-box. Een nieuwe opname maak je met de opnametoets terwijl je kijkt."),
    ]

    private let extras: [Item] = [
        Item(question: "Widgets",
             answer: "Houd je beginscherm ingedrukt, tik op + en zoek Belgian TV Remote. De widgets hebben knoppen voor aan/uit, zender +/− en pauze, en je favoriete zenders. Op het toegangsscherm kun je een aan/uit-knop plaatsen."),
        Item(question: "Bedieningspaneel",
             answer: "Vanaf iOS 18 kun je knoppen voor aan/uit, pauze en zender +/− aan het Bedieningspaneel toevoegen: open het Bedieningspaneel, houd lang ingedrukt en tik op \"Voeg een regelaar toe\"."),
        Item(question: "Siri en Opdrachten",
             answer: "Zeg bijvoorbeeld \"Zet Eén op met Belgian TV Remote\" of \"Pauzeer de tv met Belgian TV Remote\". In de Opdrachten-app vind je alle acties om zelf automatiseringen te maken."),
        Item(question: "Apple Watch",
             answer: "Installeer de Watch-app via de Watch-app op je iPhone. Je Watch stuurt de toetsen door via je iPhone, die daarvoor in de buurt moet zijn."),
        Item(question: "Demomodus",
             answer: "In de demomodus zie je hoe de app werkt zonder account. Er gaat niets naar een echte TV-box. Meld je af in Instellingen om de demo te stoppen."),
    ]

    var body: some View {
        List {
            section("Aan de slag", start)
            section("Gebruik", use)
            section("Widgets, Siri en Watch", extras)
            Section {
                Text("Belgian TV Remote is een onafhankelijke app en niet verbonden aan Telenet, BASE of Liberty Global. Merknamen worden enkel gebruikt om aan te geven met welke diensten de app werkt.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Hulp")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: LocalizedStringKey, _ items: [Item]) -> some View {
        Section(title) {
            ForEach(items) { item in
                DisclosureGroup {
                    Text(item.answer)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } label: {
                    Text(item.question)
                }
            }
        }
    }
}
