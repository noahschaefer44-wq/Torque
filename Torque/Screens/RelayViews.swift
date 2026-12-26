import SwiftUI
import TorqueCore

/// Zeigt genau, was an Claude geht. Erst der Knopf hier schickt es ab.
struct RelaySheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    var message: UUID
    @State private var note = ""
    @State private var talk = true
    @State private var attempt = true
    @State private var sent: Relay.Pending?
    @State private var working = false
    @State private var problem: String?
    @FocusState private var typing: Bool
    private var text: String { c.relayTask(for: message, note: note, talk: talk, attempt: attempt) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .bottom, spacing: 8) {
                    WattFigure(pose: sent != nil ? .wave : working ? .think : .point).frame(width: 104, height: 136)
                    Text(sent != nil ? "Liegt bereit. Sag Claude Bescheid, den Rest hol ich ab." : "Das geb ich an Claude weiter. Schau vorher drüber.")
                        .font(.wide(20)).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 20)
                }
                if sent != nil { done } else { form }
            }.padding(24)
        }
        .background(Ink.ground).presentationDetents([.large]).presentationDragIndicator(.visible)
        .animation(.torque, value: sent)
        .task { await c.relay.look() }
    }

    @ViewBuilder private var form: some View {
        if c.account.user == nil {
            Text(Relay.Problem.account.localizedDescription).font(.read).foregroundStyle(Ink.warn)
        } else if !c.relay.connected {
            Text("Claude kennt Timely noch nicht. Richte den Anschluss einmal ein, in den Einstellungen unter Verbindungen.").font(.read).foregroundStyle(Ink.warn)
            ActionButton(title: "Einrichten") { dismiss(); c.open(.system) }
        }
        TextField("", text: $note, prompt: Text("Worauf soll Claude achten? (freiwillig)").foregroundStyle(Ink.muted), axis: .vertical)
            .lineLimit(1...4).focused($typing).font(.read).foregroundStyle(Ink.primary).padding(14).background(Ink.field, in: .rect(cornerRadius: 12))
        Toggle("Gespräch davor mitschicken", isOn: $talk).font(.read).toggleStyle(FlipStyle())
        Toggle("Slimelys Antwort als Versuch mitschicken", isOn: $attempt).font(.read).toggleStyle(FlipStyle())
        Panel(title: "Das geht raus", note: "\(text.count.formatted(.number.locale(.de))) Zeichen. Liegt lesbar auf deinem Server, bis die Lösung hier ist.") {
            ScrollView { Text(text).font(.small).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.frame(maxHeight: 220)
        }
        if let problem { Text(problem).font(.read).foregroundStyle(Ink.warn) }
        ActionButton(title: working ? "Moment" : "Weitergeben", icon: "paperplane", filled: true) {
            working = true; problem = nil; typing = false
            Task { @MainActor in
                do { sent = try await c.handOver(message, task: text) } catch { problem = error.localizedDescription }
                working = false
            }
        }.disabled(working || c.account.user == nil)
    }
    @ViewBuilder private var done: some View {
        Text("In Claude reicht der Satz „\(Relay.phrase)“. Ist er noch nicht eingetragen, setz ihn aus der Zwischenablage ein.").font(.read).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
        ActionButton(title: "Claude öffnen", icon: "arrow.up.forward", filled: true) { UIPasteboard.general.string = Relay.phrase; openURL(Relay.claude); dismiss() }
        ActionButton(title: "Später") { dismiss() }
    }
}

/// Unter der neuesten Antwort. Wird deutlicher, wenn die Aufgabe für die kleine KI zu schwer war.
struct RelayOffer: View {
    @Environment(Conductor.self) private var c
    var message: ChatMessage
    var hard: Bool
    @State private var open = false
    var body: some View {
        Group {
            if hard {
                HStack(spacing: 14) {
                    Text("Ehrlich? Das ist eher was für Claude.").font(.read).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading)
                    ActionButton(title: "Weitergeben", filled: true) { open = true }
                }.padding(14).plate(strong: true)
            } else {
                Button { open = true } label: { Label("An Claude", systemImage: "paperplane").font(.small).foregroundStyle(Ink.secondary).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(PressStyle())
            }
        }.sheet(isPresented: $open) { RelaySheet(message: message.id).environment(c).environment(\.accent, c.accent) }
    }
}

