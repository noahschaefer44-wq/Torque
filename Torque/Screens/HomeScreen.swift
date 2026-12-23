import SwiftUI
import TorqueCore

struct HomeScreen: View {
    @Environment(Conductor.self) private var c
    @State private var draft = ""
    @FocusState private var typing: Bool

    private var talking: Bool { !c.turns.isEmpty || !c.live.isEmpty || c.plan != nil }
    private var today: [DayEvent] { c.agenda.events(on: Date()) }

    var body: some View {
        VStack(spacing: 0) {
            topLine
            ZStack {
                if let end = c.focusEnd, !talking, !typing { FocusRing(end: end, length: c.focusLength).transition(.opacity) }
                else { DayRing(events: today, shown: c.booted && !talking && !typing).opacity(talking || typing ? 0 : 1).transition(.opacity) }
                CoreSlot(active: c.module == .home, fill: talking || typing ? 0.36 : 0.30)
            }
            .frame(maxWidth: talking || typing ? 190 : .infinity)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxHeight: talking || typing ? 150 : .infinity)
            .contentShape(Rectangle())
            .onTapGesture { typing = false; if c.state == .speaking || c.state == .thinking { c.stopAll() } else { c.toggleListening() } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Torque")
            .accessibilityHint("Tippen, um zu sprechen")

            if c.plan != nil { PlanPanel() }
            else if talking { conversation }
            else if let end = c.focusEnd { FocusClock(end: end) }
            else if c.state != .listening { nextUp; quick }
            Spacer(minLength: 0)
            if c.plan == nil, let skill = c.extensions.activeSkill {
                HStack(spacing: 8) {
                    Label(skill.name, systemImage: skill.symbol).font(.ui(14, .medium)).foregroundStyle(c.accent)
                    Button { withAnimation(.quick) { c.extensions.activeSkill = nil } } label: { Image(systemName: "xmark").font(.ui(12, .semibold)).foregroundStyle(Ink.muted).frame(width: 44, height: 36) }.accessibilityLabel("\(skill.name) ausschalten")
                    Spacer()
                }.padding(.leading, 32)
            }
            if c.plan == nil { inputLine }
        }
        .animation(.torque, value: talking)
        .animation(.torque, value: typing)
        .animation(.torque, value: c.state)
    }

