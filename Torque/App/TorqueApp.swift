import SwiftUI

@main struct TorqueApp: App {
    @State private var conductor = Conductor.shared
    init() {
        CrashLog.shared.start(); NightShift.register(); Signals.shared.start()
        if SleepGuard.shared.wantsBand { Conductor.shared.band.wake() }
        Autopilot.shared.show = { Conductor.shared.open(.orders) }
    }
    var body: some Scene {
        WindowGroup { RootView().environment(conductor) }
            .backgroundTask(.appRefresh(Rounds.id)) { await Rounds.run() }
    }
}
