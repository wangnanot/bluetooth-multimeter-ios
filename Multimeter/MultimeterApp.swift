import SwiftUI
import Combine

@main
struct MultimeterApp: App {
  @State private var meter: MeterStore
  @Environment(\.scenePhase) private var phase
  private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

  init() {
    let root = URL.applicationSupportDirectory.appendingPathComponent("Readings", isDirectory: true)
    _meter = State(initialValue: MeterStore(radio: BluetoothMeter(), archive: Archive(root: root)))
  }

  private var scheme: ColorScheme? {
    switch meter.theme {
    case "深色": return .dark
    case "浅色": return .light
    default: return nil
    }
  }

  var body: some Scene {
    WindowGroup {
      NavigationStack {
        MeasureView()
      }
      .environment(meter)
      .preferredColorScheme(scheme)
      .onReceive(clock) { date in
        if phase == .active { meter.tick(date) }
      }
      .onChange(of: phase) { _, newPhase in
        if newPhase == .active { meter.tick(Date()) }
        else { meter.checkpoint() }
      }
    }
  }
}
