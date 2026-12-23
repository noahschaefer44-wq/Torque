# Torque

Assistent fürs iPhone. Termine einsprechen, Tagebuch führen, Mails zusammenfassen, Gedächtnis als Netz. Die KI läuft auf dem Gerät oder über einen eigenen API-Schlüssel.

Braucht iOS 26. Lokale Modelle brauchen je nach Größe ein iPhone mit 8 oder 12 GB Arbeitsspeicher.

## Installieren

Jeder Push auf `main` baut eine unsignierte IPA und legt sie unter Releases ab. Installieren mit AltStore, SideStore oder Sideloadly.

## Gmail verbinden

1. Auf https://console.cloud.google.com/auth/overview/personal mit dem Google-Konto anmelden, dessen Mails gelesen werden sollen, und ein neues Projekt anlegen.
2. In dem Projekt die Gmail API einschalten.
3. Unter Clients einen Client vom Typ iOS anlegen. Bundle-ID: `app.torque.assistant`. Ändert dein Installationsprogramm die Bundle-ID, trag die geänderte ein.
4. Die Client-ID in Torque unter Post einfügen und beide Berechtigungen anhaken.

Torque liest Mails und speichert Entwürfe. Eine Funktion zum Senden gibt es nicht.

## Konto und Server

Anmeldung und Abgleich laufen über das Supabase-Projekt, das in `project.yml` eingetragen ist. Der Schlüssel dort ist öffentlich und darf im Repo stehen. Schema und Funktionen liegen in `supabase/`.

Tagebuch und Gedächtnis werden vor dem Hochladen auf dem iPhone verschlüsselt. Termine und Mails gehen nicht zum Server.

Bevor sich andere registrieren können, braucht das Projekt einen eigenen Mailversand (SMTP). In den Mailvorlagen „Confirm signup“ und „Reset password“ dann `{{ .Token }}` statt des Links eintragen.

## Linux

Das Image in `Torque/Linux/state.bin.zst` ist ein eingefrorenes Alpine Linux (x86). `linux/build.sh` und `linux/snapshot.mjs` bauen es neu. Es enthält Programme aus den Alpine-Paketquellen, viele davon unter der GPL, darunter Linux und Busybox. Quelltexte: https://gitlab.alpinelinux.org/alpine/aports. Emulator v86 (BSD-2-Clause) und xterm.js (MIT), siehe `Torque/Linux/LIZENZEN.txt`.

Gemeinsamer Ordner: „Linux“ in der Dateien-App, im Terminal `/ablage`. Installierte Pakete gelten bis zum nächsten Start, Dateien in `/ablage` bleiben.

## Aufbau

- `Torque/Core` Partikelkern in Metal. Die Formeln stehen in `CoreMath.h`.
- `Torque/HUD`, `Torque/Screens` Oberfläche
- `Torque/Intelligence` KI, Zuhören, Sprechen
- `Torque/Services` Kalender, Gmail, Tagebuch, Gedächtnis, Konto, Systemwerte
- `TorqueCore` Logik ohne iOS, Tests mit `swift test`
- `tools/preview.py` zeigt den Kern ohne Mac

Wetterdaten: Open-Meteo.com (CC BY 4.0)
