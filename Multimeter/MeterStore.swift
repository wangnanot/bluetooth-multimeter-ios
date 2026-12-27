import Foundation
import Observation

struct Nearby: Identifiable {
  let id: UUID
  let name: String
  let rssi: Int
}

enum RadioEvent {
  case found(Nearby)
  case connected(String, writable: Bool)
  case disconnected(String)
  case bytes(Data)
  case writeFailed
}

protocol Radio: AnyObject {
  var event: ((RadioEvent) -> Void)? { get set }
  func scan()
  func connect(_ id: UUID)
  func disconnect()
  func set(_ data: Data)
}

enum Source: Equatable { case demo, offline, scanning, connecting, live }

// All callbacks arrive on the main queue. Only an actual reading changes the displayed mode.
@Observable final class MeterStore {
  private let radio: Radio
  private let archive: Archive
  private let preferences: UserDefaults
  private var simulator = Simulator()
  private var latest: Reading?
  private var lastPacket = Date.distantPast
  private var timeout = Date.distantPast
  private var messageUntil = Date.distantPast
  private var pendingSince = Date.distantPast
  private var writable = false
  private var liveName = ""
  private(set) var source = Source.offline
  private(set) var nearby: [Nearby] = []
  private(set) var reading: Reading?
  private(set) var samples: [Sample] = []
  private(set) var pending: Setting?
  private(set) var held = false
  private(set) var reference: Double?
  private(set) var recording: Measurement?
  private(set) var history: [Measurement] = []
  private(set) var message = ""
  private(set) var warning = ""
  private(set) var fahrenheit: Bool
  private(set) var interval: Double
  var theme: String { didSet { preferences.set(theme, forKey: "theme") } }

  init(radio: Radio, archive: Archive, preferences: UserDefaults = .standard) {
    self.radio = radio
    self.archive = archive
    self.preferences = preferences
    fahrenheit = preferences.bool(forKey: "fahrenheit")
    interval = max(0.5, preferences.double(forKey: "interval"))
    theme = preferences.string(forKey: "theme") ?? "自动"
    radio.event = { [weak self] event in self?.handle(event) }
    do { history = try archive.load() } catch { notify("无法读取历史记录") }
    if !preferences.bool(forKey: "leftDemo") { demo() }
  }

