import SwiftUI
import PDFKit
import VisionKit

struct DocumentsScreen: View {
    @Environment(Conductor.self) private var c
    @State private var scanning = false
    @State private var picking = false
    @State private var working = false
    @State private var query = ""
    @State private var open: TorqueDocument?
    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .documents, sub: c.documents.documents.isEmpty ? "Noch leer" : "\(c.documents.documents.count) \(c.documents.documents.count == 1 ? "Dokument" : "Dokumente")", core: 96)
            HStack(spacing: 10) {
                if VNDocumentCameraViewController.isSupported { ActionButton(title: "Scannen", filled: true) { scanning = true } }
                ActionButton(title: "PDF holen") { picking = true }
                if working { ProgressView().frame(width: 44, height: 44) }
                Spacer()
            }.padding(.horizontal, 20)
            TextField("", text: $query, prompt: Text("In allen Dokumenten suchen").foregroundStyle(Ink.muted)).font(.read).foregroundStyle(Ink.primary).padding(.horizontal, 16).frame(minHeight: 48).background(Ink.field, in: .rect(cornerRadius: 14)).padding(.horizontal, 20).padding(.top, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if query.count > 2 {
                        let hits = c.documents.passages(for: query, in: nil, limit: 12)
                        if hits.isEmpty { Text("Kein Treffer").font(.read).foregroundStyle(Ink.secondary).padding(.vertical, 20) }
                        ForEach(Array(hits.enumerated()), id: \.offset) { _, h in Button { open = h.document } label: { row(h.document.title, h.text, nil) }.buttonStyle(PressStyle()) }
                    } else {
                        ForEach(c.documents.documents) { d in
                            let due = d.findings.compactMap(\.date).filter { $0 > Date() }.min()
                            Button { open = d } label: { row(d.title, "\(d.pages) \(d.pages == 1 ? "Seite" : "Seiten"), \(d.added.formatted(.dateTime.locale(.de).day().month(.wide)))", due) }.buttonStyle(PressStyle())
                        }
                        if c.documents.documents.isEmpty { Text("Scanne einen Brief oder hol ein PDF. Torque liest ihn auf dem iPhone, findet Fristen und Beträge und beantwortet Fragen dazu.").font(.read).lineSpacing(4).foregroundStyle(Ink.secondary).padding(.vertical, 20) }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 32)
            }.scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
        }
        .fullScreenCover(isPresented: $scanning) { Scanner { pages in scanning = false; if !pages.isEmpty { bring { try await c.documents.importScan(pages) } } }.ignoresSafeArea() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { r in
            guard case .success(let u) = r else { return }
            bring { let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }; return try await c.documents.importPDF(u) }
        }
        .sheet(item: $open) { d in DocumentDetail(document: d).environment(c).environment(\.accent, c.accent) }
    }
    private func bring(_ work: @escaping @MainActor () async throws -> TorqueDocument) {
        working = true; c.state = .thinking
        Task { do { let d = try await work(); c.driver.pulse(0.8); c.sounds.play(.done); open = d } catch { c.say(error.localizedDescription) }; working = false; c.state = .idle }
    }
    private func row(_ title: String, _ note: String, _ due: Date?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) { Text(title).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1); Text(note).font(.small).foregroundStyle(Ink.secondary).lineLimit(3) }
            Spacer()
            if let due { Text("bis \(due.formatted(.dateTime.locale(.de).day().month(.abbreviated)))").font(.ui(15, .medium)).foregroundStyle(c.accent) }
        }.multilineTextAlignment(.leading).padding(.vertical, 14).contentShape(Rectangle()).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

