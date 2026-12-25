import EventKit
import Foundation
import FoundationModels
import Observation
import TorqueCore
import UIKit

/// Blitznotiz: ein Gedanke, gesprochen oder getippt, landet ohne Rückfrage im passenden Fach. Zurück geht immer.
@Observable @MainActor final class QuickNote {
    static let shared = QuickNote()

    enum Place: Codable, Equatable { case reminder(String), event(String), journal(UUID), memory(UUID) }
    struct Filed: Identifiable, Codable, Equatable {
        var id = UUID(); var made = Date()
        var raw: String, title: String, kind: NoteKind
        var start: Date?, hasTime = false
        var place: Place
    }
    enum Phase: Equatable { case idle, listening, sorting, done }

    private(set) var phase = Phase.idle
    private(set) var filed: Filed?
    private(set) var problem: String?
    /// Zuletzt Abgelegtes, auch über Siri. Damit geht „Rückgängig“ noch später.
    private(set) var recent: [Filed] = [] { didSet { try? LocalFiles.write(recent, to: Self.file) } }
    /// Text, der noch nirgends liegt. Geht erst verloren, wenn der Nutzer ihn löscht.
    var draft = "" { didSet { UserDefaults.standard.set(draft, forKey: "quicknote.draft") } }

    @ObservationIgnored private static let file = LocalFiles.folder("QuickNote").appending(path: "zuletzt.json")
    @ObservationIgnored private let store = EKEventStore()
    private var c: Conductor { .shared }

    private init() {
        draft = UserDefaults.standard.string(forKey: "quicknote.draft") ?? ""
        load()
        LocalFiles.whenUnlocked { [weak self] in if self?.recent.isEmpty == true { self?.load() } }
    }
    private func load() { if case .value(let v) = LocalFiles.read([Filed].self, at: Self.file), !v.isEmpty { recent = v } }

    // MARK: Bedienung

    func listen() {
        guard phase != .listening, phase != .sorting else { return }
        c.stopAll()
        problem = nil; filed = nil; phase = .listening
        Task {
            do {
                c.sounds.play(.open)
                try await c.listener.start(autoStop: true) { [weak self] text in
                    guard let self, self.phase == .listening else { return }
                    self.phase = .idle
                    let all = [self.draft, text].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
                    guard !all.isEmpty else { self.problem = "Ich habe nichts gehört."; return }
                    self.submit(all)
                }
            } catch { phase = .idle; problem = error.localizedDescription }
        }
    }
    func finishListening() { if phase == .listening { c.listener.stop() } }
    /// Fenster zu: Aufnahme verwerfen, Getipptes bleibt als Entwurf.
    func close() {
        if phase == .listening { c.listener.cancel() }
        if phase != .sorting { phase = .idle }
        filed = nil; problem = nil
    }

    func submit(_ text: String) {
        guard phase != .sorting else { return }
        draft = text; problem = nil; phase = .sorting
        Task {
            do {
                let f = try await file(text)
                draft = ""; filed = f; phase = .done
                c.driver.pulse(0.6); c.sounds.play(.done)
            } catch { phase = .idle; problem = error.localizedDescription; c.sounds.play(.warn) }
        }
    }

    /// Nimmt die Notiz zurück. Der Text bleibt im Eingabefeld.
    func undo(_ f: Filed) {
        do {
            try remove(f)
            draft = f.raw
            if filed?.id == f.id { filed = nil; phase = .idle }
            c.sounds.play(.shift)
            settle()
        } catch { problem = error.localizedDescription }
    }
    /// Erst neu ablegen, dann das Alte entfernen. Scheitert das Ablegen, bleibt alles, wie es war.
    func move(_ f: Filed, to kind: NoteKind) {
        guard kind != f.kind, phase != .sorting else { return }
        problem = nil; phase = .sorting
        Task {
            do {
                let new = try await put(QuickSort.verdict(kind, for: f.raw, now: .now), raw: f.raw)
                try? remove(f)
                filed = new; c.sounds.play(.done)
            } catch { problem = error.localizedDescription; filed = f }
            phase = .done
        }
    }

