import Contacts
import Foundation
import HealthKit
import Observation
import TorqueCore

enum LinkError: LocalizedError {
    case token, contacts, contactsKey, answer(String), notConnected
    var errorDescription: String? {
        switch self {
        case .token: "Der Schlüssel ist leer oder enthält ungültige Zeichen."
        case .contacts: "Torque darf nicht auf Kontakte zugreifen. Erlaube es in den iOS-Einstellungen."
        case .contactsKey: "Diese Installation darf nicht nach Kontakten fragen."
        case .answer(let name): "\(name) hat unverständlich geantwortet."
        case .notConnected: "Dieser Dienst ist nicht verbunden."
        }
    }
}

/// Verbindungen nach außen. Health und Kontakte werden nur gelesen. Tokens liegen im Schlüsselbund.
@Observable @MainActor final class Links: LinksProtocol {
    private(set) var health: HealthDay?
    private(set) var healthProblem: String?
    /// Trainings der letzten 14 Tage, für `Habits.count`.
    private(set) var recentWorkouts: [Workout] = []
    private(set) var birthdays: [Birthday] = []       // nächste zuerst
    private(set) var todos: [TodoTask] = []           // nach Fälligkeit, ohne Datum zuletzt. Priorität 4 ist die höchste.
    private(set) var repos: [RepoStatus] = []         // nur Repos mit Actions-Lauf
    private(set) var todoistOn: Bool { didSet { UserDefaults.standard.set(todoistOn, forKey: "links.todoist") } }
    private(set) var githubOn: Bool { didSet { UserDefaults.standard.set(githubOn, forKey: "links.github") } }
    /// Grund, falls der letzte Abruf nicht geklappt hat. Alte Daten bleiben stehen.
    private(set) var todoistProblem: String?
    private(set) var githubProblem: String?

    @ObservationIgnored private let healthStore = HKHealthStore()
    private static let todoistKey = "todoist.token", githubKey = "github.token"

    init() {
        todoistOn = UserDefaults.standard.bool(forKey: "links.todoist")
        githubOn = UserDefaults.standard.bool(forKey: "links.github")
    }

    func refresh() async {
        if UserDefaults.standard.bool(forKey: "links.health") { await readHealth() }
        if UserDefaults.standard.bool(forKey: "links.contacts"), Self.contactsAllowed { try? await readBirthdays() }
        if todoistOn, let token = Self.token(Self.todoistKey) {
            do { try await loadTodos(token); todoistProblem = nil } catch { todoistProblem = error.localizedDescription }
        }
        if githubOn, let token = Self.token(Self.githubKey) {
            do { try await loadRepos(token); githubProblem = nil } catch { githubProblem = error.localizedDescription }
        }
    }

    func disconnect(todoist: Bool, github: Bool) {
        if todoist { Keychain.delete(Self.todoistKey); todoistOn = false; todos = []; todoistProblem = nil }
        if github { Keychain.delete(Self.githubKey); githubOn = false; repos = []; githubProblem = nil }
    }

    private static func token(_ key: String) -> String? { Keychain.get(key).flatMap { String(data: $0, encoding: .utf8) } }

    private static func clean(_ token: String) throws -> String {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count < 500, t.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { throw LinkError.token }
        return t
    }

    // MARK: Apple Health

    func connectHealth() async {
        // Ohne diesen Eintrag beendet iOS die App beim Fragen.
        guard Bundle.main.object(forInfoDictionaryKey: "NSHealthShareUsageDescription") != nil else {
            healthProblem = "Diese Installation darf nicht nach Apple Health fragen."
            return
        }
        guard HKHealthStore.isHealthDataAvailable() else { healthProblem = "Apple Health gibt es auf diesem Gerät nicht."; return }
        do {
            let types: Set<HKObjectType> = [HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]
            try await healthStore.requestAuthorization(toShare: [], read: types)
            UserDefaults.standard.set(true, forKey: "links.health")
            await readHealth()
        } catch {
            healthProblem = error.localizedDescription.localizedCaseInsensitiveContains("entitlement")
                ? "Die Signatur dieser Installation erlaubt kein Apple Health. Dafür braucht das Zertifikat die Berechtigung HealthKit."
                : "Apple Health hat den Zugriff nicht erlaubt."
        }
    }

