import SwiftUI
import TorqueCore

/// Post als Stapel Briefe. Links heißt erledigt, rechts behalten, antippen öffnet.
struct MailScreen: View {
    @Environment(Conductor.self) private var c
    @State private var open: MailThread?
    @State private var drag = CGSize.zero
    @State private var gone: Set<String> = []        // in dieser Sitzung weggewischt
    @State private var last: String?
    @State private var asking: Ask?
    @State private var manage = false
    enum Ask: Identifiable { case trash(MailThread), leave(MailThread); var id: String { switch self { case .trash(let t): "t" + t.id; case .leave(let t): "l" + t.id } } }

    private var deck: [MailThread] {
        let waiting = Set(c.mail.waiting.map(\.id))
        func rank(_ t: MailThread) -> Int { waiting.contains(t.id) ? 0 : c.buckets[t.id] == .answer ? 1 : c.buckets[t.id] == .skip ? 3 : 2 }
        return c.mail.threads.filter { $0.unread && !gone.contains($0.id) }.sorted { (rank($0), $1.date) < (rank($1), $0.date) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(module: .mail, sub: sub, core: c.mail.signedIn ? 100 : 190).padding(.bottom, c.mail.signedIn ? 22 : 0)
            if !c.mail.signedIn { MailSetup() }
            else if deck.isEmpty { empty } else { stack; keys }
        }
        .sheet(item: $open) { t in
            MailDetail(thread: t).environment(c).environment(\.accent, c.accent)
                .presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035)).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $manage) {
            MailBoxes().environment(c).environment(\.accent, c.accent).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035)).presentationDragIndicator(.visible)
        }
        .confirmationDialog(question, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { a in
            switch a {
            case .trash(let t): Button("In den Papierkorb", role: .destructive) { act { try await c.mail.trash(t); gone.insert(t.id) } }
            case .leave(let t): Button("Abbestellen", role: .destructive) { leave(t) }
            }
        }
        .task { if c.mail.signedIn { await c.refreshMail(); c.sortMailQuietly() } }
    }
    private var question: String {
        switch asking { case .trash(let t): "Mail von \(t.fromName) in den Papierkorb?"; case .leave(let t): "Newsletter von \(t.fromName) abbestellen?"; case nil: "" }
    }
    private var sub: String {
        guard c.mail.signedIn else { return "Kein Postfach verbunden" }
        let w = c.mail.waiting.count
        if w > 0 { return w == 1 ? "Einer wartet auf Antwort" : "\(w) warten auf Antwort" }
        return deck.isEmpty ? "Alles durch" : deck.count == 1 ? "Ein Brief" : "\(deck.count) Briefe"
    }

    private var stack: some View {
        ZStack {
            ForEach(Array(deck.prefix(3).enumerated()).reversed(), id: \.element.id) { i, t in
                Letter(thread: t, question: c.mail.waiting.first { $0.id == t.id }?.question, top: i == 0)
                    .scaleEffect(1 - CGFloat(i) * 0.05).offset(y: CGFloat(i) * 16)
                    .offset(i == 0 ? drag : .zero).rotationEffect(.degrees(i == 0 ? Double(drag.width / 22) : 0), anchor: .bottom)
                    .overlay(alignment: drag.width < 0 ? .topTrailing : .topLeading) {
                        if i == 0, abs(drag.width) > 30 { Text(drag.width < 0 ? "Erledigt" : "Behalten").font(.wide(24)).foregroundStyle(drag.width < 0 ? Ink.secondary : c.accent).padding(24).opacity(min(1, abs(drag.width) / 110)) }
                    }
                    .allowsHitTesting(i == 0)
                    .onTapGesture { open = t }
                    .gesture(DragGesture(minimumDistance: 12).onChanged { drag = $0.translation }.onEnded { d in
                        let far = abs(d.predictedEndTranslation.width) > 220
                        if far { fling(t, left: d.predictedEndTranslation.width < 0) } else { withAnimation(.spring(duration: 0.4, bounce: 0.3)) { drag = .zero } }
                    })
                    .accessibilityAction(named: "Erledigt") { fling(t, left: true) }.accessibilityAction(named: "Behalten") { fling(t, left: false) }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 36).frame(maxHeight: .infinity)
        .sensoryFeedback(.impact(weight: .light), trigger: gone.count)
    }
    private func fling(_ t: MailThread, left: Bool) {
        withAnimation(.timingCurve(0.3, 0, 0.6, 1, duration: 0.26)) { drag = CGSize(width: left ? -620 : 620, height: drag.height * 2) }
        Task {
            try? await Task.sleep(for: .milliseconds(230))
            withAnimation(.torque) { gone.insert(t.id); last = t.id }
            drag = .zero
            if left { do { try await c.mail.markRead(t) } catch { c.say(error.localizedDescription) } }
        }
    }
    private var keys: some View {
        HStack(spacing: 10) {
            if let t = deck.first {
                round("trash", "In den Papierkorb") { asking = .trash(t) }
                round("bell.slash", "Newsletter abbestellen") { asking = .leave(t) }
                Spacer()
                if let last { round("arrow.uturn.backward", "Letzten Brief zurückholen") { withAnimation(.torque) { _ = gone.remove(last); self.last = nil } } }
                round("tray.2", "Postfächer und Regeln") { manage = true }
                ActionButton(title: "Lesen", filled: true) { open = t }
            }
        }.padding(.horizontal, 20).padding(.bottom, 12)
    }
    private func round(_ icon: String, _ label: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(Ink.primary).frame(width: 48, height: 48).glassEffect(.regular.interactive(), in: .circle) }.accessibilityLabel(label)
    }
    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) { WattFigure(pose: .sip).frame(width: 150, height: 196); Text("Der Kasten ist leer. Genieß es, hält nie lange.").font(.ui(18)).lineSpacing(4).foregroundStyle(Ink.primary).padding(.bottom, 26) }
            HStack(spacing: 10) {
                ActionButton(title: "Nachsehen", filled: true) { gone = []; Task { await c.refreshMail(); c.sortMailQuietly() } }
                ActionButton(title: "Postfächer") { manage = true }
            }
            ScrollView {
                VStack(spacing: 0) { ForEach(c.mail.threads.prefix(20)) { t in Button { open = t } label: { MailLine(thread: t) }.buttonStyle(PressStyle()) } }
            }.scrollIndicators(.hidden)
        }.padding(.horizontal, 20).frame(maxHeight: .infinity, alignment: .top)
    }
    private func leave(_ t: MailThread) {
        act {
            switch try await c.mail.unsubscribe(t) {
            case .done: gone.insert(t.id); c.say("\(t.fromName) ist raus."); c.sounds.play(.done)
            case .open(let u): await UIApplication.shared.open(u)
            case .confirm(let d): c.outgoing = d
            }
        }
    }
    private func act(_ w: @escaping @MainActor () async throws -> Void) { Task { @MainActor in do { try await w() } catch { c.say(error.localizedDescription) } } }
}