/// Aufgabe, die gerade bei Claude liegt.
struct RelayCard: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    var id: UUID
    var title: String
    var body: some View {
        if let p = c.relay.pending.first(where: { $0.id == id }) {
            HStack(spacing: 14) {
                Lamp(on: true, color: nil)
                VStack(alignment: .leading, spacing: 1) { Text("Wartet auf Claude").font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text(title).font(.small).foregroundStyle(Ink.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                Menu {
                    Button("Claude öffnen", systemImage: "arrow.up.forward") { UIPasteboard.general.string = Relay.phrase; openURL(Relay.claude) }
                    Button("Jetzt nachsehen", systemImage: "arrow.clockwise") { Task { if await c.relay.collect() == 0 { c.say("Noch nichts da.") } } }
                    Button("Zurückziehen", systemImage: "trash", role: .destructive) { Task { do { try await c.relay.withdraw(p) } catch { c.say(error.localizedDescription) } } }
                } label: { Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.primary).frame(width: 44, height: 44) }.accessibilityLabel("Aufgabe bei Claude")
            }.padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 64).plate()
        }
    }
}

/// Einrichtung im Pult.
struct RelayPanel: View {
    @Environment(Conductor.self) private var c
    @State private var access: Relay.Access?
    @State private var working = false
    @State private var sure = false
    var body: some View {
        Panel(title: "Claude", note: note) {
            if c.account.user == nil {
                Text("Dafür brauchst du ein Timely-Konto.").font(.read).foregroundStyle(Ink.secondary)
            } else if let access {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Einmal im Browser einrichten:").font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                    line("1. Seite öffnen und „Eigenen Connector hinzufügen“ wählen. Name: Timely")
                    line("2. Diese Adresse eintragen")
                    copy("Adresse", c.relay.address)
                    line("3. Als Anmeldung OAuth mit eigenem Client wählen, im älteren Fenster unter „Erweiterte Einstellungen“")
                    copy("Client-ID", access.client_id)
                    copy("Geheimnis", access.client_secret, hidden: true)
                    line("4. Hinzufügen, dann verbinden. Das Geheimnis siehst du nur jetzt.")
                    Link(destination: Relay.connectors) { Text("Claude im Browser öffnen").font(.ui(15, .semibold)).foregroundStyle(c.accent).frame(minHeight: 44) }
                    ActionButton(title: "Fertig") { withAnimation(.torque) { self.access = nil }; Task { await c.relay.look() } }
                }
            } else {
                HStack(spacing: 8) {
                    ActionButton(title: c.relay.connected ? "Neu einrichten" : "Einrichten", filled: !c.relay.connected) { if c.relay.connected { sure = true } else { start() } }
                    if c.relay.connected { ActionButton(title: "Trennen") { run { try await c.relay.disconnect() } } }
                    if working { ProgressView() }
                }.disabled(working)
            }
        }
        .task { await c.relay.look() }
        .confirmationDialog("Neu einrichten? Der bisherige Zugang gilt dann nicht mehr.", isPresented: $sure, titleVisibility: .visible) { Button("Neu einrichten") { start() }; Button("Abbrechen", role: .cancel) {} }
    }
    private var note: String {
        guard c.relay.connected else { return "Slimely gibt schwere Aufgaben an dein Claude weiter und holt die Lösung zurück. Läuft über dein Claude-Konto, ohne API-Schlüssel." }
        guard let d = c.relay.lastUse else { return "Eingerichtet. Claude hat sich noch nicht gemeldet." }
        return "Verbunden. Zuletzt benutzt \(d.formatted(.relative(presentation: .named).locale(.de)))."
    }
    private func line(_ t: String) -> some View { Text(t).font(.read).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true) }
    private func copy(_ name: String, _ value: String, hidden: Bool = false) -> some View {
        Button {
            // Das Geheimnis verlässt die Zwischenablage nach zwei Minuten wieder und geht nicht an andere Geräte
            if hidden { UIPasteboard.general.setItems([["public.utf8-plain-text": value]], options: [.expirationDate: Date().addingTimeInterval(120), .localOnly: true]) } else { UIPasteboard.general.string = value }
            c.say("\(name) kopiert")
        } label: {
            HStack { VStack(alignment: .leading, spacing: 1) { Text(name).font(.small).foregroundStyle(Ink.secondary); Text(hidden ? "tq_••••••••" : value).font(.read).foregroundStyle(Ink.primary).lineLimit(1).truncationMode(.middle) }; Spacer(); Image(systemName: "doc.on.doc").foregroundStyle(c.accent) }
                .padding(.horizontal, 14).frame(minHeight: 56).background(Ink.field, in: .rect(cornerRadius: 12)).contentShape(Rectangle())
        }.buttonStyle(PressStyle()).accessibilityLabel("\(name) kopieren")
    }
    private func start() { run { let a = try await c.relay.connect(); withAnimation(.torque) { access = a } } }
    private func run(_ work: @escaping @MainActor () async throws -> Void) { working = true; Task { @MainActor in do { try await work() } catch { c.say(error.localizedDescription) }; working = false } }
}
