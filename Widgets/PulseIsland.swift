import ActivityKit
import SwiftUI
import WidgetKit

/// Puls und Zone während eines Trainings.
struct PulseIsland: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PulseActivity.self) { context in
            let s = context.state
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(beats(s)).font(.wide(44)).monospacedDigit().contentTransition(.numericText())
                    Text(s.zoneName).font(.wide(18)).foregroundStyle(Tone.amber)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) { Clock(start: context.attributes.start).font(.wide(20)); Text(context.attributes.sport).font(.subheadline).foregroundStyle(Tone.quiet) }.frame(maxWidth: 110, alignment: .trailing)
                }
                Zones(zone: s.zone).frame(height: 8)
            }.padding(18).foregroundStyle(Tone.paper).activityBackgroundTint(.black).activitySystemActionForegroundColor(Tone.amber)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(beats(s)).font(.wide(36)).monospacedDigit().padding(.leading, 6) }
                DynamicIslandExpandedRegion(.trailing) { Clock(start: context.attributes.start).font(.wide(20)).frame(maxWidth: 100, alignment: .trailing).frame(maxHeight: .infinity).padding(.trailing, 6) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) { HStack { Text(s.zoneName).foregroundStyle(Tone.amber); Spacer(); Text(context.attributes.sport).foregroundStyle(Tone.quiet) }.font(.subheadline); Zones(zone: s.zone).frame(height: 7) }.padding(.horizontal, 6)
                }
            } compactLeading: { Text(beats(s)).font(.ui(16)).monospacedDigit().foregroundStyle(Tone.amber).padding(.leading, 4) }
            compactTrailing: { Zones(zone: s.zone).frame(width: 34, height: 8) }
            minimal: { Text(beats(s)).font(.ui(13)).monospacedDigit().foregroundStyle(Tone.amber) }
            .keylineTint(Tone.amber)
        }
    }
    private func beats(_ s: PulseActivity.ContentState) -> String { s.bpm > 0 ? "\(s.bpm)" : "–" }
}
private struct Clock: View {
    var start: Date
    var body: some View { Text(timerInterval: start...start.addingTimeInterval(28_800), countsDown: false).monospacedDigit().multilineTextAlignment(.trailing) }
}
private struct Zones: View {
    var zone: Int
    var body: some View { HStack(spacing: 2) { ForEach(1..<6, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(i <= zone ? Tone.amber.opacity(0.4 + 0.12 * Double(i)) : Tone.faint) } }.accessibilityLabel("Zone \(zone) von 5") }
}