/// Ein Brief. Was Watt darin gefunden hat, steht gleich darunter.
private struct Letter: View {
    @Environment(Conductor.self) private var c
    var thread: MailThread
    var question: String?
    var top: Bool
    @State private var finds: [MailFind] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(thread.fromName).font(.wide(22)).foregroundStyle(Ink.primary).lineLimit(1)
                Spacer()
                Text(Calendar.current.isDateInToday(thread.date) ? thread.date.clock : thread.date.formatted(.dateTime.locale(.de).day().month(.abbreviated))).font(.small).monospacedDigit().foregroundStyle(Ink.muted)
            }
            Text(thread.subject).font(.ui(19, .medium)).lineSpacing(3).foregroundStyle(c.accent).lineLimit(3)
            if let question { HStack(alignment: .top, spacing: 10) { Lamp(on: true).padding(.top, 6); Text("„\(question)“").font(.ui(17)).lineSpacing(3).foregroundStyle(Ink.primary) } }
            Text(thread.snippet).font(.read).lineSpacing(4).foregroundStyle(Ink.secondary).lineLimit(question == nil ? 9 : 5)
            Spacer(minLength: 0)
            ForEach(Array(finds.prefix(2).enumerated()), id: \.offset) { _, f in FindRow(find: f, from: thread.fromName) }
        }
        .padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(red: 0.10, green: 0.086, blue: 0.07))
            // Umschlagklappe, nur angedeutet
            EnvelopeFlap().stroke(Color.white.opacity(0.07), lineWidth: 1.5)
            RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.13), lineWidth: 1)
        }
        .contentShape(Rectangle())
        .task(id: top) { if top, finds.isEmpty { finds = (try? await c.mail.finds(in: thread)) ?? [] } }
        .accessibilityElement(children: .combine)
    }
}
private struct EnvelopeFlap: Shape {
    func path(in r: CGRect) -> Path { var p = Path(); p.move(to: CGPoint(x: r.minX + 12, y: r.maxY - 12)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY - r.height * 0.36)); p.addLine(to: CGPoint(x: r.maxX - 12, y: r.maxY - 12)); return p }
}