    /// Zeigt etwas, das anderswo abgelegt wurde, etwa aus dem Teilen-Menü.
    func show(_ f: Filed) { filed = f; problem = nil; phase = .done }

    // MARK: Ablegen

    /// Ordnet ein und legt ab. Auch ohne Oberfläche, etwa für Siri. `kind` überspringt das Einordnen.
    func file(_ raw: String, as kind: NoteKind? = nil) async throws -> Filed {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem("Da stand nichts drin.") }
        if let kind { return try await put(QuickSort.verdict(kind, for: text, now: .now), raw: text) }
        var v = QuickSort.sort(text, now: .now)
        if !v.sure, let second = await opinion(text), second != v.kind { v = QuickSort.verdict(second, for: text, now: .now) }
        return try await put(v, raw: text)
    }

    /// Fragt eine KI, aber höchstens sechs Sekunden. Im Hintergrund nur Apple, dort gibt es keine GPU für die anderen.
    private func opinion(_ text: String) async -> NoteKind? {
        let c = c, active = UIApplication.shared.applicationState == .active
        guard active ? c.brain.canAnswerPersonal : AppleModel.state == .ready else { return nil }
        let ask = Task { () throws -> String in
            active ? try await c.brain.completePersonal(system: QuickSort.prompt, prompt: String(text.prefix(600)), maxTokens: 30)
                : try await AppleShort.answer(system: QuickSort.prompt, prompt: String(text.prefix(600)), maxTokens: 30)
        }
        let clock = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { ask.cancel() } }
        defer { clock.cancel() }
        return (try? await ask.value).flatMap(QuickSort.parse)
    }

    private func put(_ v: NoteVerdict, raw: String) async throws -> Filed {
        let title = v.title
        var out = Filed(raw: raw, title: title, kind: v.kind, start: v.when?.start, hasTime: v.when?.hasTime ?? false, place: .memory(UUID()))
        switch v.kind {
        case .task:
            if !c.agenda.remindersAccess { _ = await c.agenda.requestAccess() }
            guard c.agenda.remindersAccess else { throw AgendaError.noReminderAccess }
            out.place = .reminder(try await c.agenda.addReminder(title: title, due: v.when?.start, hasTime: v.when?.hasTime ?? false))
        case .event:
            if !c.agenda.access { _ = await c.agenda.requestAccess() }
            guard c.agenda.access else { throw AgendaError.noCalendarAccess }
            if let w = v.when, w.hasTime {
                out.place = .event(try await c.agenda.addEvent(title: title, start: w.start, end: w.start.addingTimeInterval(Double(w.minutes ?? 60) * 60)))
            } else if let w = v.when {
                out.place = .event(try allDay(title, from: w.start, to: w.until ?? w.start))
            } else {
                // Kein Tag genannt: die nächste freie Stunde, im Fenster steht, welche
                await c.agenda.refresh()
                guard let slot = Planner.place([DraftItem(title: title, kind: .event)], busy: c.agenda.busy, now: .now, calendar: .current).first else { throw AgendaError.badTime }
                out.start = slot.start; out.hasTime = true
                out.place = .event(try await c.agenda.addEvent(title: title, start: slot.start, end: slot.end))
            }
        case .journal:
            let e = JournalEntry(raw: raw, title: Date().formatted(.dateTime.locale(.de).weekday(.wide).hour().minute()), text: title, mood: 0)
            do { try c.journal.save(e) } catch { throw Problem("Das Tagebuch lässt sich gerade nicht öffnen. Entsperr das iPhone und versuch es noch mal.") }
            out.place = .journal(e.id)
        case .memory:
            guard !MemoryPrompt.containsSecret(raw) else { throw Problem("Das klingt nach Zugangsdaten oder einer Kontonummer. So etwas merke ich mir nicht, leg es in der App Passwörter ab.") }
            let node = MemoryNode(title: title.split(separator: " ").prefix(5).joined(separator: " "), kind: .fact, text: title, source: "Blitznotiz")
            let known = c.memory.graph.nodes.filter { $0.title.count > 3 && title.localizedCaseInsensitiveContains($0.title) }.prefix(4).map(\.id)
            c.memory.upsert(node)
            for id in known { c.memory.link(node.id, id) }
            out.place = .memory(node.id)
        }
        recent = Array(([out] + recent).prefix(12))
        settle()
        return out
    }
    private func allDay(_ title: String, from: Date, to: Date) throws -> String {
        if Planbook.shared.owns {
            let days = max(1, (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: from), to: Calendar.current.startOfDay(for: to)).day ?? 0) + 1)
            let i = Planbook.shared.save(PlanItem(title: title, kind: .event, start: from, minutes: days * 1440, hasTime: false, allDay: true))
            return "plan.\(i.id.uuidString).\(HabitLogic.key(from))"
        }
        guard let calendar = store.defaultCalendarForNewEvents else { throw AgendaError.noCalendar }
        let e = EKEvent(eventStore: store)
        e.calendar = calendar; e.title = title; e.isAllDay = true; e.startDate = from; e.endDate = max(from, to)
        do { try store.save(e, span: .thisEvent, commit: true) } catch { store.reset(); throw error }
        return e.eventIdentifier ?? ""
    }

    /// Entfernt nur, was diese Notiz selbst angelegt hat.
    private func remove(_ f: Filed) throws {
        switch f.place {
        case .reminder(let id), .event(let id): if let p = PlanHit.parse(id) { Planbook.shared.delete(p.item); recent.removeAll { $0.id == f.id }; return }
        default: break
        }
        switch f.place {
        case .reminder(let id):
            if let r = store.calendarItem(withIdentifier: id) as? EKReminder { try store.remove(r, commit: true) }
        case .event(let id):
            // Agenda hängt den Beginn an die Kennung
            let plain = id.range(of: "@", options: .backwards).flatMap { Double(id[$0.upperBound...]) == nil ? nil : String(id[..<$0.lowerBound]) } ?? id
            if let e = store.event(withIdentifier: plain) { try store.remove(e, span: .thisEvent, commit: true) }
        case .journal(let id): if let e = c.journal.entries.first(where: { $0.id == id }) { try c.journal.delete(e) }
        case .memory(let id): c.memory.delete(id)
        }
        recent.removeAll { $0.id == f.id }
    }
    private func settle() {
        Task { await c.agenda.refresh(); c.feedRing(); await c.replan(); Feed.soon() }
    }
}

