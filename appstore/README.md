# App Store – checklist voor Belgian TV Remote 1.1

Alles wat je in App Store Connect moet invullen, staat in deze map. De teksten zitten in
`metadata/<taal>/` (bestandsnamen volgen het formaat van fastlane `deliver`, dus je kunt ze
later ook automatisch laten uploaden).

| Taal in App Store Connect | Map |
|---|---|
| Nederlands | `metadata/nl-NL/` |
| Frans (Frankrijk) | `metadata/fr-FR/` |
| Engels (VK) | `metadata/en-GB/` |

Velden: `name.txt` (max. 30 tekens), `subtitle.txt` (30), `promotional_text.txt` (170),
`description.txt` (4000), `keywords.txt` (100, komma's zonder spaties), `release_notes.txt`
("Wat is er nieuw").

## 1. Naam

De naam blijft **Belgian TV Remote**: die staat al zo in App Store Connect en bevat geen
merknaam. In naam, ondertitel en trefwoorden staat bewust geen "Telenet" of "BASE": Apple
weigert apps die merknamen van anderen gebruiken om gevonden te worden. In de beschrijving
staat enkel dat de app *werkt met* die boxen, plus een disclaimer.

## 2. Prijs (betalende app)

1. **Overeenkomst**: App Store Connect → *Business* → teken de *Paid Apps Agreement* en vul
   bankgegevens en belastinginfo in (W-8BEN-E voor een Belgische BV).
2. **Small Business Program**: aanvragen via developer.apple.com/app-store/small-business-program
   → Apple houdt 15% in in plaats van 30%.
3. **Prijs**: *Pricing and Availability* → bv. € 2,99 (eenmalig). Beschikbaarheid: enkel
   **België** is het logischst (de app werkt alleen met Belgische aanbieders) – zo vermijd je
   slechte reviews uit andere landen.
4. Apple regelt de btw.

## 3. App Privacy (privacylabel)

Kies **"Data Not Collected"**. De app heeft geen eigen server: alles blijft op het toestel of
gaat rechtstreeks naar de tv-aanbieder van de gebruiker, op diens vraag. Het privacymanifest
(`PrivacyInfo.xcprivacy`) zit in de app en de widget-extensie.

**Privacy Policy URL**: `PRIVACY.md` (NL/FR/EN). Die URL moet **publiek** bereikbaar zijn
zonder aanmelden. Is deze GitHub-repository privé, zet de tekst dan op je eigen website (bv. een
pagina bij In The Spotlights) en pas de link aan in `testflight/beta-info.json` en in
`TelenetRemote/Views/SettingsView.swift`.

**Support URL**: ook verplicht en publiek, bv. een contactpagina op je website.

## 4. Overige vragen in App Store Connect

- **Leeftijdsclassificatie**: alles "Nee"/"Geen" → 4+. Bij *Unrestricted Web Access*: **Nee**
  (de webweergave toont enkel de aanmeldpagina van de aanbieder).
- **Encryptie (export compliance)**: al beantwoord in de app (`ITSAppUsesNonExemptEncryption = NO`).
- **Content Rights**: "Ja, bevat inhoud van derden" – zenderlogo's, programmatitels en
  opnameposters komen van de dienst van de gebruiker zelf.
- **Categorie**: *Utilities* (Hulpprogramma's), secundair *Entertainment*.
- **Copyright**: `2026 In The Spotlights BV`.

## 5. Screenshots

De workflow *Screenshots* maakt bij elke wijziging nieuwe screenshots in de demomodus, in
drie talen:

- `screenshots/<nl|fr|en>/iphone/` – iPhone 6,9" (verplicht formaat)
- `screenshots/<nl|fr|en>/ipad/` – iPad 13" (verplicht omdat de app op iPad werkt)
- `screenshots/<nl|fr|en>/watch/` – Apple Watch (verplicht omdat er een Watch-app is)

Upload per taal de eerste 3 à 5 (bediening, gids, opnames, touchpad, zenders).

## 6. App Review

Plak `review_notes.txt` in *App Review Information → Notes*. Reviewers hebben geen
abonnement; daarom zit er een **demomodus** in de app ("Probeer de demo" op het
aanmeldscherm) waarmee ze alles kunnen testen. Laat *Sign-in required* aangevinkt staan maar
vul geen gebruikersnaam in, en verwijs naar de demomodus in de notities.

## 7. Risico's

- **Onofficiële API (richtlijn 5.2.2)**: Apple kan vragen of je toestemming hebt om de dienst
  van Telenet/BASE te gebruiken. Een schriftelijke toestemming of partnerschap met Telenet is de
  sterkste positie. Zonder dat is afwijzing mogelijk; antwoord dan dat gebruikers hun eigen
  abonnement bedienen via de officiële aanmelding, zoals Home Assistant-integraties dat doen.
- **De aanbieder kan de API wijzigen**: dan werkt de app (tijdelijk) niet tot een update.
  Vermeld dat eerlijk in de beschrijving (staat er nu impliciet via "onafhankelijke app").
- **BASE**: de app ondersteunt BASE via hetzelfde platform, maar dat is niet getest met een
  echte BASE-box. Test het met iemand die BASE heeft, of laat BASE weg in de beschrijving.

## 8. Wat niet kan

**Opnames inplannen vanuit de app** kan niet: er is geen bekende manier om via de cloud-API
een opname te plannen. Je kunt wel opnames bekijken en afspelen, en opnemen met de
opnametoets terwijl je kijkt.
