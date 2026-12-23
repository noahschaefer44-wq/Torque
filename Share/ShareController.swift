import CoreGraphics
import SwiftUI
import TorqueCore
import UIKit
import UniformTypeIdentifiers

/// Einstieg der Teilen-Erweiterung. Der Name steht so in der Info.plist.
@objc(ShareController) final class ShareController: UIViewController {
    private let desk = ShareDesk()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        desk.open = { [weak self] url in await self?.openApp(url) ?? false }
        desk.close = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        let host = UIHostingController(rootView: ShareFace(desk: desk))
        host.view.backgroundColor = .clear
        addChild(host); view.addSubview(host.view)
        host.view.frame = view.bounds; host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.didMove(toParent: self)
        let items = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }
        Task { await desk.load(items) }
    }

    /// Apple sieht nicht vor, dass eine Teilen-Erweiterung ihre App öffnet. Über die Kette der Responder geht es bisher trotzdem.
    /// Klappt es nicht, sagt die Oberfläche, wie es weitergeht.
    private func openApp(_ url: URL) async -> Bool {
        var next: UIResponder? = self
        while let r = next {
            if let app = r as? UIApplication {
                return await withCheckedContinuation { k in app.open(url, options: [:]) { k.resume(returning: $0) } }
            }
            next = r.next
        }
        return false
    }
}

@Observable @MainActor final class ShareDesk {
    enum Phase: Equatable { case reading, ready, sending, stuck(String), unreadable }
    private(set) var phase = Phase.reading
    private(set) var item = SharedItem(kind: .text, text: "")
    private(set) var ideas: [ShareIdea] = []
    private(set) var picture: UIImage?
    @ObservationIgnored private var data: Data?
    @ObservationIgnored private var type = UTType.plainText
    @ObservationIgnored var open: (URL) async -> Bool = { _ in false }
    @ObservationIgnored var close: () -> Void = {}

    let accent: Color = {
        guard let a = Bridge.read(OutsideSnapshot.self, BridgeName.snapshot)?.accent, a.count == 3 else { return Tone.amber }
        return Color(red: a[0], green: a[1], blue: a[2])
    }()
    /// Ohne gemeinsamen Ordner bleibt für Dateien und lange Texte nur die Zwischenablage.
    var usesClipboard: Bool { Bridge.folder == nil && (data != nil || item.text.count > TorqueLink.limit) }

    // MARK: Lesen