struct FindRow: View {
    @Environment(Conductor.self) private var c
    var find: MailFind
    var from: String
    @State private var done = false
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(c.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) { Text(head).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1); Text(note).font(.small).foregroundStyle(Ink.secondary).lineLimit(1) }
            Spacer(minLength: 6)
            if let label { Button(done ? "Fertig" : label, action: act).font(.ui(16, .semibold)).foregroundStyle(done ? Ink.muted : c.accent).frame(minHeight: 44).disabled(done) }
        }.padding(.horizontal, 14).frame(minHeight: 60).background(.black.opacity(0.4), in: .rect(cornerRadius: 16))
    }
    private var icon: String { switch find.kind { case .appointment: "calendar"; case .deadline: "flag"; case .parcel: "shippingbox"; case .invoice: "eurosign"; case .subscription: "arrow.triangle.2.circlepath"; case .code: "key" } }
    private var when: String? {
        guard let d = find.date else { return nil }
        let day = d.formatted(.dateTime.locale(.de).weekday(.abbreviated).day().month(.abbreviated))
        return (find.dateIsWritten ? "" : "vermutlich ") + day + (find.hasTime ? ", \(d.clock)" : "")
    }
    private var head: String { find.kind == .code ? (find.code ?? find.title) : find.amount.map { "\(find.title), \($0)" } ?? find.title }
    private var note: String { when ?? find.quote }
    private var label: String? {
        switch find.kind {
        case .code: "Kopieren"
        case .appointment: find.hasTime ? "Eintragen" : "Erinnern"
        case .deadline, .invoice, .subscription: find.date == nil ? nil : "Erinnern"
        case .parcel: find.code == nil ? nil : "Kopieren"
        }
    }
    private func act() {
        if find.kind == .code || find.kind == .parcel { UIPasteboard.general.setItems([["public.utf8-plain-text": find.code ?? ""]], options: find.kind == .code ? [.expirationDate: Date().addingTimeInterval(120), .localOnly: true] : [:]); done = true; return }
        guard let d = find.date else { return }
        Task {
            do {
                if find.kind == .appointment, find.hasTime { _ = try await c.agenda.addEvent(title: "\(find.title), \(from)", start: d, end: d.addingTimeInterval(3600)) }
                else { _ = try await c.agenda.addReminder(title: "\(from): \(find.title)", due: d, hasTime: find.hasTime) }
                done = true; c.feedRing(); c.sounds.play(.done)
            } catch { c.say(error.localizedDescription) }
        }
    }
}

private struct MailLine: View {
    var thread: MailThread
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { Text(thread.fromName).font(.ui(17, .medium)).foregroundStyle(Ink.primary).lineLimit(1); Text(thread.subject).font(.small).foregroundStyle(Ink.secondary).lineLimit(1) }
            Spacer()
            Text(thread.date.formatted(.dateTime.locale(.de).day().month(.abbreviated))).font(.small).foregroundStyle(Ink.muted)
        }.frame(minHeight: 60).contentShape(Rectangle()).overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
    }
}