extension NoteKind {
    var name: String { switch self { case .task: "Aufgabe"; case .event: "Termin"; case .journal: "Tagebuch"; case .memory: "Gedächtnis" } }
    var symbol: String { switch self { case .task: "checklist"; case .event: "calendar"; case .journal: "book.closed"; case .memory: "point.3.connected.trianglepath.dotted" } }
    /// „Als Aufgabe abgelegt“
    var filed: String { switch self { case .task: "Als Aufgabe abgelegt"; case .event: "Als Termin eingetragen"; case .journal: "Im Tagebuch"; case .memory: "Gemerkt" } }
}
extension QuickNote.Filed {
    var time: String? {
        guard let start else { return nil }
        let day = Calendar.current.isDateInToday(start) ? "Heute" : Calendar.current.isDateInTomorrow(start) ? "Morgen" : start.formatted(.dateTime.locale(.de).weekday(.wide).day().month(.wide))
        return hasTime ? "\(day), \(start.clock)" : day
    }
    /// Für Siri
    var spoken: String { "\(kind.filed): \(title)\(time.map { ", \($0)" } ?? "")." }
}

/// Apples Modell ohne Umweg über `Brain`. Es läuft auch, wenn die App nicht vorne ist.
enum AppleShort {
    static func answer(system: String, prompt: String, maxTokens: Int) async throws -> String {
        let session = LanguageModelSession(instructions: system)
        let out = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.4, maximumResponseTokens: maxTokens))
        return out.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
