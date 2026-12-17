# Belgian TV Remote

Een iOS-app (SwiftUI) die je iPhone, iPad en Apple Watch verandert in een afstandsbediening
voor je **TV-box van Telenet of BASE** (EOS/Horizon-platform).

App Store-teksten, review-notities en een checklist voor de publicatie staan in
[`appstore/`](appstore/README.md).

## Wat kan de app?

- Volledige afstandsbediening: aan/uit, pijltjes + OK (of **touchpad met veeggebaren**), terug, menu, gids, info, opties
- Zender +/−, cijferklavier, teletekst, ondertitels
- Afspelen/pauze, terugspoelen, vooruitspoelen, stop, **opnemen**
- Rode, groene, gele en blauwe toets
- **Zenderlijst** met logo's en zoekfunctie: tik op een zender om er rechtstreeks naartoe te schakelen; veeg voor favorieten
- Toont of de box aan/stand-by staat en welke zender er speelt
- Meerdere TV-boxen in huis? Kies bovenaan welke box je bedient
- Werkt via de cloud van je aanbieder: je iPhone hoeft niet op hetzelfde wifi-netwerk te zitten

Nieuw in 1.1:

- **Widgets** voor beginscherm en toegangsscherm, met knoppen (aan/uit, pauze, zender +/−, favorieten)
- **Bedieningspaneel** (iOS 18): regelaars voor aan/uit, pauze en zender +/−
- **Siri en Opdrachten**: "Zet Eén op met Belgian TV Remote", aan/uit, pauze, elke toets
- **Apple Watch-app** (stuurt toetsen door via de iPhone)
- **Gids** (nu/straks per zender, programma's per zender) en **Opnames** (afspelen op de tv)
- **Favorietenrij** met zenderlogo's; **iPad**-weergave met de gids naast de bediening
- **Nederlands, Frans en Engels**, hulp-pagina, demomodus zonder account

## Hoe werkt het?

De Telenet TV-box (EOS/Horizon-platform van Liberty Global: Arris DCX960 of Humax 2008C)
wordt bediend via een MQTT-berichtendienst in de cloud, dezelfde die de officiële
Telenet TV-app gebruikt voor "Bekijk op TV".

1. Je meldt je aan op de officiële telenet.tv-website (in de app). De app onthoudt enkel het
   **refresh token** in de iOS Keychain — nooit je wachtwoord.
2. Met dat token haalt de app een access token, je huishouden-ID en je gekoppelde TV-boxen op
   (`spark-prod-be.gnp.cloud.telenet.tv`).
3. De app verbindt via een beveiligde WebSocket met de MQTT-broker en stuurt toetsaanslagen
   als `CPE.KeyEvent`-berichten naar `{huishouden}/{box-id}`.

De MQTT-client is zelf geschreven (geen externe libraries nodig).

## Installeren op je iPhone

Je hebt een Mac met **Xcode 15 of nieuwer** nodig.

```bash
brew install xcodegen      # eenmalig
git clone <deze repo>
cd Telenettv-remote
xcodegen generate          # maakt TelenetRemote.xcodeproj
open TelenetRemote.xcodeproj
```

In Xcode:

1. Selecteer het target **TelenetRemote** → *Signing & Capabilities* → kies je **Team**
   (een gratis Apple ID volstaat; de app is dan 7 dagen geldig, met een betaald
   developer-account een jaar).
2. Pas eventueel de *Bundle Identifier* aan (moet uniek zijn, bv. `be.jouwnaam.tvremote`).
3. Sluit je iPhone aan, kies hem als bestemming en druk op ▶︎ (Run).
4. Op de iPhone: *Instellingen → Algemeen → VPN en apparaatbeheer* → vertrouw je
   ontwikkelaarscertificaat (alleen de eerste keer). Op iOS 16+ moet je ook
   *Instellingen → Privacy en beveiliging → Ontwikkelaarsmodus* aanzetten.

## Verspreiden via TestFlight

De workflow `.github/workflows/testflight.yml` bouwt bij elke wijziging aan de app een
ondertekende release en zet die op TestFlight (team `DSSLM6PM3H`). Het buildnummer is het
volgnummer van de GitHub-run, dus elke upload is uniek.

Eenmalig in te stellen:

1. **App aanmaken in App Store Connect** (<https://appstoreconnect.apple.com> → *Apps* → **+**
   → *Nieuwe app*): platform iOS, bundle-ID `be.telenetremote.app`, een naam en SKU naar keuze.
2. **API-sleutel maken**: *Gebruikers en toegang* → *Integraties* → *App Store Connect API*
   → *Teamsleutels* → **+**, met de rol **Admin** (nodig om in de cloud te ondertekenen).
   Download het `.p8`-bestand (kan maar één keer) en noteer de *Key ID* en de *Issuer ID*.
3. **Secrets in GitHub** (*Settings → Secrets and variables → Actions*):
   `ASC_KEY_ID`, `ASC_ISSUER_ID` en `ASC_KEY_P8` (de volledige tekst van het `.p8`-bestand).
4. Start de workflow (*Actions → TestFlight → Run workflow*) of push een wijziging.
   Na een kwartiertje verwerking staat de build in App Store Connect onder *TestFlight*.
5. **Testers uitnodigen**: interne testers (leden van je team) kunnen meteen testen. Voor
   externe testers maak je een groep aan en voeg je de build toe; de eerste build van een
   versie gaat dan kort langs Apple's beta-review. Een openbare link delen kan ook.

Zonder de secrets slaat de workflow de upload gewoon over.

**Testinformatie**: na elke upload vult de workflow via de App Store Connect API de
beschrijving, de feedback- en privacy-URL's, de notities voor Apple's beta-review en
"Wat te testen" (met de commits van die build) in. De teksten staan in
[`testflight/beta-info.json`](testflight/beta-info.json); het privacybeleid in
[`PRIVACY.md`](PRIVACY.md). Een wijziging enkel in `testflight/` werkt de info bij zonder
nieuwe build, en via *Run workflow* → *Enkel de testinformatie bijwerken* kan dat ook manueel.
Je contactgegevens voor de beta-review en het feedback-adres zet je als GitHub-*variabelen*
(`BETA_FEEDBACK_EMAIL`, `BETA_CONTACT_FIRST_NAME`, `BETA_CONTACT_LAST_NAME`,
`BETA_CONTACT_EMAIL`, `BETA_CONTACT_PHONE`) of vul je één keer zelf in App Store Connect in.

## Aanmelden

- **Aanmelden met Telenet**: opent telenet.tv. Meld je aan met je Telenet-login; zodra de site
  ingelogd is, sluit het venster vanzelf en verbindt de app met je TV-box.
- **Token handmatig invoeren** (als het automatische aanmelden niet lukt):
  1. Ga op je computer naar <https://www.telenet.tv> en meld je aan.
  2. Open de ontwikkelaarstools (F12) → tab *Netwerk* en herlaad de pagina.
  3. Zoek het verzoek `authorization/refresh` (of `authorization`) en kopieer de waarde
     van `refreshToken` uit het antwoord.
  4. Plak die in de app.

## Je tv bedienen (optioneel)

De app kan ook je tv zelf aan- en uitzetten, het volume regelen en dempen. Dat gaat
rechtstreeks over je thuisnetwerk, dus je iPhone moet op je thuiswifi zitten. Zet het aan bij
*Instellingen → Extra's → TV bedienen*, kies je merk en vul het IP-adres van de tv in (geef de
tv in je router liefst een vast IP-adres).