/// Postfach verbinden: Google-Fenster oder app-spezifisches Passwort.
struct MailSetup: View {
    @Environment(Conductor.self) private var c
    @Environment(\.openURL) private var openURL
    @State private var kind = MailKind.imapGmail
    @State private var id = ""
    @State private var address = ""
    @State private var password = ""
    @State private var working = false
    @State private var problem: String?
    private var google: Bool { kind != .icloud }
    /// App-Passwörter haben 16 Zeichen. Google zeigt sie in Vierergruppen an.
    private var bare: String { password.filter { !$0.isWhitespace } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom, spacing: 8) {
                    WattFigure(pose: working ? .think : problem != nil ? .smirk : .point).frame(width: 104, height: 136)
                    Text(working ? "Ich klopf beim Postamt an." : "Ich brauche einen Zweitschlüssel für dein Postfach. Dein richtiges Passwort will ich gar nicht wissen.")
                        .font(.wide(18)).foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 18)
                }
                Panel(title: "Welches Postfach?") { Tuner(options: [(MailKind.imapGmail, "Gmail"), (.icloud, "iCloud")], selection: $kind) }
                Panel(title: "So geht es", note: "Dauert etwa zwei Minuten.") {
                    VStack(alignment: .leading, spacing: 16) {
                        if google {
                            step(1, "2-Faktor-Authentifizierung einschalten", "Der wichtigste Schritt. Google fragt nach deiner Telefonnummer oder deinem iPhone. Steht oben „Aktiviert“, ist alles gut.", "Bei Google öffnen", "https://myaccount.google.com/signinoptions/twosv")
                            step(2, "App-Passwort erstellen", "Als Namen „Torque“ eintippen, dann auf Erstellen. Google zeigt 16 Buchstaben, kopiere sie.", "App-Passwörter öffnen", "https://myaccount.google.com/apppasswords")
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 10) {
                                    reason("Schritt 1 fehlt noch.", "Das ist fast immer der Grund. Schalte die 2-Faktor-Authentifizierung ein und öffne die Seite danach neu.")
                                    reason("Falsches Konto im Browser.", "Tippe bei Google oben rechts auf dein Bild und prüf, ob dort dieses Postfach steht.")
                                    reason("Nur ein Sicherheitsschlüssel hinterlegt.", "Füge bei Google eine Telefonnummer oder eine Authenticator-App dazu.")
                                    reason("Schul- oder Firmenkonto, oder erweiterte Sicherheit.", "Dort sind App-Passwörter gesperrt. Nimm ein anderes Postfach.")
                                }.padding(.top, 6)
                            } label: { Text("Google sagt „nicht verfügbar“?").font(.ui(16, .medium)).foregroundStyle(c.accent).frame(minHeight: 44) }
                        } else {
                            step(1, "Beim Apple Account anmelden", "Unter „Anmeldung und Sicherheit“ steht „App-spezifische Passwörter“.", "Apple Account öffnen", "https://account.apple.com/account/manage")
                            step(2, "Passwort erstellen", "Auf Plus tippen, als Namen „Torque“ eingeben und das Passwort kopieren.", nil, "")
                        }
                        step(3, "Hier einsetzen", nil, nil, "")
                        TextField("", text: $address, prompt: Text(google ? "name@gmail.com" : "name@icloud.com").foregroundStyle(Ink.muted)).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().modifier(FieldLook(on: false)).accessibilityLabel("E-Mail-Adresse")
                        HStack(spacing: 8) {
                            SecureField("", text: $password, prompt: Text("App-Passwort").foregroundStyle(Ink.muted)).modifier(FieldLook(on: false))
                            ActionButton(title: "Einsetzen") { if let t = UIPasteboard.general.string { password = t.trimmingCharacters(in: .whitespacesAndNewlines) } }
                        }
                        if !bare.isEmpty, bare.filter({ $0 != "-" }).count != 16 { Text("Ein App-Passwort hat 16 Buchstaben, das hier hat \(bare.filter { $0 != "-" }.count). Das normale Passwort lehnt der Server ab.").font(.small).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
                        if let problem { Text(problem).font(.read).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) }
                        ActionButton(title: working ? "Verbinde" : "Verbinden", filled: true) { go { try await c.mail.connect(kind: kind, address: address.trimmingCharacters(in: .whitespaces).lowercased(), password: kind == .icloud ? password : bare); password = "" } }.disabled(address.isEmpty || bare.isEmpty || working)
                        if working { SignalWave() }
                    }
                }
                Panel(title: "Was Watt dann darf", note: "Lesen, sortieren und Entwürfe schreiben. Abgeschickt wird erst, wenn du auf Senden tippst. Gelöscht wird nie, höchstens in den Papierkorb gelegt. Das App-Passwort liegt im Schlüsselbund und lässt sich bei Google oder Apple jederzeit sperren.") { EmptyView() }
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Für Entwickler: Mit einer eigenen Client-ID aus der Google Cloud Console geht auch das Google-Fenster. Die Anleitung steht im Repo.").font(.small).foregroundStyle(Ink.secondary)
                        TextField("", text: $id, prompt: Text("Client-ID, endet auf googleusercontent.com").foregroundStyle(Ink.muted), axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).modifier(FieldLook(on: false))
                        ActionButton(title: "Mit Google anmelden") { c.mail.clientID = id.trimmingCharacters(in: .whitespacesAndNewlines); go { try await c.mail.signIn() } }.disabled(id.isEmpty || working)
                    }.padding(.top, 10)
                } label: { Text("Anderer Weg").font(.read).foregroundStyle(Ink.secondary).frame(minHeight: 44) }.padding(.horizontal, 8)
            }.padding(.horizontal, 16).padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively).scrollIndicators(.hidden)
        .onAppear { id = c.mail.clientID; if address.isEmpty { address = c.account.user?.email ?? "" }; if c.mail.needsRenewal { problem = MailError.renew.localizedDescription } }
        .animation(.torque, value: kind)
    }
    private func reason(_ what: String, _ then: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(what).font(.ui(16, .medium)).foregroundStyle(Ink.primary)
            Text(then).font(.small).foregroundStyle(Ink.secondary)
        }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }
    private func step(_ n: Int, _ title: String, _ text: String?, _ button: String?, _ link: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(n)").font(.wide(19, .bold)).foregroundStyle(c.accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                if let text { Text(text).font(.read).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true) }
                if let button, let u = URL(string: link) { ActionButton(title: button, icon: "arrow.up.forward") { openURL(u) } }
            }
            Spacer(minLength: 0)
        }
    }
    private func go(_ w: @escaping @MainActor () async throws -> Void) {
        working = true; problem = nil
        Task { @MainActor in do { try await w(); await c.refreshMail(); c.sounds.play(.done); c.driver.pulse(0.8) } catch { problem = error.localizedDescription; c.sounds.play(.warn) }; working = false }
    }
}