    private func readHealth() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let cal = Calendar.current, now = Date.now, today = cal.startOfDay(for: now)
        let evening = cal.date(byAdding: .hour, value: -6, to: today) ?? today      // Schlaf ab 18 Uhr gestern
        let start = cal.date(byAdding: .day, value: -13, to: today) ?? today
        func since(_ date: Date) -> NSPredicate { HKQuery.predicateForSamples(withStart: date, end: now, options: []) }

        let stepQuery = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: since(today)), options: .cumulativeSum)
        let sleepQuery = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: since(evening))], sortDescriptors: [SortDescriptor(\.startDate)])
        let sportQuery = HKSampleQueryDescriptor(predicates: [.workout(since(start))], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        let steps = (try? await stepQuery.result(for: healthStore))?.sumQuantity()?.doubleValue(for: .count())
        let sleep = (try? await sleepQuery.result(for: healthStore)) ?? []
        let sport = (try? await sportQuery.result(for: healthStore)) ?? []

        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let hours = SleepLogic.hours(sleep.filter { asleep.contains($0.value) }.map { ($0.startDate, $0.endDate) })
        recentWorkouts = sport.map { w in
            let energy = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
            return Workout(name: Self.name(w.workoutActivityType), start: w.startDate, minutes: Int((w.duration / 60).rounded()), kcal: Int(energy.rounded()))
        }
        // Ob das Lesen erlaubt ist, verrät iOS nicht. Ohne Daten bleibt nur der Hinweis.
        if steps == nil, hours == nil, recentWorkouts.isEmpty {
            health = nil
            healthProblem = "Apple Health liefert keine Daten. Prüfe in der Health-App, ob Torque lesen darf."
        } else {
            health = HealthDay(steps: Int(steps ?? 0), sleepHours: hours, workouts: recentWorkouts.filter { $0.start >= today })
            healthProblem = nil
        }
    }

    private static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "Laufen"
        case .walking: "Gehen"
        case .cycling: "Radfahren"
        case .swimming: "Schwimmen"
        case .hiking: "Wandern"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Krafttraining"
        case .highIntensityIntervalTraining: "Intervalltraining"
        case .yoga: "Yoga"
        case .soccer: "Fußball"
        case .climbing: "Klettern"
        case .rowing: "Rudern"
        case .coreTraining: "Rumpftraining"
        default: "Training"
        }
    }

    // MARK: Geburtstage

    private static var contactsAllowed: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .authorized || status == .limited
    }

    func connectContacts() async throws {
        guard Bundle.main.object(forInfoDictionaryKey: "NSContactsUsageDescription") != nil else { throw LinkError.contactsKey }
        if !Self.contactsAllowed { _ = try? await CNContactStore().requestAccess(for: .contacts) }
        guard Self.contactsAllowed else { throw LinkError.contacts }
        UserDefaults.standard.set(true, forKey: "links.contacts")
        try await readBirthdays()
    }

    private func readBirthdays() async throws {
        birthdays = try await Task.detached(priority: .utility) { () throws -> [Birthday] in
            let request = CNContactFetchRequest(keysToFetch: [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactBirthdayKey as CNKeyDescriptor])
            var out: [Birthday] = []
            try CNContactStore().enumerateContacts(with: request) { person, _ in
                guard let b = person.birthday, let day = b.day, let month = b.month, let name = CNContactFormatter.string(from: person, style: .fullName),
                      let next = BirthdayLogic.next(day: day, month: month, year: b.year, now: .now) else { return }
                out.append(Birthday(id: person.identifier, name: name, next: next.date, turns: next.turns))
            }
            return out.sorted { ($0.next, $0.name) < ($1.next, $1.name) }
        }.value
    }

    // MARK: Todoist (API v1)

    private static let todoist = URL(string: "https://api.todoist.com/api/v1/tasks")!

    func connectTodoist(token: String) async throws {
        let token = try Self.clean(token)
        let list = try await Self.fetchTodos(token)
        try Keychain.set(Data(token.utf8), for: Self.todoistKey)
        todos = list; todoistOn = true; todoistProblem = nil
    }

    /// Wiederkehrende Aufgaben setzt Todoist beim Abhaken selbst auf den nächsten Termin.
    func complete(_ task: TodoTask) async throws {
        guard todoistOn, let token = Self.token(Self.todoistKey) else { throw LinkError.notConnected }
        _ = try await Web.load(Self.todoist.appending(path: task.id).appending(path: "close"), service: "Todoist", method: "POST", token: token)
        todos.removeAll { $0.id == task.id }
        // Abgehakt ist es schon. Klappt nur das Neuladen nicht, ist das kein Fehler beim Abhaken.
        if task.recurring { try? await loadTodos(token) }
    }

    private func loadTodos(_ token: String) async throws {
        let list = try await Self.fetchTodos(token)
        // Inzwischen getrennt oder anders verbunden
        guard todoistOn, Self.token(Self.todoistKey) == token else { return }
        todos = list
    }

    private struct TodoPage: Decodable {
        struct Item: Decodable { var id: String; var content: String; var due: Due?; var priority: Int? }
        struct Due: Decodable { var date: String; var is_recurring: Bool? }
        var results: [Item]; var next_cursor: String?
    }

    private static func fetchTodos(_ token: String) async throws -> [TodoTask] {
        var out: [TodoTask] = [], cursor: String?
        // 2000 Aufgaben reichen, die Grenze schützt vor einer Endlosschleife.
        for _ in 0..<10 {
            var query = [URLQueryItem(name: "limit", value: "200")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let data = try await Web.load(todoist.appending(queryItems: query), service: "Todoist", token: token)
            guard let page = try? JSONDecoder().decode(TodoPage.self, from: data) else { throw LinkError.answer("Todoist") }
            for t in page.results {
                let due = t.due.flatMap { TodoistDue.parse($0.date) }
                out.append(TodoTask(id: t.id, title: t.content, due: due?.date, hasTime: due?.hasTime ?? false, recurring: t.due?.is_recurring ?? false, priority: t.priority ?? 1))
            }
            guard let next = page.next_cursor, !next.isEmpty, next != cursor else { break }
            cursor = next
        }
        return out.sorted { ($0.due ?? .distantFuture, -$0.priority, $0.title) < ($1.due ?? .distantFuture, -$1.priority, $1.title) }
    }

    // MARK: GitHub

    func connectGitHub(token: String) async throws {
        let token = try Self.clean(token)
        let list = try await Self.fetchRepos(token)
        try Keychain.set(Data(token.utf8), for: Self.githubKey)
        repos = list; githubOn = true; githubProblem = nil
    }

    private func loadRepos(_ token: String) async throws {
        let list = try await Self.fetchRepos(token)
        guard githubOn, Self.token(Self.githubKey) == token else { return }
        repos = list
    }

    private struct Repo: Decodable { var id: Int; var name: String; var full_name: String }
    private struct Runs: Decodable {
        struct Run: Decodable { var name: String?; var display_title: String?; var status: String?; var conclusion: String?; var updated_at: Date; var html_url: String }
        var workflow_runs: [Run]
    }

    /// Die zehn zuletzt geänderten eigenen Repos. `state` ist das Ergebnis des Laufs (success, failure …) oder sein Stand (queued, in_progress).
    private static func fetchRepos(_ token: String) async throws -> [RepoStatus] {
        let base = URL(string: "https://api.github.com")!, decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let query = [URLQueryItem(name: "affiliation", value: "owner"), URLQueryItem(name: "sort", value: "pushed"), URLQueryItem(name: "per_page", value: "10")]
        let data = try await Web.load(base.appending(path: "user/repos").appending(queryItems: query), service: "GitHub", token: token)
        guard let list = try? decoder.decode([Repo].self, from: data) else { throw LinkError.answer("GitHub") }
        var out: [RepoStatus] = [], refused: Error?
        for repo in list {
            do {
                let url = base.appending(path: "repos/\(repo.full_name)/actions/runs").appending(queryItems: [URLQueryItem(name: "per_page", value: "1")])
                let answer = try await Web.load(url, service: "GitHub", token: token)
                guard let runs = try? decoder.decode(Runs.self, from: answer) else { throw LinkError.answer("GitHub") }
                guard let run = runs.workflow_runs.first else { continue }
                out.append(RepoStatus(id: String(repo.id), name: repo.name, run: run.display_title ?? run.name ?? "", state: run.conclusion ?? run.status ?? "", updated: run.updated_at, url: run.html_url))
            } catch let error as Web.Failure where error.status == 403 || error.status == 404 { refused = error }
        }
        // Dem Schlüssel fehlt das Recht „Actions: Read“.
        if out.isEmpty, let refused { throw refused }
        return out.sorted { $0.updated > $1.updated }
    }
}
