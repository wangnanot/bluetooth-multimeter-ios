import SwiftUI
import Combine
import UIKit

@main
struct MultimeterApp: App {
  @State private var hub: MeterHub
  @Environment(\.scenePhase) private var phase
  private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

  init() {
    let root = URL.applicationSupportDirectory.appendingPathComponent("Readings", isDirectory: true)
    let central = BluetoothMeter()
    _hub = State(initialValue: MeterHub(archive: Archive(root: root), makeRadio: central.makeRadio))
  }

  private var scheme: ColorScheme? {
    switch hub.library.theme {
    case "深色": return .dark
    case "浅色": return .light
    default: return nil
    }
  }

  var body: some Scene {
    WindowGroup {
      MeterRoot()
        .environment(hub)
        .preferredColorScheme(scheme)
        .onReceive(clock) { date in
          if phase == .active { hub.tick(date) }
        }
        .onChange(of: phase) { _, newPhase in
          if newPhase == .active { hub.tick(Date()) }
          else { hub.checkpoint() }
        }
    }
  }
}

private struct MeterRoot: View {
  @Environment(MeterHub.self) private var hub
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var phase
  @AppStorage("meter.keepAwake") private var keepAwake = false
  @State private var path: [UUID] = []
  @State private var monitoring = false

  var body: some View {
    @Bindable var model = hub
    let ids = hub.meters.map(\.id)
    let stayAwake = keepAwake && phase == .active && hub.meters.contains { $0.reading != nil }
    NavigationStack(path: $path) {
      Group {
        if ids.count > 1 {
          Overview(monitoring: $monitoring)
        } else {
          let single = hub.meters.first ?? hub.idle
          MeasureView().environment(single).id(single.id)
        }
      }
      .navigationDestination(for: UUID.self) { id in
        if let session = hub.meters.first(where: { $0.id == id }) {
          MeasureView(detail: true).environment(session).id(id)
        }
      }
    }
    .sheet(isPresented: $model.devicesPresented, onDismiss: hub.cancelSearch) {
      DeviceView()
        .presentationDetents(typeSize.isAccessibilitySize || hub.meters.count > 1 ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }
    .fullScreenCover(isPresented: $monitoring) {
      MonitorView { id in
        monitoring = false
        if ids.count > 1 && ids.contains(id) { path = [id] }
      }
    }
    .onChange(of: ids) { _, active in
      if active.count < 2 { monitoring = false }
      if active.count < 2 || path.contains(where: { !active.contains($0) }) { path.removeAll() }
    }
    .onChange(of: stayAwake, initial: true) { _, awake in
      UIApplication.shared.isIdleTimerDisabled = awake
    }
    .alert("连接提示", isPresented: Binding(
      get: { !model.problem.isEmpty && !model.devicesPresented && !monitoring },
      set: { if !$0 { model.problem = "" } }
    )) {
      Button("好", role: .cancel) {}
    } message: { Text(model.problem) }
  }
}
