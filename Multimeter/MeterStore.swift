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

/// One archive and one set of display preferences for all sessions.
@Observable final class MeterLibrary {
  let archive: Archive
  let preferences: UserDefaults
  var history: [Measurement] = []
  var loadFailed = false
  var fahrenheit: Bool { didSet { preferences.set(fahrenheit, forKey: "fahrenheit") } }
  var interval: Double { didSet { preferences.set(interval, forKey: "interval") } }
  var theme: String { didSet { preferences.set(theme, forKey: "theme") } }

  init(archive: Archive, preferences: UserDefaults) {
    self.archive = archive
    self.preferences = preferences
    fahrenheit = preferences.bool(forKey: "fahrenheit")
    interval = max(0.5, preferences.double(forKey: "interval"))
    theme = preferences.string(forKey: "theme") ?? "自动"
    do { history = try archive.load() } catch { loadFailed = true }
  }

  func remove(_ log: Measurement) throws {
    try archive.delete(log)
    history.removeAll { $0.id == log.id }
  }
}

// One store per connection. The shared scanner never resets an active store.
@Observable final class MeterStore: Identifiable {
  let id = UUID()
  let slot: Int
  let library: MeterLibrary
  private let radio: Radio
  private var simulator = Simulator()
  private var demoName = "演示设备"
  private var alias = ""
  private var savesLaunchMode = false
  private(set) var peripheralID: UUID?
  @ObservationIgnored var linkChanged: ((MeterStore) -> Void)?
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
  var history: [Measurement] { library.history }
  private(set) var message = ""
  private(set) var warning = ""
  var fahrenheit: Bool { library.fahrenheit }
  var interval: Double { library.interval }

  init(radio: Radio, library: MeterLibrary, slot: Int) {
    self.radio = radio
    self.library = library
    self.slot = slot
    radio.event = { [weak self] event in self?.handle(event) }
  }

  // Standalone mode is also used by the BLE protocol/firmware round-trip tests.
  convenience init(radio: Radio, archive: Archive, preferences: UserDefaults = .standard) {
    self.init(radio: radio, library: MeterLibrary(archive: archive, preferences: preferences), slot: 0)
    savesLaunchMode = true
    if library.loadFailed { notify("无法读取历史记录") }
    if !preferences.bool(forKey: "leftDemo") { demo() }
  }

  private var aliasKey: String? { peripheralID.map { "meter.alias." + $0.uuidString } }
  func rename(_ name: String) {
    alias = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
    if let aliasKey { library.preferences.set(alias, forKey: aliasKey) }
  }

  var linkName: String {
    if !alias.isEmpty { return alias }
    guard let peripheralID else { return liveName }
    return "\(liveName) · \(peripheralID.uuidString.prefix(4))"
  }

  var deviceName: String {
    switch source {
    case .demo: return alias.isEmpty ? demoName : alias
    case .offline: return "连接设备"
    case .scanning: return "搜索中"
    case .connecting: return "连接中"
    case .live: return linkName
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
      lostLink("未收到有效读数，请重新连接")
    case .scanning where now > timeout:
      lostLink("搜索已结束，请靠近设备并重试")
    case .connecting where now > timeout:
      lostLink("连接超时，请检查万用表")
    default: break
    }
  }
  private func lostLink(_ reason: String) {
    disconnect(reason)
    linkChanged?(self)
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
    if savesLaunchMode { library.preferences.set(true, forKey: "leftDemo") }
    reset()
  }
  func demo(_ setting: Setting = Setting(), name: String? = nil, at now: Date = Date()) {
    disconnect()
    if peripheralID != nil { alias = "" }
    peripheralID = nil
    if let name { demoName = name }
    source = .demo
    if savesLaunchMode { library.preferences.set(false, forKey: "leftDemo") }
    simulator = Simulator()
    simulator.channel = slot
    simulator.setting = setting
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
    peripheralID = device.id
    alias = aliasKey.flatMap { library.preferences.string(forKey: $0) } ?? ""
    liveName = device.name
    source = .connecting
    timeout = Date().addingTimeInterval(12)
    radio.connect(device.id)
  }
  private func handle(_ event: RadioEvent) {
    switch event {
    case .found(let device) where source == .scanning:
      if !nearby.contains(where: { $0.id == device.id }) { nearby.append(device) }
    case .connected(let name, let supportsWrite) where source == .connecting:
      if liveName.isEmpty || liveName == "蓝牙万用表" { liveName = name }
      writable = supportsWrite
      lastPacket = Date()
      source = .live
      nearby = []
      linkChanged?(self)
    case .disconnected(let reason) where source != .demo && source != .offline:
      lostLink(reason)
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
    library.fahrenheit = useFahrenheit
  }
  func changeInterval(_ seconds: Double) {
    guard canChange() else { return }
    library.interval = seconds
  }
  func record(groupID: UUID? = nil) {
    if recording != nil {
      stop()
      return
    }
    guard canChange(), let raw = reading?.point else { return }
    recording = Measurement(
      mode: mode, source: deviceName, demonstration: source == .demo, scale: scale,
      reference: reference.map { scale.convert($0) },
      samples: [raw.displayed(scale, reference: reference)], groupID: groupID, peripheralID: peripheralID, channel: slot)
    if held { stop() } else { checkpoint() }
  }
  func checkpoint() {
    guard let log = recording else { return }
    do { try library.archive.put(log) } catch { notify("保存失败，请检查可用空间") }
  }
  private func stop() {
    guard let log = recording else { return }
    library.history.insert(log, at: 0)
    recording = nil
    do {
      try library.archive.put(log)
      notify("已保存至历史记录")
    } catch { notify("无法写入磁盘，请及时导出") }
  }
  func remove(_ log: Measurement) {
    do {
      try library.remove(log)
    } catch { notify("无法删除记录") }
  }
}
