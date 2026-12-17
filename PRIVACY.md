# Privacybeleid – Belgian TV Remote

*Laatst bijgewerkt: 17 december 2026 (versie 1.1)*

Belgian TV Remote is een afstandsbediening voor TV-boxen op het EOS/Horizon-platform (zoals
bij Telenet en BASE). De app is gemaakt door In The Spotlights BV. Het is een onafhankelijke
app, niet verbonden aan Telenet, BASE of Liberty Global.

## Welke gegevens gebruikt de app?

- **Aanmelding bij je tv-aanbieder**: je meldt je aan op de website van je aanbieder. De app
  bewaart daarna enkel een sessietoken (*refresh token* en een kortlevend *access token*) in de
  beveiligde iOS-sleutelhanger (Keychain) op je toestel. Je wachtwoord wordt nooit door de app
  bewaard of gezien.
- **TV-boxen, zenders, programmagids en opnames** worden rechtstreeks opgehaald bij de servers
  van je tv-aanbieder. Toetsaanslagen gaan rechtstreeks naar de cloud van je aanbieder om je
  box te bedienen.
- **Widgets, Siri en het Bedieningspaneel**: om te werken zonder de app te openen, deelt de app
  het sessietoken, je gekozen TV-box, de zenderlijst en je favorieten met haar eigen widget-
  extensie via een App Group op je toestel. Die gegevens verlaten je toestel niet, behalve om
  je box te bedienen zoals hierboven.
- **Apple Watch**: je Watch stuurt de toetsen die je indrukt via Apple's beveiligde verbinding
  tussen Watch en iPhone naar de app op je iPhone. De iPhone stuurt je box-naam en favoriete
  zenders terug naar de Watch.
- **Bediening van je tv (optioneel)**: het IP-adres van je tv en de sleutel of koppeling
  (Sony, Samsung, LG, Philips, Bang & Olufsen) blijven op je toestel. De app praat enkel over
  je thuisnetwerk met je tv.
- **Homey (optioneel)**: de webhook-URL die je zelf invult, blijft op je toestel. De app roept
  die enkel aan wanneer jij dat instelt (bv. wanneer de TV-box aangaat).

## Wat de app níet doet

- Geen eigen servers: er gaan geen gegevens naar de maker van de app.
- Geen advertenties, geen analytics, geen tracking, geen verkoop of delen van gegevens.

## Bewaren en verwijderen

Alle gegevens staan op je toestel. Afmelden in de app wist het sessietoken en de gedeelde
gegevens; de app verwijderen wist alles.

## Contact

In The Spotlights BV – vragen over privacy kun je stellen via
<https://github.com/MarkVanHamme/Telenettv-remote/issues>.

---

# Politique de confidentialité – Belgian TV Remote (français)

Belgian TV Remote est une télécommande pour les décodeurs de la plateforme EOS/Horizon (comme
chez Telenet et BASE), créée par In The Spotlights BV. C'est une app indépendante, sans lien
avec Telenet, BASE ou Liberty Global.

- Vous vous connectez sur le site de votre opérateur ; l'app ne conserve qu'un jeton de session
  dans le trousseau iOS de votre appareil. Votre mot de passe n'est jamais vu ni conservé.
- Décodeurs, chaînes, guide TV et enregistrements proviennent directement des serveurs de votre
  opérateur ; les touches sont envoyées directement à son cloud.
- Les widgets, Siri et le Centre de contrôle utilisent un espace partagé (App Group) sur votre
  appareil pour le jeton, le décodeur choisi, la liste des chaînes et vos favoris.
- L'Apple Watch transmet les touches à l'app de votre iPhone via la connexion sécurisée d'Apple.
- Les réglages optionnels du téléviseur et de Homey (adresse IP, clé ou association, URL de webhook) restent sur
  votre appareil.
- Pas de serveurs propres, pas de publicité, pas d'analytics, pas de suivi. Rien n'est envoyé au
  développeur.
- Toutes les données restent sur votre appareil ; la déconnexion ou la suppression de l'app les
  efface.

---

# Privacy policy – Belgian TV Remote (English)

Belgian TV Remote is a remote control for TV boxes on the EOS/Horizon platform (as used by
Telenet and BASE), made by In The Spotlights BV. It is an independent app and is not affiliated
with Telenet, BASE or Liberty Global.

- You sign in on your provider's own website; the app only stores a session token in the iOS
  Keychain on your device. Your password is never stored or seen by the app.
- Boxes, channels, the TV guide and recordings come directly from your provider's servers; key
  presses go directly to your provider's cloud.
- Widgets, Siri and Control Centre use a shared container (App Group) on your device for the
  token, the selected box, the channel list and your favourites.
- The Apple Watch sends key presses to the app on your iPhone over Apple's secure connection.
- Optional TV and Homey settings (IP address, key or pairing, webhook URL) stay on your
  device and are only used to talk to your own TV or Homey.
- The app has no servers of its own, no ads, no analytics and no tracking. Nothing is sent to
  the developer.
- All data stays on your device; signing out or deleting the app removes it.

Questions: <https://github.com/MarkVanHamme/Telenettv-remote/issues>.
