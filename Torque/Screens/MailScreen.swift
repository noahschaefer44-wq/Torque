import SwiftUI

struct MailScreen: View {
    @Environment(Conductor.self) private var c
    @State private var open: MailThread?

    var body: some View {
        VStack(spacing: 16) {
            ModuleHeader(module: .mail, sub: sub, core: c.mail.signedIn ? 130 : 200)
            if !c.mail.signedIn { MailSetup() }
            else {
                HStack {
                    ActionButton(title: c.buckets.isEmpty ? "Nach Wichtigkeit sortieren" : "Neueste zuerst", icon: "line.3.horizontal.decrease") {
                        if c.buckets.isEmpty { c.sortMail() } else { withAnimation(.torque) { c.buckets = [:] } }
                    }.disabled(c.busy || c.mail.threads.isEmpty)
                    Spacer()
                }.padding(.horizontal, 16)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if c.buckets.isEmpty {
                            ForEach(Array(c.mail.threads.enumerated()), id: \.element.id) { i, t in
                                Button { open = t } label: { row(t) }.buttonStyle(PressStyle())
                            }
                        } else {
                            ForEach(MailBucket.allCases) { b in
                                let list = c.mail.threads.filter { (c.buckets[$0.id] ?? .read) == b }
                                if !list.isEmpty {
                                    HStack { Text(b.name).font(.wide(17, .semibold)).foregroundStyle(b == .answer ? c.accent : Ink.primary); Spacer(); Text("\(list.count)").font(.read.monospacedDigit()).foregroundStyle(Ink.muted) }
                                        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 4)
                                    ForEach(list) { t in Button { open = t } label: { row(t) }.buttonStyle(PressStyle()) }
                                }
                            }
                        }
                        if c.mail.threads.isEmpty { Text("Keine Mails aus den letzten sieben Tagen").font(.read).foregroundStyle(Ink.secondary).padding(.top, 48) }
                    }.padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .refreshable { await c.refreshMail() }
            }
        }
        .sheet(item: $open) { t in
            MailDetail(thread: t).environment(c).environment(\.accent, c.accent)
                .presentationBackground(Color.black.opacity(0.88)).presentationDragIndicator(.visible).presentationCornerRadius(20)
        }
    }
    private var sub: String {
        guard c.mail.signedIn else { return "Nicht verbunden" }
        let n = c.mail.threads.filter(\.unread).count
        return n == 0 ? "Alles gelesen" : "\(n) ungelesen"
    }
    private func row(_ t: MailThread) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(t.unread ? c.accent : .clear).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(t.fromName).font(.system(size: 17, weight: t.unread ? .semibold : .regular)).foregroundStyle(Ink.primary).lineLimit(1)
                    Spacer()
                    Text(Calendar.current.isDateInToday(t.date) ? t.date.clock : t.date.formatted(.dateTime.locale(.de).day().month(.abbreviated))).font(.ui(13).monospacedDigit()).foregroundStyle(Ink.muted)
                }
                Text(t.subject).font(.ui(15)).foregroundStyle(t.unread ? Ink.primary : Ink.secondary).lineLimit(1)
                Text(t.snippet).font(.small).foregroundStyle(Ink.muted).lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 12).padding(.trailing, 20).padding(.leading, 17)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 32) }
        .contentShape(Rectangle())
    }
}

struct MailSetup: View {
    @Environment(Conductor.self) private var c
    @State private var id = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Gmail verbinden").font(.wide(20, .semibold))
                Text("Google verlangt für eigene Apps eine eigene Kennung. Du legst sie einmal kostenlos in der Google Cloud Console an, die Schritte stehen in der Anleitung im Repo. Torque kann lesen und Entwürfe speichern, aber nichts senden.")
                    .font(.read).foregroundStyle(Ink.secondary).lineSpacing(3)
                TextField("", text: $id, prompt: Text("Client-ID, endet auf googleusercontent.com").foregroundStyle(Ink.muted), axis: .vertical)
                    .font(.ui(15)).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .padding(12).background { Plate(cut: 8).fill(Color.white.opacity(0.06)) }
                ActionButton(title: "Mit Google anmelden", icon: "arrow.right", filled: true) {
                    c.mail.clientID = id.trimmingCharacters(in: .whitespacesAndNewlines); c.connectMail()
                }.disabled(id.isEmpty).opacity(id.isEmpty ? 0.4 : 1)
            }
            .foregroundStyle(Ink.primary).padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .plate().padding(.horizontal, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { id = c.mail.clientID }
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
                    answer(mail)
                    Text(mail.text).font(.read).lineSpacing(3).foregroundStyle(Ink.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                } else if let problem { Text(problem).font(.read).foregroundStyle(Ink.secondary) }
                else { ProgressView().frame(maxWidth: .infinity).padding(.top, 48) }
            }
            .padding(20).padding(.top, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(Notices())
        .task { do { mail = try await c.mail.body(of: thread) } catch { problem = error.localizedDescription } }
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
                    ActionButton(title: saved ? "Liegt in Gmail" : "Als Entwurf speichern", icon: saved ? "checkmark" : "tray.and.arrow.down", filled: !saved) {
                        saving = true
                        Task { saved = await c.saveDraft(mail, text: reply); saving = false }
                    }.disabled(saved || saving || c.state == .speaking)
                }
            }
        }
        .onChange(of: reply) { if saved { saved = false } }
    }
}