/// Postfächer und Regeln, nach denen Watt von selbst sortiert.
struct MailBoxes: View {
    @Environment(Conductor.self) private var c
    @State private var adding = false
    @State private var sender = ""
    @State private var folder = ""
    var body: some View {
        @Bindable var c = c
        ScrollView {
            VStack(spacing: 14) {
                Panel(title: "Postfächer") {
                    ForEach(c.mail.accounts) { a in
                        HStack { VStack(alignment: .leading, spacing: 1) { Text(a.address).font(.read).foregroundStyle(Ink.primary).lineLimit(1); if let p = c.mail.problems[a.id] { Text(p).font(.small).foregroundStyle(Ink.warn) } }; Spacer(); Button("Trennen") { c.mail.remove(account: a.id) }.font(.ui(16, .medium)).frame(minHeight: 46) }
                    }
                    ActionButton(title: "Weiteres Postfach") { withAnimation(.torque) { adding.toggle() } }.padding(.top, 8)
                }
                if adding { MailSetup().frame(minHeight: 420) }
                Panel(title: "Watt sortiert", note: "Legt Ordner an und räumt ein. Wer auf Antwort wartet, bleibt liegen.") {
                    Toggle("Von selbst sortieren", isOn: $c.rig.maySort).toggleStyle(.flip)
                    ForEach(c.mail.rules) { r in
                        HStack { Text(r.sender).lineLimit(1).foregroundStyle(Ink.primary); Spacer(); Text(r.folder).foregroundStyle(Ink.secondary); Button { c.mail.removeRule(r.id) } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.muted).frame(width: 40, height: 44) }.accessibilityLabel("Regel löschen") }.font(.read)
                    }
                    if let p = c.mail.ruleProblem { Text(p).font(.small).foregroundStyle(Ink.warn) }
                    HStack(spacing: 8) {
                        TextField("", text: $sender, prompt: Text("Absender").foregroundStyle(Ink.muted)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("", text: $folder, prompt: Text("Ordner").foregroundStyle(Ink.muted))
                        ActionButton(title: "Dazu") { if c.mail.addRule(sender: sender, folder: folder) { sender = ""; folder = "" } else { c.say("Absender oder Ordner passt nicht.") } }.disabled(sender.isEmpty || folder.isEmpty)
                    }.font(.read).padding(.top, 8)
                }
            }.padding(16).padding(.top, 12)
        }.modifier(Notices())
    }
}

