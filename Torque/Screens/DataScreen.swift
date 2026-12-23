import SwiftUI
import TorqueCore
import UniformTypeIdentifiers
import VisionKit

/// Abgleich, Mitbringen und Sichern an einem Ort.
struct DataRows: View {
    @Environment(Conductor.self) private var c
    @State private var picking: Pick?
    @State private var preview: ImportPreview?
    @State private var restoring: RestorePreview?
    @State private var file: URL?
    @State private var code = ""
    @State private var showCode = false
    @State private var working = false
    enum Pick: String, Identifiable { case files, folder, backup; var id: String { rawValue } }

    var body: some View {
        VStack(spacing: 14) {
            if c.account.user != nil { sync } else { Panel(title: "Auf mehreren iPhones", note: "Dafür brauchst du ein Konto.") { EmptyView() } }
            bring
            save
        }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }), allowedContentTypes: picking == .folder ? [.folder] : picking == .backup ? [.data, .item] : [.json, .zip, .plainText, .html, .commaSeparatedText, .folder, UTType(filenameExtension: "md") ?? .text], allowsMultipleSelection: picking == .files) { r in
            let kind = picking; picking = nil
            guard case .success(let urls) = r, let first = urls.first else { return }
            switch kind {
            case .folder: work { try c.backup.choose(folder: first); showCode = true; try await c.backup.backupNow() }
            case .backup: file = first
            default: work { preview = try await c.importer.read(urls) }
            }
        }
        .confirmationDialog("Das habe ich gefunden", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), titleVisibility: .visible, presenting: restoring) { p in
            Button("Übernehmen") { restoring = nil; work { try await c.backup.apply(p, settings: true); c.say("Alles wieder da.") } }
            Button("Abbrechen", role: .cancel) { c.backup.discard(p); restoring = nil }
        } message: { p in Text("\(p.chats) Gespräche, \(p.entries) Tagebucheinträge, \(p.nodes) Erinnerungen, \(p.habits) Serien, \(p.documents) Dokumente vom \(p.created.formatted(.dateTime.locale(.de).day().month(.wide))). Neueres auf dem iPhone bleibt.") }
    }

    // MARK: Abgleich

    private var sync: some View {
        Panel(title: "Auf mehreren iPhones") {
            SyncRows()
            if c.sync.enabled {
                ForEach(c.sync.conflicts) { x in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .bottom, spacing: 8) { WattFigure(pose: .smirk).frame(width: 72, height: 94); Text("\(x.title): Zwei iPhones, zwei Meinungen. Welche gilt?").font(.read).foregroundStyle(Ink.primary).padding(.bottom, 10) }
                        choice("Dieses iPhone", x.mine, x.mineDate) { c.sync.resolve(x, keepMine: true) }
                        choice("Das andere", x.theirs, x.theirsDate) { c.sync.resolve(x, keepMine: false) }
                    }.padding(.vertical, 12)
                }
                ForEach([(SyncKind.habit, "Serien"), (.settings, "Spitzname und Farbe"), (.chat, "Gespräche"), (.memory, "Gedächtnis"), (.journal, "Tagebuch"), (.document, "Liste der Dokumente")], id: \.0) { k, name in
                    Toggle(name, isOn: Binding(get: { c.sync.kinds.contains(k) }, set: { on in if on { c.sync.kinds.insert(k) } else { c.sync.kinds.remove(k) } }))
                }
                if let qr = c.sync.recoveryQR {
                    Text("Neues iPhone: dort anmelden und diesen Code scannen.").font(.small).foregroundStyle(Ink.secondary).padding(.top, 12)
                    if showCode { QRCode(text: qr).frame(width: 190, height: 190).privacySensitive().padding(.vertical, 8) }
                    ActionButton(title: showCode ? "QR-Code verbergen" : "QR-Code zeigen") { if showCode { showCode = false } else { Task { if await c.unlock() { showCode = true } } } }
                }
            }
        }
    }
    private func choice(_ who: String, _ what: String, _ when: Date?, _ take: @escaping () -> Void) -> some View {
        Button(action: take) {
            VStack(alignment: .leading, spacing: 2) { Text(who).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text(what + (when.map { ", " + $0.formatted(.dateTime.locale(.de).day().month(.abbreviated).hour().minute()) } ?? "")).font(.small).foregroundStyle(Ink.secondary) }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).padding(.horizontal, 14).background(Ink.field, in: .rect(cornerRadius: 14))
        }.buttonStyle(PressStyle())
    }

    // MARK: Mitbringen

    private var bring: some View {
        Panel(title: "Mitbringen", note: "ChatGPT und Claude als Export, Obsidian und andere Notizen als Markdown oder Ordner, Day One, Apple Journal, txt und csv. ZIP geht direkt.") {
            if let p = preview {
                let n = p.chats.count + p.notes.count + p.journal.count
                VStack(alignment: .leading, spacing: 12) {
                    Text(n == 0 ? "Nichts Neues dabei." : "\(p.chats.count) Gespräche, \(p.notes.count) Notizen, \(p.journal.count) Tagebucheinträge").font(.read).foregroundStyle(Ink.primary)
                    if !p.known.isEmpty { Text("\(p.known.count) davon hast du schon.").font(.small).foregroundStyle(Ink.secondary) }
                    ForEach(p.problems.prefix(3), id: \.self) { Text($0).font(.small).foregroundStyle(Ink.warn) }
                    HStack { ActionButton(title: "Verwerfen") { preview = nil }; Spacer(); if n > 0 { ActionButton(title: "Übernehmen", filled: true) { work { try await c.importer.apply(p); preview = nil; c.driver.pulse(1); c.sounds.play(.done); c.say("\(n) Sachen einsortiert.") } } } }
                }
            } else { ActionButton(title: "Dateien wählen", filled: true) { picking = .files } }
            if working { ProgressView().padding(.top, 12) }
        }
    }

    // MARK: Sichern

    private var save: some View {
        Panel(title: "Sicherung", note: c.backup.folderName.map { "Täglich, verschlüsselt, in „\($0)“." } ?? "Wähle einmal einen Ordner in iCloud Drive. Danach sichert Torque jeden Tag von selbst.") {
            if let secret = c.backup.code {
                if let l = c.backup.last { Text("Zuletzt \(l.formatted(.dateTime.locale(.de).day().month(.wide).hour().minute()))").font(.read).foregroundStyle(Ink.primary) }
                if let p = c.backup.problem { Text(p).font(.small).foregroundStyle(Ink.warn) }
                if c.backup.leftOut > 0 { Text("\(c.backup.leftOut) große Dateien passten nicht hinein.").font(.small).foregroundStyle(Ink.secondary) }
                Text("Schreib dir den Code auf. Ohne ihn lässt sich die Sicherung nicht öffnen.").font(.small).foregroundStyle(Ink.secondary).padding(.top, 10)
                if showCode { Text(secret).font(.pixel(15)).foregroundStyle(c.accent).textSelection(.enabled).privacySensitive().padding(.vertical, 6) }
                HStack { ActionButton(title: showCode ? "Verbergen" : "Code zeigen") { if showCode { showCode = false } else { Task { if await c.unlock() { showCode = true } } } }; Spacer(); ActionButton(title: "Jetzt sichern") { work { try await c.backup.backupNow(); c.sounds.play(.done) } } }.padding(.top, 8)
                Button("Nicht mehr sichern") { c.backup.forgetFolder() }.font(.ui(16)).foregroundStyle(Ink.secondary).frame(minHeight: 44)
            } else { ActionButton(title: "Ordner wählen", filled: true) { picking = .folder } }
            if let f = file {
                TextField("", text: $code, prompt: Text("Code der Sicherung").foregroundStyle(Ink.muted)).textInputAutocapitalization(.characters).autocorrectionDisabled().modifier(FieldLook(on: false)).padding(.top, 10)
                HStack { ActionButton(title: "Abbrechen") { file = nil }; Spacer(); ActionButton(title: "Öffnen", filled: true) { work { restoring = try await c.backup.restore(from: f, code: code); file = nil; code = "" } }.disabled(code.isEmpty) }
            } else { Button("Aus Sicherung wiederherstellen") { picking = .backup }.font(.ui(16, .medium)).foregroundStyle(c.accent).frame(minHeight: 46) }
        }
    }
    private func work(_ w: @escaping @MainActor () async throws -> Void) { working = true; Task { @MainActor in do { try await w() } catch { c.say(error.localizedDescription) }; working = false } }
}

/// Liest einen QR-Code mit der Kamera.
struct CodeScanner: UIViewControllerRepresentable {
    var found: (String) -> Void
    static var works: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }
    func makeCoordinator() -> Relay { Relay(found: found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        v.delegate = context.coordinator; try? v.startScanning(); return v
    }
    func updateUIViewController(_ v: DataScannerViewController, context: Context) {}
    @MainActor final class Relay: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void; var done = false
        init(found: @escaping (String) -> Void) { self.found = found }
        func dataScanner(_ s: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let b) in added { if !done, let t = b.payloadStringValue { done = true; s.stopScanning(); found(t) } }
        }
    }
}
