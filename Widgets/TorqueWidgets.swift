import ActivityKit
import SwiftUI
import WidgetKit

@main struct TorqueWidgets: WidgetBundle { var body: some Widget { NextEventActivity() } }

private let amber = Color(red: 1, green: 0.72, blue: 0.37)

struct NextEventActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NextEvent.self) { context in
            let s = context.state
            HStack(spacing: 18) {
                Dial(start: s.start, end: s.end).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.system(size: 20, weight: .semibold).width(.expanded)).lineLimit(1)
                    Text(s.place.isEmpty ? "\(time(s.start)) bis \(time(s.end))" : "\(time(s.start)), \(s.place)").font(.subheadline).foregroundStyle(.white.opacity(0.66)).lineLimit(1)
                }
                Spacer(minLength: 4)
                Countdown(state: s).font(.system(size: 26, weight: .semibold).width(.expanded)).foregroundStyle(amber).frame(maxWidth: 104, alignment: .trailing)
            }
            .padding(18).foregroundStyle(.white).activityBackgroundTint(.black).activitySystemActionForegroundColor(amber)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Dial(start: s.start, end: s.end).frame(width: 52, height: 52).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { Countdown(state: s).font(.system(size: 24, weight: .semibold).width(.expanded)).foregroundStyle(amber).frame(maxWidth: 100, alignment: .trailing).frame(maxHeight: .infinity) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack { Text(s.title).font(.headline).lineLimit(1); Spacer(); Text(s.place.isEmpty ? time(s.start) : s.place).font(.subheadline).foregroundStyle(.white.opacity(0.66)).lineLimit(1) }.padding(.horizontal, 6)
                }
            } compactLeading: { Dial(start: s.start, end: s.end).frame(width: 22, height: 22) }
            compactTrailing: { Countdown(state: s).font(.system(size: 14, weight: .semibold)).foregroundStyle(amber).frame(maxWidth: 52) }
            minimal: { Dial(start: s.start, end: s.end).frame(width: 22, height: 22) }
            .keylineTint(amber)
        }
    }
}
private func time(_ d: Date) -> String { d.formatted(.dateTime.locale(Locale(identifier: "de_DE")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }

/// Zählt bis zum Beginn, danach bis zum Ende. Läuft ohne die App weiter.
private struct Countdown: View {
    var state: NextEvent.ContentState
    var body: some View {
        let now = Date(), goal = now < state.start ? state.start : max(state.end, now)
        Text(timerInterval: now...goal, countsDown: true).monospacedDigit().multilineTextAlignment(.trailing)
    }
}
/// Der Tagesring aus der App: 24 Stunden, der Termin leuchtet.
private struct Dial: View {
    var start: Date, end: Date
    var body: some View {
        let day = Calendar.current.startOfDay(for: start), a = start.timeIntervalSince(day) / 86_400, b = min(1, max(a + 0.03, end.timeIntervalSince(day) / 86_400))
        GeometryReader { g in
            let w = g.size.width * 0.13
            Circle().stroke(.white.opacity(0.24), lineWidth: w * 0.5).padding(w / 2)
            Circle().trim(from: a, to: b).stroke(amber, style: StrokeStyle(lineWidth: w, lineCap: .round)).rotationEffect(.degrees(-90)).padding(w / 2)
        }
    }
}