| Merk | Koppelen | Aanzetten | Volume en dempen |
|---|---|---|---|
| Sony Bravia (Android TV) | Zelfgekozen sleutel (PSK) op de tv | Ja (*Op afstand starten*) | Ja |
| Samsung (Tizen, vanaf 2016) | Toestaan op het tv-scherm | Ja, als *Inschakelen met mobiel* aan staat | Ja |
| LG (webOS) | Toestaan op het tv-scherm | Nee (gaat mee aan via HDMI-CEC/SIMPLINK) | Ja |
| Philips (Android TV en ouder) | Pincode van het tv-scherm | Meestal (*Inschakelen met Wi-Fi*) | Ja |
| Bang & Olufsen (BeoVision met BeoPlay) | Niet nodig | Beperkt | Ja |

- **Sony**: *Instellingen → Netwerk → Thuisnetwerk → IP-besturing*. Kies bij *Authenticatie*
  "Normaal en vooraf gedeelde sleutel", vul een sleutel in en zet *Op afstand starten* aan.
  Optioneel schakelt de app bij aanzetten naar de HDMI-ingang van de TV-box.
- **Samsung**: *Algemeen → Netwerk → Expertinstellingen*: zet *IP-afstandsbediening* en
  *Inschakelen met mobiel* aan. Tik in de app op *Koppelen* en kies *Toestaan* op de tv.