  var deviceName: String {
    switch source {
    case .demo: return "演示设备"
    case .offline: return "连接设备"
    case .scanning: return "搜索中"
    case .connecting: return "连接中"
    case .live: return liveName
    }
  }
  var mode: Mode { reading?.setting.mode ?? .dcV }
  var scale: Scale { (reading?.scale ?? Mode.dcV.scales[2]).display(fahrenheit: fahrenheit) }
  // Keep the graph and its statistics anchored to the last displayed sample, even in HOLD.
  func window(seconds: Int) -> [Sample] {
    guard let end = samples.last?.time else { return [] }
    let start = end.addingTimeInterval(-Double(seconds))
    let unit = scale
    return samples.filter { $0.time >= start && $0.time <= end }
      .map { $0.displayed(unit, reference: reference) }
  }
  var value: Double? { reading?.point.value.map { scale.convert($0, reference: reference) } }
  var isReadOnly: Bool { source == .live && !writable }
  var controlsLocked: Bool { reading == nil || recording != nil || pending != nil }
  var canConfigure: Bool { !controlsLocked && !isReadOnly }
  var referenceText: String? {
    reference.map { "基准 " + scale.format(scale.convert($0)) + " " + scale.unit }
  }
  var status: String {
    guard let reading else {
      switch source {
      case .live: return "等待读数"
      case .scanning, .connecting: return deviceName
      default: return "未连接"
      }
    }
    var parts: [String] = []
    if source == .demo { parts.append("演示数据") }
    if pending != nil { parts.append("正在切换") }
    if held { parts.append("已保持") }
    if recording != nil { parts.append("记录中") }
    if reference != nil { parts.append("相对值") }
    if let raw = reading.point.value {
      // Continuity uses the measured resistance, never the difference from the reference.
      if mode == .continuity { parts.append(raw < 30 ? "导通" : "未导通") }
    } else {
      parts.append(mode == .continuity ? "开路" : "超出量程")
    }
    return parts.joined(separator: " · ")
  }
  func notify(_ text: String) {
    message = text
    messageUntil = Date().addingTimeInterval(2.6)
  }
  func tick(_ now: Date) {
    if now > messageUntil && !message.isEmpty { message = "" }
    if pending != nil && now.timeIntervalSince(pendingSince) > 3 {
      pending = nil
      notify("未确认切换，仍显示设备实际档位")
    }
    switch source {
    case .demo: receive(simulator.next(now))
    case .live where now.timeIntervalSince(lastPacket) > 4:
      disconnect("未收到有效读数，请重新连接")
    case .scanning where now > timeout:
      disconnect("搜索已结束，请靠近设备并重试")
    case .connecting where now > timeout:
      disconnect("连接超时，请检查万用表")
    default: break
    }
  }
  private func reset() {
    if recording != nil { stop() }
    reading = nil
    latest = nil
    samples = []
    reference = nil
    held = false
    pending = nil
  }
  func disconnect(_ reason: String = "") {
    source = .offline
    radio.disconnect()
    nearby = []
    writable = false
    warning = reason
    preferences.set(true, forKey: "leftDemo")
    reset()
  }
  func demo(_ setting: Setting = Setting()) {
    disconnect()
    source = .demo
    preferences.set(false, forKey: "leftDemo")
    simulator = Simulator()
    simulator.setting = setting
    let now = Date()
    for i in (0...120).reversed() {
      receive(simulator.next(now.addingTimeInterval(-Double(i) * 0.5)))
    }
  }
  func scan() {
    disconnect()
    source = .scanning
    timeout = Date().addingTimeInterval(30)
    radio.scan()
  }
  func connect(_ device: Nearby) {
    guard source == .scanning else { return }
    source = .connecting
    timeout = Date().addingTimeInterval(12)
    radio.connect(device.id)
  }
  private func handle(_ event: RadioEvent) {
    switch event {
    case .found(let device) where source == .scanning:
      if !nearby.contains(where: { $0.id == device.id }) { nearby.append(device) }
    case .connected(let name, let supportsWrite) where source == .connecting:
      liveName = name
      writable = supportsWrite
      lastPacket = Date()
      source = .live
      nearby = []
    case .disconnected(let reason) where source != .demo && source != .offline:
      disconnect(reason)
    case .bytes(let data) where source == .live:
      if let sample = MeterProtocol.decode(data) { receive(sample) }
    case .writeFailed where pending != nil:
      pending = nil
      notify("设备拒绝设置，请在表上切换")
    default: break
    }
  }
  private func receive(_ packet: Reading) {
    lastPacket = packet.point.time
    if let previous = reading, previous.setting != packet.setting { reset() }
    latest = packet
    if pending == packet.setting { pending = nil }
    guard !held else { return }
    reading = packet
    samples.append(packet.point)
    let now = packet.point.time
    while let first = samples.first, now.timeIntervalSince(first.time) > 300 {
      samples.removeFirst()
    }
    if let last = recording?.samples.last, let unit = recording?.scale,
      now.timeIntervalSince(last.time) >= interval - 0.025
    {
      recording?.scale = unit.preservingResolution(of: scale)
      recording?.samples.append(packet.point.displayed(unit, reference: reference))
      let count = recording?.samples.count ?? 0
      if count >= 7200 { stop() } else if count % 20 == 0 { checkpoint() }
    }
  }
  func canChange() -> Bool {
    if recording != nil {
      notify("请先停止记录")
      return false
    }
    if pending != nil {
      notify("正在等待设备确认")
      return false
    }
    return true
  }
  func request(_ target: Setting) {
    guard canChange(), let old = reading, old.setting != target,
      let data = MeterProtocol.encode(target)
    else { return }
    if source == .demo {
      demo(target)
      return
    }
    guard source == .live, writable else {
      notify("请在万用表上切换档位")
      return
    }
    if held { hold() }
    pending = target
    pendingSince = Date()
    radio.set(data)
  }
  func hold() {
    guard canChange(), reading != nil else { return }
    held.toggle()
    if !held, let latest, latest.point.time != reading?.point.time { receive(latest) }
  }
  func relative() {
    guard canChange(), let sample = reading?.point else { return }
    if reference == nil && sample.value == nil {
      notify("超出量程，无法设置基准")
      return
    }
    reference = reference == nil ? sample.value : nil
    samples = [sample]
  }
  func changeTemperature(_ useFahrenheit: Bool) {
    guard canChange() else { return }
    fahrenheit = useFahrenheit
    preferences.set(useFahrenheit, forKey: "fahrenheit")
  }
  func changeInterval(_ seconds: Double) {
    guard canChange() else { return }
    interval = seconds
    preferences.set(seconds, forKey: "interval")
  }
  func record() {
    if recording != nil {
      stop()
      return
    }
    guard canChange(), let raw = reading?.point else { return }
    recording = Measurement(
      mode: mode, source: deviceName, demonstration: source == .demo, scale: scale,
      reference: reference.map { scale.convert($0) },
      samples: [raw.displayed(scale, reference: reference)])
    if held { stop() } else { checkpoint() }
  }
  func checkpoint() {
    guard let log = recording else { return }
    do { try archive.put(log) } catch { notify("保存失败，请检查可用空间") }
  }
  private func stop() {
    guard let log = recording else { return }
    history.insert(log, at: 0)
    recording = nil
    do {
      try archive.put(log)
      notify("已保存至历史记录")
    } catch { notify("无法写入磁盘，请及时导出") }
  }
  func remove(_ log: Measurement) {
    do {
      try archive.delete(log)
      history.removeAll { $0.id == log.id }
    } catch { notify("无法删除记录") }
  }
}