    func load(_ items: [NSExtensionItem]) async {
        let files = items.flatMap { $0.attachments ?? [] }
        let said = items.compactMap { $0.attributedContentText?.string }.first { !$0.isEmpty } ?? ""
        let heading = items.compactMap { $0.attributedTitle?.string }.first { !$0.isEmpty } ?? ""
        if let p = files.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) }), let d = await bytes(p, .pdf) {
            data = d; type = .pdf
            item = SharedItem(kind: .pdf, text: "", title: p.suggestedName ?? heading)
            show()
            // Die ersten Seiten reichen für die Vorschläge
            await peek(d, .pdf, limit: 1500, pages: 2)
        } else if let p = files.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }), let d = await bytes(p, .image) {
            data = d; type = .image
            picture = SharedText.small(d, side: 400).map { UIImage(cgImage: $0) }
            item = SharedItem(kind: .image, text: "", title: p.suggestedName ?? "Bild")
            show()
            await peek(d, .image, limit: 20_000, pages: 1)
        } else if let u = await link(files) {
            item = SharedItem(kind: .link, text: u.absoluteString, title: String((said == u.absoluteString ? heading : said.isEmpty ? heading : said).prefix(200)))
            show()
        } else {
            var text = said
            for p in files where text.isEmpty && p.canLoadObject(ofClass: String.self) { text = await words(p) ?? "" }
            text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200_000))
            guard !text.isEmpty else { phase = .unreadable; return }
            // Eine nackte Adresse ist ein Link
            if let u = URL(string: text), ["http", "https"].contains(u.scheme?.lowercased()), u.host() != nil { item = SharedItem(kind: .link, text: text) } else { item = SharedItem(kind: .text, text: text) }
            show()
        }
    }
    private func show() { ideas = ShareRules.ideas(for: item, now: .now); if phase == .reading { phase = .ready } }
    private func peek(_ d: Data, _ kind: SharedKind, limit: Int, pages: Int) async {
        let text = await Task.detached(priority: .userInitiated) { (try? SharedText.read(d, kind: kind, limit: limit, pages: pages)) ?? "" }.value
        guard phase == .ready, !text.isEmpty else { return }
        item.text = text
        ideas = ShareRules.ideas(for: item, now: .now)
    }
    private func bytes(_ p: NSItemProvider, _ t: UTType) async -> Data? {
        await withCheckedContinuation { k in _ = p.loadDataRepresentation(forTypeIdentifier: t.identifier) { d, _ in k.resume(returning: d) } }
    }
    private func words(_ p: NSItemProvider) async -> String? {
        await withCheckedContinuation { k in _ = p.loadObject(ofClass: String.self) { s, _ in k.resume(returning: s) } }
    }
    private func link(_ files: [NSItemProvider]) async -> URL? {
        for p in files where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) && !p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let u: URL? = await withCheckedContinuation { k in _ = p.loadObject(ofClass: URL.self) { u, _ in k.resume(returning: u) } }
            if let u, ["http", "https"].contains(u.scheme?.lowercased()) { return u }
        }
        return nil
    }

    // MARK: Übergeben

    func send(_ action: ShareAction) {
        guard phase == .ready else { return }
        phase = .sending
        Task {
            if let trouble = await pass(on: action) { phase = .stuck(trouble) } else { close() }
        }
    }
    /// nil, wenn die App übernommen hat. Sonst ein Satz, wie es weitergeht.
    private func pass(on action: ShareAction) async -> String? {
        if Bridge.folder != nil {
            var p = Parcel(item: item, action: action)
            // Beim PDF war `text` nur ein Blick auf die ersten Seiten, die App liest selbst
            if item.kind == .pdf { p.item.text = "" }
            if data != nil { p.file = p.id.uuidString + (type == .pdf ? ".pdf" : ".bild") }
            if (try? p.post(data)) != nil {
                if let u = TorqueLink.inbox.url, await open(u) { return nil }
                return "Liegt bereit. Mach Torque auf, dann geht es dort weiter."
            }
        }
        if data == nil, item.text.count <= TorqueLink.limit {
            if let u = TorqueLink.shared(item, action).url, await open(u) { return nil }
        } else {
            clip()
            if let u = TorqueLink.pasted(item.kind, action).url, await open(u) { return nil }
            return "Ich komme von hier nicht in die App. Es liegt in der Zwischenablage, füg es in Torque ein."
        }
        clip()
        return "Ich komme von hier nicht in die App. Es liegt in der Zwischenablage, füg es in Torque ein."
    }
    /// Nur auf diesem iPhone und nur zehn Minuten.
    private func clip() {
        let value: [String: Any]
        if let data, item.kind == .pdf { value = [UTType.pdf.identifier: data] }
        else if let data, let image = SharedText.small(data, side: 3000).map({ UIImage(cgImage: $0) }), let jpeg = image.jpegData(compressionQuality: 0.85) { value = [UTType.jpeg.identifier: jpeg] }
        else { value = [UTType.utf8PlainText.identifier: item.text] }
        UIPasteboard.general.setItems([value], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(600)])
    }
}

