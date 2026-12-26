import CoreImage.CIFilterBuiltins
import LocalAuthentication
import PhotosUI
import SwiftUI
import TorqueCore

extension Conductor {
    static let faceFile = URL.applicationSupportDirectory.appending(path: "gesicht.jpg")

    // MARK: Sperre

    /// 0 = aus, 1 = Tagebuch, Dokumente, Gedächtnis, 2 = ganze App
    func needsKey(_ m: Module) -> Bool { !unlocked && (rig.lock == 2 || (rig.lock == 1 && [.journal, .documents, .memory, .orders, .radio, .recorder, .body].contains(m))) }
    func unlock() async -> Bool {
        let box = LAContext()
        guard box.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { unlocked = true; return true }
        let ok = (try? await box.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Timely öffnen")) ?? false
        if ok { withAnimation(.torque) { unlocked = true } }
        return ok
    }
}

/// Verdeckt alles, bis Face ID ja sagt. Slimely schaut solange weg.
struct LockView: View {
    @Environment(Conductor.self) private var c
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            WattFigure(pose: .hide).frame(height: 300)
            Text("Wer da?").font(.wide(30)).foregroundStyle(Ink.primary)
            ActionButton(title: "Entsperren", filled: true) { Task { _ = await c.unlock() } }
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.ground).task { _ = await c.unlock() }
    }
}

struct ProfileRows: View {
    @Environment(Conductor.self) private var c
    @State private var pick: PhotosPickerItem?
    @State private var face: UIImage?
    @State private var enrol: Account.Enrolment?
    @State private var code = ""
    @State private var removing = false
    var body: some View {
        @Bindable var c = c
        VStack(spacing: 14) {
            Panel {
                HStack(spacing: 18) {
                    PhotosPicker(selection: $pick, matching: .images) {
                        Group { if let face { Image(uiImage: face).resizable().scaledToFill() } else { Image(systemName: "camera").font(.system(size: 24)).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.field) } }.frame(width: 92, height: 92).clipShape(.rect(cornerRadius: 24))
                    }.accessibilityLabel("Bild wählen")
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("", text: $c.nick, prompt: Text("Spitzname").foregroundStyle(Ink.muted)).font(.wide(26)).foregroundStyle(Ink.primary)
                        Text(c.dossier.title.isEmpty ? c.account.user?.email ?? "Ohne Konto" : c.dossier.title).font(.read).foregroundStyle(c.accent)
                    }
                }
            }
            Panel(title: "Slimelys Akte über dich") {
                if c.writingDossier { HStack(spacing: 12) { ProgressView(); Text("Er tippt noch.").font(.read).foregroundStyle(Ink.secondary) }.frame(minHeight: 60) }
                else if c.dossier.text.isEmpty {
                    Text(c.meet.answered < 3 ? "Leer. Beantworte ihm ein paar Fragen, dann schreibt er." : "Noch nicht geschrieben.").font(.read).foregroundStyle(Ink.secondary).padding(.bottom, 12)
                    ActionButton(title: c.meet.answered < 3 ? "Kennenlernen" : "Schreiben lassen", filled: true) { if c.meet.answered < 3 { c.meeting = true } else { Task { await c.writeDossier() } } }
                } else {
                    HStack(alignment: .bottom, spacing: 8) { Text(c.dossier.text).font(.ui(18)).lineSpacing(5).foregroundStyle(Ink.primary).textSelection(.enabled); WattFigure(pose: .smirk).frame(width: 84, height: 110) }
                    HStack { ShareLink(item: "\(c.dossier.title)\n\n\(c.dossier.text)") { Text("Teilen").font(.ui(16, .medium)) }.frame(minHeight: 44); Spacer(); ActionButton(title: "Neu schreiben") { Task { await c.writeDossier(again: true) } } }.padding(.top, 12)
                }
            }
            if c.account.user != nil { second }
        }
        .onAppear { face = UIImage(contentsOfFile: Conductor.faceFile.path(percentEncoded: false)); if !c.dossier.text.isEmpty { Task { await c.writeDossier() } } }
        .onChange(of: pick) { _, p in Task { if let d = try? await p?.loadTransferable(type: Data.self), let i = UIImage(data: d)?.preparingThumbnail(of: CGSize(width: 600, height: 600)), let j = i.jpegData(compressionQuality: 0.85) { try? j.write(to: Conductor.faceFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]); face = i } } }
    }
    private var second: some View {
        Panel(title: "Zweiter Faktor", note: c.account.hasSecond ? "An. Beim Anmelden fragt Timely nach dem Code aus deiner App." : "Beim Anmelden zusätzlich ein Code aus einer Authenticator-App, zum Beispiel Apple Passwörter.") {
            if let e = enrol {
                VStack(alignment: .leading, spacing: 14) {
                    if let u = URL(string: e.uri) { Link("In Passwörter-App öffnen", destination: u).font(.ui(17, .medium)).frame(minHeight: 44) }
                    HStack(alignment: .top, spacing: 16) {
                        QRCode(text: e.uri).frame(width: 132, height: 132)
                        VStack(alignment: .leading, spacing: 6) { Text("Oder von Hand").font(.small).foregroundStyle(Ink.secondary); Text(e.secret).font(.code(14)).foregroundStyle(Ink.primary).textSelection(.enabled).privacySensitive() }
                    }
                    TextField("", text: $code, prompt: Text("Code aus der App").foregroundStyle(Ink.muted)).keyboardType(.numberPad).textContentType(.oneTimeCode).modifier(FieldLook(on: false))
                    HStack { ActionButton(title: "Abbrechen") { enrol = nil; code = "" }; Spacer(); ActionButton(title: "Einschalten", filled: true) { work { try await c.account.confirmSecond(e, code: code); enrol = nil; code = ""; c.sounds.play(.done) } }.disabled(code.count < 6) }
                }
            } else if c.account.hasSecond {
                ActionButton(title: "Ausschalten") { removing = true }.confirmationDialog("Zweiten Faktor ausschalten?", isPresented: $removing, titleVisibility: .visible) { Button("Ausschalten", role: .destructive) { work { try await c.account.removeSecond() } } }
            } else { ActionButton(title: "Einrichten", filled: true) { work { enrol = try await c.account.enrolSecond() } } }
        }
    }
    private func work(_ w: @escaping @MainActor () async throws -> Void) { Task { @MainActor in do { try await w() } catch { c.say(error.localizedDescription) } } }
}

struct QRCode: View {
    var text: String
    var body: some View {
        if let i = Self.make(text) { Image(uiImage: i).interpolation(.none).resizable().scaledToFit().padding(8).background(.white, in: .rect(cornerRadius: 12)).accessibilityLabel("QR-Code") }
    }
    private static func make(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8); f.correctionLevel = "M"
        guard let o = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let c = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return UIImage(cgImage: c)
    }
}
