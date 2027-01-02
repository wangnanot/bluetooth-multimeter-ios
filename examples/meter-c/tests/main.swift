// Linux/macOS integration test. The phone side is the app's actual source.
// Only Radio is replaced, so no Bluetooth controller is needed.
import CMeter
import Foundation

final class Loopback: Radio {
  var event: ((RadioEvent) -> Void)?
  var device = meter_sim()
  var writes = 0
  var writable = true

  init() { meter_init(&device, false) }
  func scan() {}
  func connect(_ id: UUID) {
    event?(.connected("MeterSim", writable: writable))
    meter_subscribe(&device, true)
    notify()
  }
  func disconnect() { meter_subscribe(&device, false) }
  func set(_ data: Data) {
    precondition(writable)
    let result = data.withUnsafeBytes {
      meter_write(&device, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
    }
    precondition(result == 0)
    writes += 1
    // Like GATT, the successful write itself does not change the phone display.
  }
  func notify() {
    var frame = [UInt8](repeating: 0, count: Int(METER_FRAME_SIZE))
    precondition(meter_next(&device, &frame))
    event?(.bytes(Data(frame)))
  }
}

precondition(METER_SERVICE_UUID == MeterProtocol.service)
precondition(METER_NOTIFY_UUID == MeterProtocol.notify)
precondition(METER_WRITE_UUID == MeterProtocol.control)
let radio = Loopback()
let id = UUID()
let root = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
let prefs = UserDefaults(suiteName: id.uuidString)!
defer {
  try? FileManager.default.removeItem(at: root)
  prefs.removePersistentDomain(forName: id.uuidString)
}
prefs.set(true, forKey: "leftDemo")
let store = MeterStore(radio: radio, archive: Archive(root: root), preferences: prefs)
let device = Nearby(id: id, name: "MeterSim", rssi: -60)
store.scan()
store.connect(device)
precondition(store.source == .live && store.canConfigure)
precondition(store.value == 12.5 && store.scale.name == "20 V")
precondition(store.reading?.battery == 86 && store.reading?.index == 2)
let expected: [Double] = [12.5, 1, 0.15, 0.01, 1000, 12, 1e-5, 0.65, 1000, 25.5]
for mode in Mode.allCases {
  let base = expected[Int(mode.rawValue) - 1]
  precondition(Int(meter_ranges(mode.rawValue)) == mode.scales.count)
  let selections = mode.scales.indices.map { Optional($0) } + [nil]
  for manual in selections {
    let target = Setting(mode: mode, manual: manual)
    let previous = store.reading!.setting
    store.request(target)
    precondition(store.pending == target && store.reading?.setting == previous)
    radio.notify()
    let reading = store.reading!
    precondition(store.pending == nil && reading.setting == target)
    let index = manual ?? mode.scales.firstIndex { base <= $0.full }!
    precondition(reading.index == index && reading.battery == 86)
    if base > reading.scale.full {
      precondition(reading.point.value == nil && store.value == nil)
    } else {
      precondition(reading.point.value == Double(Float(base)))
    }
    // Include waveform changes and open circuit frames, with every scale.
    for _ in 1..<48 {
      let n = store.samples.count
      radio.notify()
      precondition(store.samples.count == n + 1 && store.reading?.setting == target)
    }
  }
}
precondition(radio.writes == 48)
print("PASS  app -> C -> app, \(radio.writes) settings, \(radio.writes * 48) notifications")
store.request(Setting(mode: .continuity))
radio.notify()
precondition(store.status == "导通")
for _ in 0..<8 { radio.notify() }
precondition(store.status == "未导通")
for _ in 0..<8 { radio.notify() }
precondition(store.status == "开路")
store.tick(Date().addingTimeInterval(5))
precondition(store.source == .offline && !radio.device.subscribed && store.reading == nil)
radio.writable = false
store.scan()
store.connect(device)
precondition(store.isReadOnly && !store.canConfigure)
store.request(Setting(mode: .dcV))
precondition(store.pending == nil && store.mode == .continuity)
print("PASS  continuity, timeout, reconnect and read-only mode")

// Same advertised name and service, four independent peripheral identities.
// Deliver notifications out of order while multiple writes are pending.
var ports: [Loopback] = []
let hub = MeterHub(archive: Archive(root: root), preferences: prefs) {
  let port = Loopback()
  ports.append(port)
  return port
}
let meters = (0..<5).map { _ in Nearby(id: UUID(), name: "MeterSim", rssi: -60) }
var peers: [Loopback] = []
for device in meters.prefix(4) {
  hub.scan()
  let peer = ports.last!
  peer.event?(.found(device))
  hub.connect(device)
  precondition(peer.device.subscribed)
  peers.append(peer)
}
let active = hub.meters
let count = ports.count
hub.scan()
hub.connect(meters[4])
precondition(active.count == 4 && ports.count == count)
let targets = [Setting(mode: .dcV, manual: 1), Setting(mode: .dcA, manual: 2),
               Setting(mode: .resistance), Setting(mode: .temperature)]
for index in active.indices { active[index].request(targets[index]) }
precondition(peers.allSatisfy { $0.writes == 1 })
for index in [2, 0, 3, 1] {
  let before = active.filter { $0.pending != nil }.count
  peers[index].notify()
  precondition(active[index].reading?.setting == targets[index])
  precondition(active.filter { $0.pending != nil }.count == before - 1)
}
precondition(active[0].value == nil && active[0].status.contains("超出量程"))
precondition(active[1].scale.format(active[1].value!) == "150.00")
precondition(active[2].value == 1 && active[3].value == 25.5)
hub.toggleRecording()
for round in 0..<120 {
  for i in 0..<4 {
    let index = (round + i) % 4
    peers[index].notify()
    precondition(active[index].reading?.setting == targets[index])
  }
}
peers[1].event?(.disconnected("模拟掉线"))
precondition(!peers[1].device.subscribed && hub.meters.count == 3)
precondition(hub.meters.allSatisfy { $0.recording != nil })
for i in [3, 2, 0] { peers[i].notify() }
hub.toggleRecording()
let saved = try hub.library.archive.load()
precondition(saved.count == 4 && Set(saved.compactMap(\.peripheralID)).count == 4)
precondition(Set(saved.compactMap(\.groupID)).count == 1)
print("PASS  4 C meters, 480 interleaved notifications, targeted writes and isolated disconnect")
