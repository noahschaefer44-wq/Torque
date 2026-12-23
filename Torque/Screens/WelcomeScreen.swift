import SwiftUI

/// Einstieg für neue Nutzer. Der Kern bleibt derselbe und wandert danach in die App.
struct WelcomeScreen: View {
    @Environment(Conductor.self) private var c
    enum Step { case start, signUp, signIn, reset, confirm, renew, name, watt, brain, access }
    @State private var step = Step.start
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var problem: String?
    @State private var working = false
    @FocusState private var field: Field?
    enum Field { case name, email, password, code }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CoreSlot(module: .home, fill: step == .start ? 0.43 : 0.38)
                .frame(maxWidth: step == .start ? .infinity : 200).aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .frame(maxHeight: field != nil ? 110 : (step == .start ? .infinity : 180))
                .padding(.top, 8)
            if step != .start { Spacer(minLength: 12) }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { page }.frame(maxWidth: .infinity, alignment: .leading).id(step)
            }
            .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            .fixedSize(horizontal: false, vertical: step == .start)
            .transition(.opacity)
        }
        .padding(.horizontal, 24).padding(.bottom, 16)
        .animation(.torque, value: step).animation(.torque, value: field)
        .onChange(of: step) { problem = nil; field = nil; c.sounds.play(.shift); c.driver.pulse(0.3); c.state = step == .brain ? .thinking : step == .access ? .listening : .idle }
        .onAppear { name = c.nick }
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .start:
            Emerge("Torque", font: .wide(52, .bold)).foregroundStyle(Ink.primary)
            Text("Sag, was ansteht. Torque ordnet deinen Tag und merkt sich, was zählt.")
                .font(.ui(19)).lineSpacing(4).foregroundStyle(Ink.secondary).rise(3)
            VStack(spacing: 12) {
                if c.account.isConfigured {
                    wide("Konto erstellen", filled: true) { step = .signUp }
                    wide("Anmelden") { step = .signIn }
                    Button("Ohne Konto weiter") { step = .name }.font(.ui(16, .medium)).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, minHeight: 44)
                } else { wide("Loslegen", filled: true) { step = .name } }
            }.padding(.top, 8).rise(5)
        case .signUp:
            title("Konto erstellen", "Danach kannst du Tagebuch und Gedächtnis verschlüsselt auf mehreren Geräten nutzen. Termine und Mails bleiben auf dem iPhone.")
            input("Name", $name, .name, .givenName)
            input("E-Mail", $email, .email, .username)
            secret(new: true)
            trouble
            wide("Konto erstellen", filled: true, off: email.isEmpty || password.count < 8 || name.isEmpty) { run { step = try await c.account.signUp(name: name, email: email, password: password) ? .name : .confirm } }
            link("Schon registriert? Anmelden") { step = .signIn }
            back
        case .signIn:
            title("Anmelden", nil)
            input("E-Mail", $email, .email, .username)
            secret(new: false)
            trouble
            wide("Anmelden", filled: true, off: email.isEmpty || password.isEmpty) { run { try await c.account.signIn(email: email, password: password); name = c.account.user?.name ?? name; step = .name } }
            link("Passwort vergessen") { step = .reset }
            back
        case .reset:
            title("Passwort zurücksetzen", "Gibt es zu der Adresse ein Konto, bekommst du einen Code.")
            input("E-Mail", $email, .email, .username)
            trouble
            wide("Code anfordern", filled: true, off: email.isEmpty) { run { try await c.account.sendReset(email: email); password = ""; step = .renew } }
            back
        case .confirm:
            title("Code eingeben", "Wir haben ihn an \(email) geschickt. Steht in der Mail nur ein Link, tippe ihn an und melde dich danach an.")
            codeField
            trouble
            wide("Bestätigen", filled: true, off: code.count < 6) { run { try await c.account.confirm(email: email, code: code); code = ""; step = .name } }
            link("Zur Anmeldung") { step = .signIn }
            back
        case .renew:
            title("Neues Passwort", "Gibt es zu \(email) ein Konto, ist ein Code unterwegs.")
            codeField
            secret(new: true)
            trouble
            wide("Passwort speichern", filled: true, off: code.count < 6 || password.count < 8) { run { try await c.account.setNewPassword(email: email, code: code, password: password); code = ""; step = .name } }
            back
        case .name:
            title("Wie soll Torque dich nennen?", nil)
            input("Vorname", $name, .name, .givenName)
            wide("Weiter", filled: true) { c.nick = name.trimmingCharacters(in: .whitespaces); step = .watt }
        case .watt:
            title("Das ist Watt.", "Er kennt deinen Tag und redet, wie du es einstellst.")
            HStack(alignment: .bottom, spacing: 8) {
                WattFigure(pose: c.persona.bite >= 8 ? .point : c.persona.bite >= 4 ? .smirk : .idle).frame(width: 140, height: 182)
                Text(Watt.nudge(kind: "postponed", subject: "Zahnarzt", bite: c.persona.bite)).font(.ui(18)).lineSpacing(4).foregroundStyle(Ink.primary).padding(.bottom, 20)
            }
            Knob(title: "Biss", value: Binding(get: { Double(c.persona.bite) }, set: { c.persona.bite = Int($0) }), range: 0...10, size: 120) { "\(Int($0)), \(ConsoleScreen.bite(Int($0)).lowercased())" }
            wide("Weiter", filled: true) { step = .brain }
        case .brain:
            title("Wer denkt für dich?", "Das kannst du jederzeit im Pult ändern.")
            BrainChoice()
            wide("Weiter", filled: true) { step = .access }
        case .access:
            title("Was Torque benutzen darf", "iOS fragt dich jeweils einzeln. Alles lässt sich ablehnen.")
            reason("calendar", "Kalender und Erinnerungen", "um deinen Tag zu zeigen und Lücken zu finden")
            reason("location", "Ungefährer Ort", "nur für das Wetter")
            reason("mic", "Mikrofon und Spracherkennung", "erst, wenn du das erste Mal sprichst")
            wide("Torque starten", filled: true) { c.finishWelcome(); c.meeting = true }
        }
    }

    private func title(_ t: String, _ sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Emerge(t, font: .wide(28, .semibold)).foregroundStyle(Ink.primary)
            if let sub { Text(sub).font(.read).lineSpacing(3).foregroundStyle(Ink.secondary).rise(2) }
        }
    }
    private func input(_ label: String, _ text: Binding<String>, _ f: Field, _ type: UITextContentType) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.small).foregroundStyle(Ink.secondary)
            TextField("", text: text).textContentType(type).focused($field, equals: f)
                .keyboardType(f == .email ? .emailAddress : .default).textInputAutocapitalization(f == .email ? .never : .words).autocorrectionDisabled()
                .modifier(FieldLook(on: field == f)).accessibilityLabel(label)
        }
    }
    private func secret(new: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(new ? "Passwort, mindestens 8 Zeichen" : "Passwort").font(.small).foregroundStyle(Ink.secondary)
            SecureField("", text: $password).textContentType(new ? .newPassword : .password).focused($field, equals: .password).modifier(FieldLook(on: field == .password)).accessibilityLabel("Passwort")
        }
    }
    private var codeField: some View {
        TextField("", text: $code, prompt: Text("Code").foregroundStyle(Ink.muted)).textContentType(.oneTimeCode).keyboardType(.numberPad)
            .focused($field, equals: .code).monospacedDigit().modifier(FieldLook(on: field == .code)).accessibilityLabel("Code aus der E-Mail")
            .onChange(of: code) { _, new in let d = String(new.filter(\.isNumber).prefix(8)); if d != new { code = d } }
    }
    @ViewBuilder private var trouble: some View { if let problem { Text(problem).font(.small).foregroundStyle(Ink.warn) } }
    private var back: some View { link("Zurück") { step = .start } }
    private func link(_ t: String, _ action: @escaping () -> Void) -> some View { Button(t, action: action).font(.ui(16, .medium)).foregroundStyle(Ink.secondary).frame(minHeight: 44) }
    private func wide(_ t: String, filled: Bool = false, off: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack { Text(t).opacity(working && filled ? 0 : 1); if working && filled { ProgressView().tint(.black) } }
                .font(.ui(17, .semibold)).foregroundStyle(filled ? Ink.onLight : Ink.primary).frame(maxWidth: .infinity, minHeight: 54)
                .modifier(ButtonFace(filled: filled))
        }.buttonStyle(PressStyle()).disabled(off || working).opacity(off ? 0.4 : 1)
    }
    private func reason(_ icon: String, _ t: String, _ why: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon).font(.ui(20)).foregroundStyle(c.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.ui(17, .medium)).foregroundStyle(Ink.primary); Text(why).font(.small).foregroundStyle(Ink.secondary) }
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        working = true; problem = nil
        Task { do { try await work() } catch { problem = error.localizedDescription }; working = false }
    }
}

private struct FieldLook: ViewModifier {
    @Environment(\.accent) private var accent
    var on: Bool
    func body(content: Content) -> some View {
        content.font(.ui(18)).foregroundStyle(Ink.primary).padding(.horizontal, 14).frame(minHeight: 52)
            .background { Plate(cut: 10).fill(Color(white: 0.08)); Plate(cut: 10).strokeBorder(on ? accent : Ink.line, lineWidth: 1) }
            .animation(.quick, value: on)
    }
}
