# Torque

Assistent fürs iPhone, mit Watt am Funkgerät. Termine auf einem Ring verschieben, Dokumente scannen und befragen, Serien halten, Linux auf einer Bildröhre, Karten und Wissen ohne Netz. Die KI läuft auf dem Gerät oder über einen eigenen API-Schlüssel.

Braucht iOS 26. Lokale Modelle brauchen je nach Größe ein iPhone mit 8 oder 12 GB Arbeitsspeicher.

## Installieren

Jeder Push auf `main` baut eine unsignierte IPA und legt sie unter Releases ab. Signieren mit ESign, AltStore, SideStore oder Sideloadly.

- `Torque.ipa` enthält die Erweiterung für Sperrbildschirm und Dynamic Island. Sie braucht eine eigene App-ID im Zertifikat.
- `Torque-ohne-Island.ipa` ist dieselbe App ohne die Erweiterung. Nimm sie, wenn die erste sich nicht installieren lässt.

Apple Health geht nur, wenn das Zertifikat die Berechtigung HealthKit hat. Sonst sagt die App das und läuft normal weiter.

Bricht der Build mit „not acquired by Runner“ ab, hatte GitHub keinen freien Mac. Unter Actions neu starten.

## Gmail verbinden

1. Auf https://console.cloud.google.com/auth/overview/personal mit dem Google-Konto anmelden, dessen Mails gelesen werden sollen, und ein neues Projekt anlegen.
2. In dem Projekt die Gmail API einschalten.
3. Unter Clients einen Client vom Typ iOS anlegen. Bundle-ID: `app.torque.assistant`. Ändert dein Installationsprogramm die Bundle-ID, trag die geänderte ein.
4. Die Client-ID in Torque unter Post einfügen und beide Berechtigungen anhaken.

Torque liest Mails und speichert Entwürfe. Eine Funktion zum Senden gibt es nicht.

## Konto und Server

Anmeldung und Abgleich laufen über das Supabase-Projekt, das in `project.yml` eingetragen ist. Der Schlüssel dort ist öffentlich und darf im Repo stehen. Schema und Funktionen liegen in `supabase/`.

Tagebuch, Gedächtnis, Gespräche, Serien und die Liste der Dokumente werden vor dem Hochladen auf dem iPhone verschlüsselt. Termine, Mails, Dateien, Notrufkarte und Schlüssel gehen nicht zum Server.

Bevor sich andere registrieren können, braucht das Projekt einen eigenen Mailversand (SMTP). In den Mailvorlagen „Confirm signup“ und „Reset password“ dann `{{ .Token }}` statt des Links eintragen.

## Linux

Das Image in `Torque/Linux/state.bin.zst` ist ein eingefrorenes Alpine Linux (x86). `linux/build.sh` und `linux/snapshot.mjs` bauen es neu. Es enthält Programme aus den Alpine-Paketquellen, viele davon unter der GPL, darunter Linux und Busybox. Quelltexte: https://gitlab.alpinelinux.org/alpine/aports. Emulator v86 (BSD-2-Clause) und xterm.js (MIT), siehe `Torque/Linux/LIZENZEN.txt`.

Gemeinsamer Ordner: „Linux“ in der Dateien-App, im Terminal `/ablage`. Installierte Pakete gelten bis zum nächsten Start, Dateien in `/ablage` bleiben.

## Aufbau

- `Torque/Core` Energiekern in Metal. Die Formeln stehen in `CoreMath.h`.
- `Torque/Watt` die Figur, komplett gezeichnet
- `Widgets`, `Shared` nächster Termin auf dem Sperrbildschirm
- `Torque/HUD`, `Torque/Screens` Oberfläche
- `Torque/Intelligence` KI, Zuhören, Sprechen
- `Torque/Services` Kalender, Gmail, Tagebuch, Gedächtnis, Konto, Systemwerte
- `TorqueCore` Logik ohne iOS, Tests mit `swift test`
- `tools/core/preview.py` zeigt den Kern ohne Mac, `tools/core/icons.py` zeichnet die App-Symbole

Wetterdaten: Open-Meteo.com (CC BY 4.0). Karten: OpenFreeMap, OpenMapTiles, OpenStreetMap. Artikel: Wikipedia (CC BY-SA 4.0). Schriften: Saira und Departure Mono (OFL 1.1).