/// Mail, die gleich rausgeht. Nur das Tippen auf „Senden“ schickt sie los.
struct SendSheet: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var draft: MailDraft
    @State private var working = false
    @State private var problem: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("So geht sie raus").font(.wide(26)).foregroundStyle(Ink.primary)
            Text("An \(draft.to)").font(.read).foregroundStyle(c.accent)
            Text(draft.subject).font(.ui(18, .medium)).foregroundStyle(Ink.primary)
            ScrollView { Text(draft.text).font(.read).lineSpacing(4).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading) }
            if let problem { Text(problem).font(.read).foregroundStyle(Ink.warn) }
            HStack {
                ActionButton(title: "Zurück") { dismiss() }
                Spacer()
                if working { ProgressView().frame(height: 48) } else {
                    ActionButton(title: "Senden", filled: true) {
                        let tap = SendTap(draft); working = true; problem = nil
                        Task { do { try await c.mail.send(draft, confirmed: tap); c.sounds.play(.done); c.driver.pulse(1); dismiss() } catch { problem = error.localizedDescription }; working = false }
                    }
                }
            }
        }.padding(24).padding(.top, 12).presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Color(red: 0.05, green: 0.043, blue: 0.035))
    }
}

struct MailDetail: View {
    @Environment(Conductor.self) private var c
    @Environment(\.dismiss) private var dismiss
    var thread: MailThread
    @State private var mail: MailBody?
    @State private var problem: String?
    @State private var summary = ""
    @State private var wish = ""
    @State private var reply = ""
    @State private var saved = false
    @State private var saving = false
    @State private var sending: MailDraft?
    @State private var finds: [MailFind] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Emerge(thread.subject, font: .wide(22, .semibold)).foregroundStyle(Ink.primary)
                    Text("\(thread.fromName), \(thread.fromAddress)").font(.small).foregroundStyle(Ink.secondary)
                }
                if let mail {
                    if summary.isEmpty { ActionButton(title: "Zusammenfassen", icon: "text.line.3.summary") { c.mailTask(mail, reply: nil) { summary = $0 } }.disabled(c.busy) }
                    else { Text(summary).font(.ui(19)).lineSpacing(4).foregroundStyle(Ink.primary).padding(16).frame(maxWidth: .infinity, alignment: .leading).plate(strong: true) }
                    ForEach(Array(finds.enumerated()), id: \.offset) { _, f in FindRow(find: f, from: thread.fromName) }
                    answer(mail)
                    Text(mail.text).font(.read).lineSpacing(3).foregroundStyle(Ink.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                } else if let problem { Text(problem).font(.read).foregroundStyle(Ink.secondary) }
                else { ProgressView().frame(maxWidth: .infinity).padding(.top, 48) }
            }
            .padding(20).padding(.top, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(Notices())
        .sheet(isPresented: Binding(get: { sending != nil }, set: { if !$0 { sending = nil } })) { if let sending { SendSheet(draft: sending).environment(c).environment(\.accent, c.accent) } }
        .task { do { mail = try await c.mail.body(of: thread); finds = (try? await c.mail.finds(in: thread)) ?? []; if thread.unread { try? await c.mail.markRead(thread) } } catch { problem = error.localizedDescription } }
        .onDisappear { if c.busy || c.state == .speaking { c.stopAll() } }
    }
    @ViewBuilder private func answer(_ mail: MailBody) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if reply.isEmpty {
                TextField("", text: $wish, prompt: Text("Was willst du antworten? Kann leer bleiben").foregroundStyle(Ink.muted), axis: .vertical)
                    .font(.read).padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.06)) }
                ActionButton(title: "Antwort schreiben", icon: "arrowshape.turn.up.left") { c.mailTask(mail, reply: wish) { reply = $0 } }.disabled(c.busy)
            } else {
                TextEditor(text: $reply).font(.read).scrollContentBackground(.hidden).frame(minHeight: 180).padding(8)
                    .background { Plate(cut: 8).fill(Color.white.opacity(0.06)) }.disabled(c.state == .speaking)
                HStack(spacing: 12) {
                    ActionButton(title: "Neu") { reply = ""; saved = false }
                    ActionButton(title: saved ? "Gespeichert" : "Entwurf") {
                        saving = true
                        Task { saved = await c.saveDraft(mail, text: reply); saving = false }
                    }.disabled(saved || saving || c.state == .speaking)
                    ActionButton(title: "Senden", filled: true) { do { sending = try c.mail.draft(replyingTo: mail, text: reply) } catch { c.say(error.localizedDescription) } }.disabled(saving || c.state == .speaking)
                }
            }
        }
        .onChange(of: reply) { if saved { saved = false } }
    }
}