    private var topLine: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Emerge(Date().formatted(.dateTime.locale(.de).weekday(.wide)), font: .wide(22, .semibold)).foregroundStyle(Ink.primary)
                Text(Date().formatted(.dateTime.locale(.de).day().month(.wide)) + (NetGate.shared.offlineMode ? ", offline" : "")).font(.small).foregroundStyle(Ink.secondary)
            }
            Spacer()
            if talking, c.plan == nil {
                Button("Merken") { c.rememberConversation() }
                    .font(.ui(15, .medium)).foregroundStyle(c.accent).frame(minHeight: 44).padding(.trailing, 16).disabled(c.busy)
                Button("Schließen") { c.stopAll(); withAnimation(.torque) { c.turns = [] } }
                    .font(.ui(15, .medium)).foregroundStyle(Ink.secondary).frame(minHeight: 44)
            } else if let w = c.system.weather {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: w.symbol).font(.ui(18))
                        Text("\(Int(w.temperature.rounded()))°").font(.wide(22, .semibold)).contentTransition(.numericText())
                    }.foregroundStyle(Ink.primary)
                    Text(w.rainChance > 20 ? "\(w.text), Regen \(w.rainChance) %" : w.text).font(.small).foregroundStyle(Ink.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    @ViewBuilder private var nextUp: some View {
        let now = Date()
        let next = c.agenda.events.first { !$0.isAllDay && $0.end > now }
        VStack(spacing: 8) {
            if !c.agenda.access {
                Text("Kalender nicht freigegeben").font(.wide(17)).foregroundStyle(Ink.primary)
                Text("Erlaube den Zugriff in den iOS-Einstellungen").font(.small).foregroundStyle(Ink.secondary)
            } else if let e = next {
                Text(e.title).font(.wide(20, .semibold)).foregroundStyle(Ink.primary).lineLimit(2).multilineTextAlignment(.center)
                Text(e.start <= now ? "läuft bis \(e.end.clock)" : nextLabel(e.start)).font(.read.monospacedDigit()).foregroundStyle(c.accent)
            } else {
                Text("Nichts geplant").font(.wide(20, .semibold)).foregroundStyle(Ink.primary)
                Text("in den nächsten 14 Tagen").font(.small).foregroundStyle(Ink.secondary)
            }
        }
        .padding(.horizontal, 32)
        .transition(.opacity)
        .onTapGesture { c.open(.day) }
    }
    private var quick: some View {
        HStack(spacing: 12) {
            ActionButton(title: Calendar.current.component(.hour, from: Date()) >= 18 ? "Abendbericht" : "Lagebericht", icon: "text.alignleft") { c.briefing() }
            Menu {
                ForEach([15, 25, 50], id: \.self) { m in Button("\(m) Minuten") { c.startFocus(minutes: m) } }
            } label: {
                Label("Fokus", systemImage: "timer").font(.ui(15, .semibold)).foregroundStyle(Ink.primary).padding(.horizontal, 16).frame(minHeight: 44).modifier(ButtonFace(filled: false))
            }
        }.padding(.top, 20).rise(6)
    }
    private func nextLabel(_ d: Date) -> String {
        let day = Calendar.current.isDateInToday(d) ? "heute" : Calendar.current.isDateInTomorrow(d) ? "morgen" : d.formatted(.dateTime.locale(.de).weekday(.wide))
        return "\(day) um \(d.clock)"
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(c.turns) { t in bubble(t.text, mine: t.role == .user).id(t.id) }
                    if !c.live.isEmpty { bubble(c.live, mine: false) }
                    if let step = c.step { Label(step, systemImage: "magnifyingglass").font(.small).foregroundStyle(Ink.secondary).transition(.opacity) }
                    if !c.recalled.isEmpty { recalled }
                    if c.state != .thinking { ForEach(c.extensions.lastSources, id: \.url) { src in if let u = URL(string: src.url) { Link(destination: u) { Label(src.title, systemImage: "link").font(.small).lineLimit(1).frame(minHeight: 32) } } } }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom) }
            .onChange(of: c.live) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: c.turns.count) { withAnimation(.torque) { proxy.scrollTo("end", anchor: .bottom) } }
        }
    }
    @ViewBuilder private func bubble(_ text: String, mine: Bool) -> some View {
        if mine {
            Text(text).font(.read).foregroundStyle(Ink.secondary).frame(maxWidth: .infinity, alignment: .trailing).multilineTextAlignment(.trailing).padding(.leading, 56)
        } else {
            Text(text).font(.ui(19)).lineSpacing(4).foregroundStyle(Ink.primary).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
    }

    /// Welche Einträge des Gedächtnisses in die Antwort eingeflossen sind.
    private var recalled: some View {
        let names = c.memory.graph.nodes.filter { c.recalled.contains($0.id) }.map(\.title)
        return Button { c.open(.memory) } label: {
            Label(names.joined(separator: ", "), systemImage: Module.memory.icon).font(.small).foregroundStyle(Ink.secondary).multilineTextAlignment(.leading).frame(minHeight: 44)
        }.accessibilityLabel("Aus dem Gedächtnis: \(names.joined(separator: ", "))")
    }

    private var inputLine: some View {
        HStack(spacing: 12) {
            Group {
                if c.state == .listening {
                    Text(c.listener.transcript.isEmpty ? "Ich höre" : c.listener.transcript)
                        .font(.read).foregroundStyle(c.listener.transcript.isEmpty ? Ink.secondary : Ink.primary)
                        .lineLimit(3).truncationMode(.head).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                } else {
                    TextField("", text: $draft, prompt: Text("Morgen 9 Uhr Zahnarzt").foregroundStyle(Ink.muted), axis: .vertical)
                        .font(.read).lineLimit(1...4).focused($typing).submitLabel(.send).frame(minHeight: 48)
                        .onChange(of: draft) { _, new in if new.hasSuffix("\n") { send() } }
                }
            }
            Button { if draft.isEmpty { typing = false; c.busy ? c.stopAll() : c.toggleListening() } else { send() } } label: {
                Image(systemName: !draft.isEmpty ? "arrow.up" : c.busy || c.state == .listening ? "stop.fill" : "mic.fill")
                    .font(.ui(18, .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.black).frame(width: 48, height: 48)
                    .background(Color.white, in: Circle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(!draft.isEmpty ? "Senden" : c.busy || c.state == .listening ? "Stopp" : "Sprechen")
        }
        .padding(.leading, 20).padding(6)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .padding(.horizontal, 16).padding(.bottom, 12)
    }
    private func send() {
        let t = draft; draft = ""; typing = false
        c.submit(t)
    }
}

/// Vorschlag der KI. Nichts landet im Kalender, bevor hier bestätigt wurde.
struct PlanPanel: View {
    @Environment(Conductor.self) private var c
    @State private var items: [PlacedItem] = []

    private var count: Int { items.filter(\.include).count }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Emerge("Vorschlag", font: .wide(22, .semibold)).padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach($items) { $item in row($item).rise(items.firstIndex { $0.id == item.id } ?? 0) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 12) {
                ActionButton(title: "Verwerfen") { withAnimation(.torque) { c.plan = nil } }
                Spacer()
                ActionButton(title: count == 1 ? "1 eintragen" : "\(count) eintragen", icon: "checkmark", filled: true) { c.commitPlan(items) }
                    .disabled(count == 0).opacity(count == 0 ? 0.4 : 1)
            }
            .padding(16)
        }
        .plate(strong: true)
        .padding(.horizontal, 16).padding(.bottom, 12)
        .onAppear { items = c.plan ?? [] }
        .onChange(of: c.plan) { _, new in if let new { items = new } }
        .transition(.opacity)
    }
    private func row(_ item: Binding<PlacedItem>) -> some View {
        let v = item.wrappedValue
        return HStack(alignment: .top, spacing: 12) {
            Button { withAnimation(.quick) { item.wrappedValue.include.toggle() } } label: {
                Image(systemName: v.include ? "checkmark.square.fill" : "square").font(.ui(20))
                    .foregroundStyle(v.include ? c.accent : Ink.muted).frame(width: 44, height: 44)
            }
            .accessibilityLabel(v.include ? "\(v.title) wird eingetragen" : "\(v.title) wird ausgelassen")
            VStack(alignment: .leading, spacing: 4) {
                TextField("Titel", text: item.title).font(.ui(17, .medium)).foregroundStyle(Ink.primary)
                DatePicker("Beginn", selection: Binding(get: { item.wrappedValue.start }, set: { new in
                    let length = item.wrappedValue.end.timeIntervalSince(item.wrappedValue.start)
                    item.wrappedValue.start = new; item.wrappedValue.end = new.addingTimeInterval(length)
                    item.wrappedValue.conflict = c.agenda.events.first { !$0.isAllDay && $0.start < new.addingTimeInterval(length) && $0.end > new }?.title
                }))
                .labelsHidden().environment(\.locale, .de)
                Text(detail(v)).font(.small).foregroundStyle(v.conflict == nil ? Ink.secondary : Color(hex: 0xFFB35C))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        .opacity(v.include ? 1 : 0.45)
        .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 64) }
    }
    private func detail(_ v: PlacedItem) -> String {
        if let x = v.conflict {
            switch x {
            case "Tagesende": return "Passt nicht mehr in diesen Tag"
            case "Vergangenes Datum": return "Liegt in der Vergangenheit"
            default: return "Überschneidet sich oder liegt knapp an: \(x)"
            }
        }
        if v.kind == .reminder { return "Erinnerung" }
        let min = Int(v.end.timeIntervalSince(v.start) / 60)
        return v.fixed ? "\(min) Minuten" : "\(min) Minuten, in eine Lücke gelegt"
    }
}