- **LG**: zet *Inschakelen via Wi-Fi* / *LG Connect Apps* aan. Tik op *Koppelen* en aanvaard
  de vraag op de tv.
- **Philips**: tik op *Koppelen* en vul de pincode in die op de tv verschijnt.
- **Bang & Olufsen**: enkel het IP-adres invullen.

Bovenaan de afstandsbediening verschijnt dan een TV-rij met aan/uit, dempen en volume.
Enkel Sony is getest met een echte tv; de andere merken volgen de protocollen die ook
Home Assistant gebruikt.

## Homey (optioneel)

Zet het aan bij *Instellingen → Extra's → Homey*. Wanneer de gekozen TV-box aangaat, start de
app een Homey-flow via een webhook (bv. cosy verlichting).

## Beperkingen

- **Volume** wordt door je TV/soundbar geregeld, niet door de TV-box. De app kan het volume
  regelen als je je tv instelt bij *TV bedienen* (zie hierboven).
- Werkt met TV-boxen op het EOS/Horizon-platform (Telenet, BASE). Oudere Digicorders of boxen op
  Android TV worden niet ondersteund.
- Dit is geen officiële app van Telenet of BASE. De gebruikte cloud-API is niet publiek
  gedocumenteerd en kan gewijzigd worden.
- Opnames **inplannen** kan niet vanuit de app (geen bekende API); bekijken en afspelen wel.

## Projectstructuur

```
project.yml                     XcodeGen-projectdefinitie (app, widgets, Watch-app)
TelenetRemote/
  App/TelenetRemoteApp.swift    App-ingang, tabbladen, iPad-weergave
  Shared/                       Ook in de widget-extensie: API, MQTT, modellen,
                                App Group, RemoteSender (losse commando's), Siri-acties,
                                Localizable.xcstrings (NL/FR/EN)
  Intents/                      App Shortcuts (Siri-zinnen) + vertalingen
  Services/RemoteController.swift  App-state, toetsen versturen, status, gids, opnames
  Services/WatchBridge.swift    Verbinding met de Apple Watch
  Services/TV*.swift            TV-bediening: Samsung, LG, Philips, Bang & Olufsen
  Services/BraviaClient.swift   Sony Bravia IP-besturing (aan/uit, ingang, volume)
  Views/                        SwiftUI-schermen (bediening, gids, opnames, hulp, ...)
Widgets/                        WidgetKit-extensie: widgets + Bedieningspaneel-regelaars
Watch/                          watchOS-app
appstore/                       App Store-teksten, review-notities, checklist
```

Met dank aan het open-source project [lghorizon](https://pypi.org/project/lghorizon/)
(gebruikt door Home Assistant) voor het in kaart brengen van het protocol.
