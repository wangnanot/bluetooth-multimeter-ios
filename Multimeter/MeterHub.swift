import Foundation
import Observation

/// Owns the active sessions, plus at most one transient discovery/connection attempt.
/// Each radio has its own callback. Only the Core Bluetooth central is shared.
@Observable final class MeterHub {
  static let limit = 4
  let library: MeterLibrary
  let idle: MeterStore
  private let makeRadio: () -> Radio
  private(set) var meters: [MeterStore] = []
  private(set) var candidate: MeterStore?
  var devicesPresented = false
  var problem = ""

  init(archive: Archive, preferences: UserDefaults = .standard, makeRadio: @escaping () -> Radio) {
    let shared = MeterLibrary(archive: archive, preferences: preferences)
    library = shared
    idle = MeterStore(radio: makeRadio(), library: shared, slot: 0)
    self.makeRadio = makeRadio
    if !preferences.bool(forKey: "leftDemo") {
      showDemo(count: preferences.integer(forKey: "demoCount") == Self.limit ? Self.limit : 1)
    }
    if shared.loadFailed { problem = "无法读取历史记录" }
  }

  var demo: Bool { meters.first?.source == .demo }
  var recording: Bool { meters.contains { $0.recording != nil } }
  var locked: Bool { recording || meters.contains { $0.pending != nil } }
  var canScan: Bool { candidate == nil && (demo ? !recording : meters.count < Self.limit) }
  var canRecordAll: Bool {
    recording || (!meters.isEmpty && meters.allSatisfy { !$0.controlsLocked && !$0.held })
  }
  var available: [Nearby] {
    let active = Set(meters.compactMap(\.peripheralID))
    return candidate?.nearby.filter { !active.contains($0.id) } ?? []
  }

  func showDemo(count: Int) {
    guard count == 1 || count == Self.limit, !locked, demo || meters.isEmpty else { return }
    cancelSearch()
    for meter in meters { meter.disconnect() }
    let now = Date()
    let titles = ["输入电压", "输出电压", "输入电流", "输出电流"]
    meters = (0..<count).map { i in
      let meter = MeterStore(radio: makeRadio(), library: library, slot: i)
      meter.demo(Setting(mode: i < 2 ? .dcV : .dcA), name: count == 1 ? "演示设备" : titles[i], at: now)
      return meter
    }
    library.preferences.set(false, forKey: "leftDemo")
    library.preferences.set(count, forKey: "demoCount")
    problem = ""
  }

  func leaveDemo() {
    guard demo, !recording else { return }
    cancelSearch()
    for meter in meters { meter.disconnect() }
    meters = []
    library.preferences.set(true, forKey: "leftDemo")
    problem = ""
  }

  func scan() {
    guard canScan else { return }
    problem = ""
    let slot = demo ? 0 : (0..<Self.limit).first { index in !meters.contains { $0.slot == index } }
    guard let slot else { return }
    let next = MeterStore(radio: makeRadio(), library: library, slot: slot)
    candidate = next
    next.linkChanged = { [weak self] meter in self?.linkChanged(meter) }
    next.scan()
  }

  func connect(_ device: Nearby) {
    guard let next = candidate, next.source == .scanning,
      available.contains(where: { $0.id == device.id }),
      demo ? !recording : meters.count < Self.limit else { return }
    next.connect(device)
  }

  func cancelSearch() {
    let old = candidate
    candidate = nil
    old?.disconnect()
  }

  private func linkChanged(_ session: MeterStore) {
    if session === candidate {
      candidate = nil
      guard session.source == .live else {
        problem = session.warning
        return
      }
      // Keep the old view until subscription succeeds. Never mix real and simulated data.
      if demo { leaveDemo() }
      guard !demo, meters.count < Self.limit,
        !meters.contains(where: { $0.peripheralID == session.peripheralID }) else {
        session.disconnect()
        return
      }
      meters.append(session)
      library.preferences.set(true, forKey: "leftDemo")
      problem = ""
      devicesPresented = false
    } else if session.source == .offline, meters.contains(where: { $0 === session }) {
      meters.removeAll { $0 === session }
      problem = "\(session.linkName) · \(session.warning)"
    }
  }

  func disconnect(_ session: MeterStore) {
    guard !demo, meters.contains(where: { $0 === session }) else { return }
    meters.removeAll { $0 === session }
    session.disconnect()
    problem = ""
  }

  func toggleRecording() {
    if recording {
      for meter in meters where meter.recording != nil { meter.record() }
    } else if canRecordAll {
      let group = UUID()
      for meter in meters { meter.record(groupID: group) }
    }
  }

  func tick(_ now: Date) {
    candidate?.tick(now)
    // A timeout can remove a session during iteration.
    for meter in meters { meter.tick(now) }
  }

  func checkpoint() { for meter in meters { meter.checkpoint() } }
}