private struct ShareFace: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    var desk: ShareDesk
    private var pose: WattPose { switch desk.phase { case .reading: .think; case .ready: .point; case .sending: .wave; case .stuck, .unreadable: .worry } }
    private var words: String {
        switch desk.phase {
        case .reading: "Zeig mal her."
        case .sending: "Kommt an."
        case .stuck(let s): s
        case .unreadable: "Damit kann ich nichts anfangen. Text, Links, Bilder und PDFs gehen."
        case .ready:
            switch desk.item.kind {
            case .pdf: "Ein PDF. Lesen musst du es nicht selbst."
            case .image: desk.item.text.isEmpty ? "Ein Bild. Was brauchst du daraus?" : "Da steht was drauf. Was soll ich damit?"
            case .link: "Eine Seite. Ich lese schneller als du."
            case .text: desk.ideas.first?.action == .event ? "Das klingt nach einem Termin." : desk.ideas.first?.action == .translate ? "Das ist kein Deutsch. Soll ich?" : "Was soll ich damit?"
            }
        }
    }
    private var preview: String { desk.item.kind == .link ? (desk.item.title.isEmpty ? desk.item.text : desk.item.title) : desk.item.text.isEmpty ? desk.item.title : desk.item.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 12) {
                WattFigure(pose: pose).frame(width: 104, height: 136)
                Text(words).font(.wide(20)).lineSpacing(3).foregroundStyle(Tone.paper).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14).contentTransition(.opacity).animation(calm ? nil : .easeOut(duration: 0.2), value: words)
                Button(action: desk.close) { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Tone.paper).frame(width: 46, height: 46).glassEffect(.regular.interactive(), in: .circle) }
                    .accessibilityLabel("Schließen").frame(maxHeight: 136, alignment: .top)
            }
            if !preview.isEmpty {
                HStack(spacing: 12) {
                    if let p = desk.picture { Image(uiImage: p).resizable().scaledToFill().frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true) }
                    Text(preview).font(.ui(15)).foregroundStyle(Tone.quiet).lineLimit(3)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14).overlay(alignment: .top) { Rectangle().fill(Tone.faint).frame(height: 1) }
            }
            ScrollView {
                VStack(spacing: 8) {
                    if desk.phase == .ready || desk.phase == .sending {
                        ForEach(Array(desk.ideas.enumerated()), id: \.element.id) { i, idea in row(idea, first: i == 0) }
                        if desk.usesClipboard {
                            Text("Deine Signatur erlaubt keinen gemeinsamen Ordner. Deshalb geht das über die Zwischenablage, dein letzter Eintrag dort wird ersetzt. iOS fragt in Torque einmal nach dem Einsetzen.")
                                .font(.ui(13)).foregroundStyle(Tone.quiet).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        }
                    }
                    if case .stuck = desk.phase { plain("Verstanden") }
                    if desk.phase == .unreadable { plain("Schließen") }
                }.padding(.bottom, 24)
            }.scrollIndicators(.hidden).disabled(desk.phase == .sending).opacity(desk.phase == .sending ? 0.5 : 1)
        }
        .padding(.horizontal, 20).padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black).environment(\.accent, desk.accent).tint(desk.accent).preferredColorScheme(.dark)
    }
    private func row(_ idea: ShareIdea, first: Bool) -> some View {
        Button { desk.send(idea.action) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(idea.label).font(.ui(17)).foregroundStyle(first ? Tone.ink : Tone.paper)
                if !idea.note.isEmpty { Text(idea.note).font(.ui(13)).foregroundStyle(first ? Tone.ink.opacity(0.72) : Tone.quiet) }
            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: first ? 62 : 54, alignment: .leading).padding(.horizontal, 18)
                .background(first ? Tone.paper : Tone.paper.opacity(0.08), in: .rect(cornerRadius: first ? 18 : 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .combine)
    }
    private func plain(_ title: String) -> some View {
        Button(title, action: desk.close).font(.ui(17)).foregroundStyle(Tone.ink).frame(maxWidth: .infinity, minHeight: 54).background(Tone.paper, in: Capsule()).buttonStyle(.plain)
    }
}
