# Timely

Tagesplan, Streaks, Skincare, Gym und Logbuch in einer App. Slimely, ein kleiner Schleim, schreibt mit, erinnert und ist beleidigt, wenn etwas liegen bleibt. Die KI läuft auf dem Gerät oder über einen eigenen API-Schlüssel, zum Beispiel den kostenlosen von Google.

Früher hieß die App Torque. Ordner, Klassen und die Kennung `app.torque.assistant` heißen noch so, sonst gingen beim Update alle Daten verloren.

Braucht iOS 26. Lokale Modelle brauchen je nach Größe ein iPhone mit 8 oder 12 GB Arbeitsspeicher.

## Installieren

Jeder Push auf `main` baut eine unsignierte IPA und legt sie unter Releases ab. Signieren mit ESign, AltStore, SideStore oder Sideloadly.

- `Timely.ipa` enthält die Erweiterung für Sperrbildschirm und Dynamic Island. Sie braucht eine eigene App-ID im Zertifikat.
- `Timely-ohne-Erweiterungen.ipa` ist dieselbe App ohne die Erweiterung. Nimm sie, wenn die erste sich nicht installieren lässt.

Apple Health geht nur, wenn das Zertifikat die Berechtigung HealthKit hat. Sonst sagt die App das und läuft normal weiter.

Bricht der Build mit „not acquired by Runner“ ab, hatte GitHub keinen freien Mac. Unter Actions neu starten.

## Post verbinden

Am schnellsten mit einem app-spezifischen Passwort: für Gmail unter https://myaccount.google.com/apppasswords, für iCloud unter https://account.apple.com. In Timely unter Post das Postfach wählen und beides eintragen.

Mit dem Google-Fenster:

1. Auf https://console.cloud.google.com/auth/overview/personal ein Projekt anlegen und die Gmail API einschalten.
2. Unter Zielgruppe die eigene Adresse als Testnutzer eintragen.
3. Unter Clients einen Client vom Typ iOS anlegen. Bundle-ID: `app.torque.assistant`. Ändert dein Installationsprogramm die Bundle-ID, trag die geänderte ein.
4. Die Client-ID in Timely unter Post einfügen.

Für fremde Nutzer verlangt Google eine Prüfung der App, weil `gmail.modify` ein eingeschränkter Zugriff ist. Timely sendet Mails nur nach Tippen auf „Senden“ und löscht nie endgültig.

## Konto und Server

Anmeldung und Abgleich laufen über das Supabase-Projekt, das in `project.yml` eingetragen ist. Der Schlüssel dort ist öffentlich und darf im Repo stehen. Schema und Funktionen liegen in `supabase/`.

Abgeglichen werden Streaks, Spitzname und Farbe, auf Wunsch auch Gespräche, Gedächtnis, Tagebuch und die Liste der Dokumente. Alles wird vor dem Hochladen auf dem iPhone verschlüsselt. Termine, Mails, Dateien, Notrufkarte und Schlüssel gehen nicht zum Server.

### Anmeldung mit Google einschalten

1. In der Google Cloud Console unter Clients einen Client vom Typ „Webanwendung“ anlegen. Weiterleitungs-URI: `https://<projekt>.supabase.co/auth/v1/callback`.
2. In Supabase unter Authentication, Sign In / Providers, Google einschalten und Client-ID und Secret eintragen.
3. Unter Authentication, URL Configuration, Redirect URLs `torque://auth` ergänzen.

### Codes per E-Mail

Bevor sich andere registrieren können, braucht das Projekt einen eigenen Mailversand (SMTP). In den Mailvorlagen „Confirm signup“, „Magic Link“ und „Reset password“ dann `{{ .Token }}` statt des Links eintragen.

## Aufbau

- `Torque/Watt` Slimely und die kleinen Bilder als Ansicht, gezeichnet wird in `TorqueCore` (`SlimeArt`, `PictureBook`). `tools/art/katalog.py` erzeugt den Katalog.
- `Torque/Calm` die fünf Tabs und ihre Fenster
- `Widgets`, `Shared` nächster Termin auf dem Sperrbildschirm
- `Torque/HUD`, `Torque/Screens` Oberfläche
- `Torque/Intelligence` KI, Zuhören, Sprechen
- `Torque/Services` Kalender, Gmail, Tagebuch, Gedächtnis, Konto, Systemwerte
- `TorqueCore` Logik ohne iOS, Tests mit `swift test`

Wetterdaten: Open-Meteo.com (CC BY 4.0). Karten: OpenFreeMap, OpenMapTiles, OpenStreetMap. Artikel: Wikipedia (CC BY-SA 4.0). Schrift: Saira (OFL 1.1).