struct DocumentDetail: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @State var document: TorqueDocument
    @State private var ask = ""
    @State private var asking = false
    @State private var added: Set<String> = []
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TextField("", text: $document.title, axis: .vertical).font(.wide(26)).foregroundStyle(Ink.primary).onSubmit { c.documents.update(document) }
                if !document.findings.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(document.findings, id: \.self) { f in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .firstTextBaseline) { Text(f.date.map { $0.formatted(.dateTime.locale(.de).day().month(.wide).year()) } ?? f.amount ?? f.title).font(.wide(20)).foregroundStyle(c.accent); Spacer(); if f.date != nil, let a = f.amount { Text(a).font(.wide(17)).foregroundStyle(Ink.primary) } }
                                Text("„\(f.quote)“").font(.small).lineSpacing(3).foregroundStyle(Ink.secondary)
                                if let d = f.date, d > Date() {
                                    ActionButton(title: added.contains(f.quote) ? "Steht in den Erinnerungen" : "Daran erinnern") { remind(f, d) }.disabled(added.contains(f.quote))
                                }
                            }.padding(.vertical, 14).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
                        }
                    }
                }
                HStack(spacing: 8) {
                    TextField("", text: $ask, prompt: Text("Frag etwas zu diesem Dokument").foregroundStyle(Ink.muted), axis: .vertical).font(.read).foregroundStyle(Ink.primary).padding(.leading, 16).frame(minHeight: 48)
                    Button { send(ask) } label: { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)).foregroundStyle(Ink.onLight).frame(width: 44, height: 44).background(Ink.primary, in: Circle()) }.disabled(ask.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityLabel("Fragen")
                }.padding(4).background(Ink.field, in: .rect(cornerRadius: 26))
                ActionButton(title: "Zusammenfassen") { send("Fass dieses Dokument in wenigen Sätzen zusammen und nenne Fristen und Beträge.") }
                if c.documents.hasFile(document) { PDFPages(url: c.documents.url(of: document)).frame(height: 480).clipShape(.rect(cornerRadius: 14)) } else { Text("Die Datei liegt auf deinem anderen Gerät.").font(.small).foregroundStyle(Ink.secondary) }
                Button("Dokument löschen", role: .destructive) { asking = true }.font(.ui(16)).frame(minHeight: 44)
            }.padding(24).padding(.top, 16)
        }
        .scrollDismissesKeyboard(.interactively).modifier(Notices()).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
        .confirmationDialog("Dieses Dokument endgültig löschen?", isPresented: $asking, titleVisibility: .visible) { Button("Löschen", role: .destructive) { c.documents.delete(document.id); dismiss() } }
        .onDisappear { if c.documents.documents.contains(where: { $0.id == document.id }) { c.documents.update(document) } }
    }
    private func send(_ text: String) {
        c.attached = [ChatAttachment(kind: .document, name: document.title, file: document.file, text: c.documents.passages(for: text, in: document.id, limit: 6).map(\.text).joined(separator: "\n\n").isEmpty ? String(document.text.prefix(6000)) : c.documents.passages(for: text, in: document.id, limit: 6).map(\.text).joined(separator: "\n\n"))]
        if document.text.count < 6000 { c.attached[0].text = document.text }
        dismiss(); c.deep = nil; c.submit(text)
    }
    private func remind(_ f: DocumentFinding, _ d: Date) {
        Task { do { _ = try await c.agenda.addReminder(title: "\(document.title): \(f.title)", due: d, hasTime: false); added.insert(f.quote); c.sounds.play(.done) } catch { c.say(error.localizedDescription) } }
    }
}
private struct PDFPages: UIViewRepresentable {
    var url: URL
    func makeUIView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.backgroundColor = .black; v.document = PDFDocument(url: url); return v }
    func updateUIView(_ v: PDFView, context: Context) {}
}
private struct Scanner: UIViewControllerRepresentable {
    var done: ([Data]) -> Void
    func makeCoordinator() -> Relay { Relay(done: done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController { let v = VNDocumentCameraViewController(); v.delegate = context.coordinator; return v }
    func updateUIViewController(_ v: VNDocumentCameraViewController, context: Context) {}
    @MainActor final class Relay: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
        let done: ([Data]) -> Void
        init(done: @escaping ([Data]) -> Void) { self.done = done }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) { done((0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).jpegData(compressionQuality: 0.72) }) }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { done([]) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { done([]) }
    }
}
