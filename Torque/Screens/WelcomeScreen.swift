import SwiftUI
import TorqueCore

/// Einstieg als Funkspruch: Slimely fragt, man antwortet. Der Kern steht dahinter und wandert danach in die App.
struct WelcomeScreen: View {
    @Environment(Conductor.self) private var c
    enum Step: String, Codable { case hello, email, password, login, reset, code, renew, second, done, bite, brain, access }
    enum Field { case name, email, password, code }
    @State private var step = Step.hello
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var visible = false
    @State private var known = false              // hat schon ein Konto
    @State private var codeKind = CodeKind.signUp
    @State private var problem: String?
    @State private var job: Task<Void, Never>?
    @State private var slow = false
    @State private var again = 0                  // Sekunden bis „Noch einmal senden“
    @FocusState private var field: Field?
    enum CodeKind: String, Codable { case signUp, login }
    /// Stand der Anmeldung. Wer für den Code zur Mail wechselt, macht danach an derselben Stelle weiter. Das Passwort ist nie dabei.
    struct Draft: Codable { var step = Step.hello; var name = ""; var email = ""; var known = false; var kind = CodeKind.signUp; var date = Date() }
    private var working: Bool { job != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                if !AppDesign.calm { CoreSlot(module: .home, fill: 0.46) }
                WattFigure(pose: pose).frame(maxWidth: .infinity, alignment: .center).padding(.top, 26)
            }
            .frame(maxWidth: .infinity).frame(maxHeight: field != nil ? 190 : pinned == nil ? 330 : 236)
            // Slimely läuft aus, bevor sein unterer Rand zu sehen ist
            .mask { LinearGradient(stops: [.init(color: .black, location: AppDesign.calm ? 0.99 : 0.72), .init(color: AppDesign.calm ? .black : .clear, location: AppDesign.calm ? 1 : 0.95)], startPoint: .top, endPoint: .bottom) }
            .contentShape(Rectangle()).onTapGesture { field = nil }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack(alignment: .topLeading) {
                        // Der Platz reicht für den längsten Spruch. Sonst springt der Regler unter dem Finger weg.
                        if step == .bite { ForEach(0...10, id: \.self) { Text(Watt.sample(bite: $0)).font(speechFont).hidden() } }
                        Emerge(speech, font: speechFont).foregroundStyle(Ink.primary)
                    }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .ignore).accessibilityLabel(speech)
                    answer.id(step).transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively).scrollIndicators(.hidden)
            // Funken und Bahnen des Kerns enden über dem Text
            .background { LinearGradient(stops: [.init(color: Ink.ground.opacity(0), location: 0), .init(color: Ink.ground, location: 0.07)], startPoint: .top, endPoint: .bottom).padding(.top, -24).ignoresSafeArea(edges: .bottom).allowsHitTesting(false) }
            // Der nächste Schritt bleibt immer ganz sichtbar, egal wie lang der Inhalt ist
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let pinned {
                    wide(pinned.title, filled: true, pinned.action).padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 8)
                        .background { LinearGradient(stops: [.init(color: Ink.ground.opacity(0), location: 0), .init(color: Ink.ground, location: 0.3)], startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .bottom) }
                }
            }
        }
        .animation(.torque, value: step).animation(.torque, value: field)
        .onChange(of: step) { _, new in
            problem = nil; visible = false; c.sounds.play(.shift); c.driver.pulse(new == .done ? 1.2 : 0.3)
            c.state = working ? .thinking : .idle
            field = switch new { case .email: .email; case .password, .login: .password; case .code, .second: .code; default: nil }
        }
        .onAppear { resume() }
        .onChange(of: step) { _, _ in remember() }.onChange(of: email) { _, _ in remember() }.onChange(of: name) { _, _ in remember() }
        .onChange(of: c.mailLink, initial: true) { _, new in if let new { c.mailLink = nil; use(link: new) } }
        .task { await c.account.lookForGoogle() }
        .task(id: step) {
            guard step == .code || step == .renew else { return }
            again = 30
            while again > 0, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); again -= 1 }
        }
    }

    // MARK: Weitermachen

    private func remember() { Store.save("welcome", Draft(step: step, name: name, email: email, known: known, kind: codeKind)) }
    private func resume() {
        guard step == .hello else { return }
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "step") { step = ["bite": .bite, "brain": .brain, "access": .access][name] ?? .hello; return }
        #endif
        var d: Draft = Store.load("welcome", Draft())
        name = d.name.isEmpty ? c.nick : d.name; email = d.email; known = d.known; codeKind = d.kind
        if d.date.timeIntervalSinceNow < -3600, d.step != .bite, d.step != .brain, d.step != .access { d.step = .hello }
        if d.step == .second { d.step = known ? .login : .email }
        // Angemeldet, aber noch nicht fertig eingerichtet
        if c.account.user != nil, ![.bite, .brain, .access].contains(d.step) { d.step = .done }
        if d.step == .done, c.account.user == nil { d.step = .hello }
        if d.step != .hello { withAnimation(nil) { step = d.step } }
    }
    private func paste() {
        let board = UIPasteboard.general
        guard let text = board.string ?? board.url?.absoluteString else { problem = AccountError.link.localizedDescription; return }
        use(link: text)
    }
    private func use(link: String) {
        resume()
        if step == .renew { code = link; if password.count >= 8 { renew() } else { field = .password }; return }
        guard step == .code || step == .login || step == .password else { return }
        run { try await c.account.enterLink(link, email: email); if first.isEmpty { name = c.account.user?.name ?? "" }; welcomeIn() }
    }
    private func renew() { run { try await c.account.setNewPassword(email: email, code: code, password: password); welcomeIn() } }

    // MARK: Was Slimely sagt und tut

    private var pose: WattPose {
        if working { return .think }
        if problem != nil { return .smirk }
        switch step {
        case .hello: return field == .name ? .listen : .suitUp
        case .password, .login, .renew: return field == .password || !password.isEmpty ? (visible ? .peek : .hide) : .hide
        case .email, .code, .second, .reset: return .listen
        case .done: return .wave
        case .bite: return c.persona.bite >= 8 ? .point : c.persona.bite >= 4 ? .smirk : .idle
        case .brain, .access: return .idle
        }
    }
    private var speech: String {
        if working { return slow ? "Dauert länger als sonst. Ich bleib dran." : "Moment, ich funke." }
        switch step {
        case .hello: return "\(Festive.greeting(hour: Calendar.current.component(.hour, from: Date()))). Hier Slimely. Wer spricht?"
        case .email: return known ? "Unter welcher Adresse kenne ich dich?" : "\(first). Klingt nach Arbeit. Wohin darf ich dir schreiben?"
        case .password: return visible ? "Ich hab nichts gesehen. Fast nichts." : "Jetzt ein Passwort. Ich schau weg."
        case .login: return visible ? "Das ist es? Mutig." : "Dein Passwort. Ich schau weg."
        case .reset: return "Vergessen. Überrascht mich nicht. Ich schick dir einen Code."
        case .code: return "Die Mail ist raus, an \(email)."
        case .renew: return "Code eintippen und ein neues Passwort. Diesmal eins zum Merken."
        case .second: return "Noch die sechs Ziffern aus deiner Authenticator-App."
        case .done: return "\(first.isEmpty ? "Da bist du ja" : first). Schön, dass du da bist."
        case .bite: return Watt.sample(bite: c.persona.bite)
        case .brain: return "Wer denkt für mich mit?"
        case .access: return "Was ich sehen darf, fragt dich iOS gleich einzeln."
        }
    }
    private var first: String { let n = name.trimmingCharacters(in: .whitespaces); return String(n.split(separator: " ").first ?? "") }

    /// Kurze Sätze groß, lange kleiner, damit darunter Platz bleibt
    private var speechFont: Font { .wide(step == .bite ? 20 : speech.count > 60 ? 22 : 26) }

    private struct Next { var title: String; var action: () -> Void }
    private var pinned: Next? {
        if working { return nil }
        switch step {
        case .bite: return Next(title: "Passt") { step = .brain }
        case .brain: return Next(title: "Weiter") { step = .access }
        case .access: return Next(title: "Rein da") { c.finishWelcome(); c.meeting = true }
        default: return nil
        }
    }

    // MARK: Antworten

    @ViewBuilder private var answer: some View {
        if working {
            VStack(alignment: .leading, spacing: 12) { ProgressView().tint(c.accent); if slow { link("Abbrechen") { stop() } } }.frame(minHeight: 60)
        } else {
            switch step {
            case .hello:
                input("Dein Name", $name, .name, .givenName) { if !first.isEmpty { step = .email } }
                wide("Weiter", filled: true, off: first.isEmpty) { known = false; step = c.account.isConfigured ? .email : .bite; c.nick = first }
                if c.account.isConfigured {
                    google
                    trouble
                    HStack { link("Ich hab schon ein Konto") { known = true; step = .email }; Spacer(); link("Ohne Konto") { c.nick = first; step = .bite } }
                }
            case .email:
                input("E-Mail", $email, .email, .username) { next() }
                trouble
                wide("Weiter", filled: true, off: !email.contains("@")) { next() }
                google
                HStack { link("Lieber mit Code statt Passwort") { sendCode() }; Spacer(); link("Zurück") { step = .hello } }
            case .password:
                secret("Mindestens 8 Zeichen", new: true) { signUp() }
                trouble
                wide("Konto erstellen", filled: true, off: password.count < 8) { signUp() }
                HStack { link("Lieber mit Code") { sendCode() }; Spacer(); link("Zurück") { step = .email } }
            case .login:
                secret("Passwort", new: false) { signIn() }
                trouble
                wide("Anmelden", filled: true, off: password.isEmpty) { signIn() }
                HStack { link("Code statt Passwort") { sendCode() }; Spacer(); link("Vergessen") { step = .reset } }
            case .reset:
                input("E-Mail", $email, .email, .username) {}
                trouble
                wide("Code schicken", filled: true, off: !email.contains("@")) { run { try await c.account.sendReset(email: email); password = ""; code = ""; step = .renew } }
                link("Zurück") { step = .login }
            case .code:
                codeField
                trouble
                wide("Bestätigen", filled: true, off: code.count < 6) { confirm() }
                resend
            case .renew:
                if !code.contains("://") { codeField }
                secret("Neues Passwort", new: true) {}
                trouble
                wide("Speichern und anmelden", filled: true, off: code.count < 6 || password.count < 8) { renew() }
                resend
            case .second:
                codeField
                trouble
                wide("Anmelden", filled: true, off: code.count != 6) { run { try await c.account.finishSecond(code: code); welcomeIn() } }
                link("Abbrechen") { c.account.cancelSecond(); code = ""; step = .hello }
            case .done:
                Text("Noch drei Handgriffe, dann zeig ich dir alles.").font(.read).foregroundStyle(Ink.secondary)
                wide("Los", filled: true) { step = .bite }
            case .bite:
                Text("So rede ich mit dir. Dreh, bis es passt.").font(.read).foregroundStyle(Ink.secondary)
                Knob(title: "Biss", value: Binding(get: { Double(c.persona.bite) }, set: { c.persona.bite = Int($0) }), range: 0...10, size: 124) { "\(Int($0)), \(ConsoleScreen.bite(Int($0)).lowercased())" }
            case .brain:
                BrainChoice()
            case .access:
                reason("calendar", "Kalender und Erinnerungen", "um deinen Tag zu zeigen und Lücken zu finden")
                reason("location", "Ungefährer Ort", "nur für das Wetter")
                reason("mic", "Mikrofon", "erst, wenn du das erste Mal sprichst")
            }
        }
    }
    @ViewBuilder private var google: some View {
        if c.account.google != false {
            wide("Mit Google anmelden") {
                run { try await c.account.signInWithGoogle(); if first.isEmpty { name = c.account.user?.name ?? "" }; welcomeIn() }
            }
        }
    }
    private var resend: some View {
        VStack(alignment: .leading, spacing: 0) {
            if step == .renew, code.contains("://") { Text("Link übernommen. Jetzt noch das neue Passwort.").font(.read).foregroundStyle(c.accent) }
            Text("Steht in der Mail nur ein Link? Halte ihn gedrückt, tippe auf Kopieren und komm zurück. Hast du ihn schon geöffnet und die Seite lädt nicht, kopier einfach die Adresse aus dem Browser.").font(.read).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
            wide("Link einsetzen") { paste() }.padding(.vertical, 10)
            Text("Nichts da? Schau im Spam-Ordner nach.").font(.small).foregroundStyle(Ink.secondary)
            HStack {
                Button(again > 0 ? "Noch einmal in \(again) s" : "Noch einmal senden") {
                    run { if step == .renew { try await c.account.sendReset(email: email) } else { try await c.account.sendCode(email: email, name: first); codeKind = .login }; again = 30; c.say("Ist unterwegs.") }
                }.disabled(again > 0).font(.ui(16, .medium)).foregroundStyle(again > 0 ? Ink.muted : c.accent).monospacedDigit().frame(minHeight: 44)
                Spacer()
                link("Andere Adresse") { code = ""; step = .email }
            }
        }
    }
    @ViewBuilder private var trouble: some View { if let problem { Text(problem).font(.read).foregroundStyle(Ink.warn).fixedSize(horizontal: false, vertical: true) } }

    // MARK: Wege

    private func next() { guard email.contains("@") else { return }; step = known ? .login : .password }
    private func signUp() { run { if try await c.account.signUp(name: first, email: email, password: password) { welcomeIn() } else { codeKind = .signUp; code = ""; step = .code } } }
    private func signIn() { run { try await c.account.signIn(email: email, password: password); if first.isEmpty { name = c.account.user?.name ?? "" }; welcomeIn() } }
    private func sendCode() { run { try await c.account.sendCode(email: email, name: first); codeKind = .login; code = ""; step = .code } }
    private func confirm() {
        run {
            if codeKind == .signUp { try await c.account.confirm(email: email, code: code) } else { try await c.account.enterCode(email: email, code: code) }
            if first.isEmpty { name = c.account.user?.name ?? "" }
            welcomeIn()
        }
    }
    private func welcomeIn() { password = ""; code = ""; c.nick = first; c.sounds.play(.done); step = .done }
    private func stop() { job?.cancel(); job = nil; slow = false; c.state = .idle }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        problem = nil; slow = false; field = nil; c.state = .thinking
        job = Task { @MainActor in
            let clock = Task { @MainActor in try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { slow = true } }
            do { try await work() }
            catch AccountError.secondFactor { code = ""; step = .second }
            catch is CancellationError {}
            catch { if !Task.isCancelled { problem = error.localizedDescription; c.sounds.play(.warn) } }
            clock.cancel()
            if !Task.isCancelled { job = nil; slow = false; c.state = .idle }
        }
    }

    // MARK: Bausteine

    private func input(_ label: String, _ text: Binding<String>, _ f: Field, _ type: UITextContentType, _ go: @escaping () -> Void) -> some View {
        TextField("", text: text, prompt: Text(label).foregroundStyle(Ink.muted)).textContentType(type).focused($field, equals: f).submitLabel(.next).onSubmit(go)
            .keyboardType(f == .email ? .emailAddress : .default).textInputAutocapitalization(f == .email ? .never : .words).autocorrectionDisabled()
            .modifier(FieldLook(on: field == f)).accessibilityLabel(label)
    }
    private func secret(_ label: String, new: Bool, _ go: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Group {
                if visible { TextField("", text: $password, prompt: Text(label).foregroundStyle(Ink.muted)).textInputAutocapitalization(.never).autocorrectionDisabled() }
                else { SecureField("", text: $password, prompt: Text(label).foregroundStyle(Ink.muted)) }
            }.textContentType(new ? .newPassword : .password).focused($field, equals: .password).submitLabel(.go).onSubmit(go)
            Button { visible.toggle(); c.sounds.play(.shift) } label: { Image(systemName: visible ? "eye.slash" : "eye").font(.system(size: 18)).foregroundStyle(Ink.secondary).frame(width: 46, height: 46) }.accessibilityLabel(visible ? "Passwort verbergen" : "Passwort zeigen")
        }.modifier(FieldLook(on: field == .password))
    }
    private var codeField: some View {
        TextField("", text: $code, prompt: Text("000000").foregroundStyle(Ink.muted.opacity(0.4))).textContentType(.oneTimeCode).keyboardType(.numberPad)
            .focused($field, equals: .code).font(.wide(30)).monospacedDigit().modifier(FieldLook(on: field == .code, plain: false)).accessibilityLabel("Code")
            .onChange(of: code) { _, new in
                if new.contains("://") { return }
                let d = String(new.filter(\.isNumber).prefix(8))
                if d != new { code = d }
                if d.count == 6, step == .code { confirm() }
            }
    }
    private func link(_ t: String, _ action: @escaping () -> Void) -> some View { Button(t, action: action).font(.ui(16, .medium)).foregroundStyle(Ink.secondary).frame(minHeight: 44) }
    private func wide(_ t: String, filled: Bool = false, off: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.ui(17, .semibold)).foregroundStyle(filled ? Ink.onLight : Ink.primary).frame(maxWidth: .infinity, minHeight: 54).modifier(ButtonFace(filled: filled))
        }.buttonStyle(PressStyle()).disabled(off).opacity(off ? 0.4 : 1)
    }
    private func reason(_ icon: String, _ t: String, _ why: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon).font(.system(size: 20)).foregroundStyle(c.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text(why).font(.small).foregroundStyle(Ink.secondary) }
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
    }
}

struct FieldLook: ViewModifier {
    @Environment(\.accent) private var accent
    var on: Bool
    var plain = true
    func body(content: Content) -> some View {
        Group { if plain { content.font(.ui(18)) } else { content } }.foregroundStyle(Ink.primary).padding(.horizontal, 16).frame(minHeight: 54)
            .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppDesign.calm ? Ink.field : Color.black.opacity(0.5)); RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? accent : Ink.line, lineWidth: on ? 1.5 : 1) }
            .animation(.quick, value: on)
    }
}
