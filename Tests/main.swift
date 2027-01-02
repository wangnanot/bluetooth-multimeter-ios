import Foundation

final class TestRadio: Radio {
  var event: ((RadioEvent) -> Void)?
  var calls: [Data] = []
  var selected: UUID?
  func scan() {}
  func connect(_ id: UUID) { selected = id }
  func disconnect() { selected = nil }
  func set(_ data: Data) { calls.append(data) }
  func send(_ bytes: [UInt8]) { event?(.bytes(Data(bytes))) }
}

var checks = 0
func check(_ ok: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
  guard ok() else { fatalError("FAIL at \(line): \(name)") }
  checks += 1
}
let sample: [UInt8] = [1, 1, 2, 1, 0, 0, 72, 65, 86]
let decoded = MeterProtocol.decode(Data(sample))!
check(decoded.point.value == 12.5 && decoded.battery == 86, "LE float32")
check(decoded.setting == Setting() && decoded.scale.name == "20 V", "automatic")
check(MeterProtocol.encode(Setting(mode: .acV, manual: 3)) == Data([1, 2, 3]), "write range")
check(MeterProtocol.encode(Setting(mode: .dcA, manual: 4)) == nil, "no invalid range")
let openCircuit = MeterProtocol.decode(Data([1, 6, 0, 3, 0, 0, 0, 0, 255]))!
check(openCircuit.point.value == nil && openCircuit.battery == nil, "overload")
check(MeterProtocol.decode(Data(sample[1...])) == nil, "short")
for (index, value) in [(0, 2), (1, 11), (2, 99), (3, 4), (7, 66), (8, 101)] {
  var bad = sample
  bad[index] = UInt8(value)
  check(MeterProtocol.decode(Data(bad)) == nil, "invalid field \(index)")
}
for mode in Mode.allCases {
  check(mode.function.mode(ac: mode.ac) == mode, "mode mapping")
  var simulator = Simulator()
  simulator.setting = Setting(mode: mode)
  let reading = simulator.next(Date())
  check(reading.point.value != nil, "auto range")
  for (index, r) in mode.scales.enumerated() {
    let request = Setting(mode: mode, manual: index)
    let bytes = MeterProtocol.encode(request)!
    check(bytes == Data([1, mode.rawValue, UInt8(index)]), "command")
    var data = Data([1, mode.rawValue, UInt8(index), 0])
    var raw = Float(r.full * 0.72).bitPattern.littleEndian
    withUnsafeBytes(of: &raw) { data.append(contentsOf: $0) }
    data.append(75)
    let packet = MeterProtocol.decode(data)!
    check(packet.scale == r && packet.setting == request, "reported setting")
    check(abs(packet.point.value! / r.full - 0.72) < 0.0001, "base unit")
  }
}
let f = Mode.temperature.scales[0].display(fahrenheit: true)
check(
  f.convert(0) == 32 && f.convert(100) == 212 && f.convert(25, reference: 20) == 9,
  "temperature difference")
check(Statistics([openCircuit.point]) == nil, "skip OL")
let key = "MeterTests." + UUID().uuidString
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(key)
let archive = Archive(root: folder)
let defaults = UserDefaults(suiteName: key)!
defer {
  defaults.removePersistentDomain(forName: key)
  try? FileManager.default.removeItem(at: folder)
}
let radio = TestRadio()
let model = MeterStore(radio: radio, archive: archive, preferences: defaults)
check(model.source == .demo && model.samples.count == 121, "initial history")
check(model.canConfigure && model.status == "演示数据", "demo is distinct from a connected device")
check(model.window(seconds: 20).count == 41, "include both endpoints in 20 s window")
check(model.window(seconds: 60).count == 121, "one minute of initial data")
model.hold()
let held = model.value
let heldWindow = model.window(seconds: 20)
model.tick(Date())
check(held == model.value && model.held, "hold")
check(
  model.window(seconds: 20).first?.time == heldWindow.first?.time, "held statistics stay anchored")
check(model.status == "演示数据 · 已保持", "keep source while holding")
model.record()
check(model.history.count == 1 && model.recording == nil, "snapshot")
model.hold()
model.relative()
check(model.value == 0 && model.samples.count == 1, "relative")
model.request(.init(mode: .dcV, manual: 0))
check(model.value == nil && model.reference == nil, "out of range")
model.hold()
check(model.status == "演示数据 · 已保持 · 超出量程", "overload is not hidden by hold")
model.demo()
model.changeInterval(1)
model.record()
check(
  !model.canConfigure && model.controlsLocked && model.status.contains("记录中"), "recording locks")
let t = Date()
for step in 1...6 { model.tick(t.addingTimeInterval(Double(step) * 0.5)) }
check(model.recording?.samples.count == 4, "log interval")
model.request(.init(mode: .acV))
check(model.mode == .dcV, "no change during logging")
model.record()
let saved = try archive.load()
check(
  saved.count == 2 && saved.contains { $0.samples.count == 4 && $0.csv().contains("演示,直流电压") },
  "CSV and persistence")
model.remove(saved[0])
let remaining = try archive.load()
check(remaining.count == 1, "delete")
model.scan()
check(model.reading == nil && model.source == .scanning, "no stale demo")
check(model.window(seconds: 300).isEmpty && !model.canConfigure, "clear history on device change")
let nearby = Nearby(id: UUID(), name: "Lab", rssi: -56)
radio.event?(.found(nearby))
model.connect(nearby)
check(radio.selected == nearby.id, "pair")
radio.event?(.connected("Lab", writable: true))
check(radio.calls.isEmpty, "no initial write")
check(
  !model.canConfigure && model.status == "等待读数", "wait for first reading before enabling controls")
radio.send(sample)
check(model.value == 12.5 && model.source == .live, "real packet")
model.relative()
model.hold()
radio.send([1, 1, 2, 1, 0, 0, 92, 65, 85])
check(model.status == "已保持 · 相对值" && model.referenceText == "基准 12.500 V", "frozen reference")
check(model.value == 0 && model.window(seconds: 20).count == 1, "hold delta zero")
model.hold()
check(model.value == 1.25 && model.window(seconds: 20).last?.value == 1.25, "resume delta")
model.relative()
radio.send(sample)
model.hold()
radio.send([1, 1, 2, 1, 0, 0, 72, 193, 85])
check(model.value == 12.5, "held sample remains visible")
model.hold()
check(model.value == -12.5, "latest valid sample replaces held value on release")
let voltage = Mode.dcV.scales[2]
let improved = voltage.preservingResolution(of: Mode.dcV.scales[0])
check(improved.format(0.00012) == "0.00012", "120 microvolts preserved in volts")
let resistance = Mode.resistance.scales[5].preservingResolution(of: Mode.resistance.scales[0])
check(resistance.format(resistance.convert(0.02)) == "0.00000002", "ohms preserved in megohms")
model.request(.init(mode: .dcA))
check(radio.calls.last == Data([1, 3, 255]) && model.mode == .dcV, "pending command")
check(!model.canConfigure && model.controlsLocked, "pending configuration locks controls")
radio.send([1, 3, 3, 1, 0, 0, 160, 63, 100])
check(model.mode == .dcA && model.pending == nil && model.value == 1.25, "confirmed")
model.request(.init(mode: .dcV))
radio.event?(.writeFailed)
check(model.pending == nil && model.mode == .dcA, "rejected")
model.request(.init(mode: .dcV))
model.tick(Date().addingTimeInterval(3.2))
check(model.pending == nil && model.mode == .dcA, "timeout")
model.record()
radio.event?(.disconnected("测试断连"))
check(
  model.reading == nil && model.recording == nil && model.history.first?.demonstration == false,
  "disconnect saves")
model.scan()
model.connect(nearby)
radio.event?(.connected("Lab", writable: false))
radio.send(sample)
check(
  model.isReadOnly && !model.canConfigure && !model.controlsLocked, "read-only allows local actions"
)
let writes = radio.calls.count
model.request(.init(mode: .acV))
check(radio.calls.count == writes, "read only")
radio.send([1, 6, 0, 1, 0, 0, 72, 66, 80])
model.relative()
check(model.value == 0 && model.status == "相对值 · 未导通", "continuity depends on raw resistance")
radio.send([1, 6, 0, 3, 0, 0, 0, 0, 80])
check(model.status == "相对值 · 开路", "open circuit and relative mode coexist")
model.hold()
model.tick(Date().addingTimeInterval(4.5))
check(
  model.source == .offline && model.reading == nil && !model.held,
  "stale display cleared even in HOLD")
let again = MeterStore(radio: TestRadio(), archive: archive, preferences: defaults)
check(again.source == .offline, "no automatic fallback to demo")

// The chart must preserve the time axis, open circuits and short spikes.
let origin = Date(timeIntervalSince1970: 123456.5)
let plotSamples: [Sample] = [1.0, 2.0, nil, -3.0, nil, 0, 1].enumerated().map {
  Sample(time: origin.addingTimeInterval(Double($0.offset)), value: $0.element)
}
let broken = Trace(plotSamples, digits: 3, seconds: 60)
check(broken.points.map(\.id) == [0, 1, 3, 5, 6], "overload is never plotted at zero")
check(broken.points.map(\.segment) == [0, 0, 1, 2, 2], "no connection across overloads")
check(broken.points.filter(\.isolated).map(\.id) == [3], "one-point segment remains visible")
check(broken.limits.upperBound == plotSamples.last!.time, "held time base")
check(broken.limits.upperBound.timeIntervalSince(broken.limits.lowerBound) == 60, "window duration")
let longSamples = (0..<7200).map { i in
  Sample(time: origin.addingTimeInterval(Double(i)), value: i == 100 ? 12.0 : i == 104 ? -9.0 : 1.0)
}
let trace = Trace(longSamples, digits: 3)
check(trace.points.count < 400, "limit work for long logs")
check(trace.points.contains { $0.value == 12 } && trace.points.contains { $0.value == -9 }, "retain extrema")
check(trace.points.first?.id == 0 && trace.points.last?.id == 7199, "preserve trace ends")
check(trace.points.map(\.id) == trace.points.map(\.id).sorted(), "chronological decimation")
let constant = Trace([Sample(time: origin, value: 0.00123)], digits: 5)
check(constant.bounds.contains(0.00123) && constant.step > 0, "constant signal domain")
check(constant.axisLabel(-1e-12).first != "-", "no negative zero")
check(constant.limits.upperBound > constant.limits.lowerBound, "instant snapshot has valid bounds")
let opened = Trace([Sample(time: origin, value: nil)], digits: 3)
check(opened.statistics == nil && opened.points.isEmpty, "no invented samples for OL")
// Multi-meter tests exercise the actual coordinator and stores with isolated radio callbacks.
let multiFolder = folder.appendingPathComponent("Multi")
let multiArchive = Archive(root: multiFolder)
let multiKey = key + ".multi"
let multiDefaults = UserDefaults(suiteName: multiKey)!
defer { multiDefaults.removePersistentDomain(forName: multiKey) }
var ports: [TestRadio] = []
func newRadio() -> Radio {
  let port = TestRadio()
  ports.append(port)
  return port
}
let hub = MeterHub(archive: multiArchive, preferences: multiDefaults, makeRadio: newRadio)
check(hub.demo && hub.meters.count == 1 && hub.meters[0].mode == .dcV, "single demo preserved")
hub.showDemo(count: 4)
check(hub.meters.count == 4 && Set(hub.meters.map(\.id)).count == 4, "four unique demos")
check(hub.meters.map(\.mode) == [.dcV, .dcV, .dcA, .dcA], "input and output signals")
check(hub.meters.allSatisfy { $0.samples.count == 121 && $0.source == .demo }, "four live histories")
check(Set(hub.meters.compactMap(\.value)).count == 4, "independent demo generators")
let four = hub.meters
let at = Date()
four[0].hold()
four[1].relative()
four[2].request(Setting(mode: .resistance))
check(four[0].held && four[1].reference != nil && four[2].mode == .resistance && four[3].mode == .dcA, "per-meter controls")
check(!hub.canRecordAll, "held meter not converted to snapshot by group record")
hub.tick(at.addingTimeInterval(0.6))
check(four[0].samples.count == 121 && four[3].samples.count == 122, "holding one does not pause others")
four[0].hold()
four[0].rename("输入,\"12 V\"")
hub.toggleRecording()
let batch = four[0].recording?.groupID
check(batch != nil && four.allSatisfy { $0.recording?.groupID == batch }, "one recording group")
hub.tick(at.addingTimeInterval(1.3))
hub.checkpoint()
let drafts = try multiArchive.load()
check(drafts.count == 4 && drafts.allSatisfy { $0.demonstration }, "checkpoint four separate logs")
hub.showDemo(count: 1)
hub.scan()
check(hub.meters.count == 4 && hub.candidate == nil, "never replace a recording demo")
hub.toggleRecording()
check(hub.library.history.count == 4 && !hub.recording, "four logs in shared archive")
let csv = Measurement.csv(hub.library.history)
check(csv.contains("\"输入,\"\"12 V\"\"\"") && csv.contains("输出电流") && csv.contains("设备名称"), "quoted, labeled CSV")
check(csv.components(separatedBy: "\r\n").count == 1 + drafts.flatMap(\.samples).count, "all grouped samples exported")
var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(drafts[0])) as! [String: Any]
for field in ["groupID", "peripheralID", "channel"] { legacy.removeValue(forKey: field) }
let oldLog = try JSONDecoder().decode(Measurement.self, from: JSONSerialization.data(withJSONObject: legacy))
check(oldLog.id == drafts[0].id && oldLog.groupID == nil, "legacy 0.2 logs load")
let restored = MeterHub(archive: multiArchive, preferences: multiDefaults, makeRadio: newRadio)
check(restored.demo && restored.meters.count == 4, "remember four-demo preference")
hub.scan()
ports.last!.event?(.disconnected("蓝牙不可用"))
check(hub.candidate == nil && hub.meters.map(\.id) == four.map(\.id), "failed scan leaves demo running")
hub.scan()
hub.cancelSearch()
check(hub.meters.count == 4 && hub.problem.isEmpty, "cancel a search without side effects")
let devices = (0..<5).map { i in
  Nearby(id: UUID(uuidString: "000\(i)0000-0000-0000-0000-000000000000")!, name: "Same name", rssi: -55)
}
var channels: [TestRadio] = []
func connectMeter(_ i: Int) {
  hub.scan()
  let channel = ports.last!
  for d in devices { channel.event?(.found(d)) }
  channel.event?(.found(devices[i]))
  check(Set(hub.available.map(\.id)).count == hub.available.count, "deduplicate advertisements")
  if i > 0 && i < 4 {
    check(hub.available.count == 5 - i, "no rediscovery of an active meter")
    hub.connect(devices[0])
    check(channel.selected == nil, "cannot bind the same peripheral twice")
  }
  hub.connect(devices[i])
  check(channel.selected == devices[i].id && hub.candidate?.source == .connecting, "one pending connection")
  hub.scan()
  check(channel === ports.last!, "pending connection owns scan slot")
  channel.event?(.connected("Same name", writable: i != 3))
  check(channel.calls.isEmpty && hub.candidate == nil && !hub.demo, "subscription replaces demo, no initial write")
  channels.append(channel)
  var frame = sample
  frame[8] = UInt8(80 + i)
  channel.send(frame)
}
for i in 0..<4 { connectMeter(i) }
let active = hub.meters
check(active.count == 4 && Set(active.map(\.deviceName)).count == 4, "same-name BLE meters remain distinct")
check(active.compactMap(\.peripheralID) == Array(devices.prefix(4)).map(\.id), "stable BLE identity")
check(active.map { $0.reading?.battery } == [80, 81, 82, 83], "interleaved readings stay isolated")
let limit = ports.count
hub.scan()
hub.connect(devices[4])
hub.showDemo(count: 4)
check(!hub.canScan && ports.count == limit && hub.meters.count == 4 && !hub.demo, "fifth device refused")
active[0].request(Setting(mode: .dcA))
active[1].request(Setting(mode: .resistance))
active[3].request(Setting(mode: .acV))
check(channels[0].calls == [Data([1,3,255])] && channels[1].calls == [Data([1,5,255])], "targeted writes")
check(channels[2].calls.isEmpty && channels[3].calls.isEmpty, "no broadcast or write to read-only meter")
channels[2].send([1, 3, 3, 1, 0, 0, 160, 63, 100])
channels[1].event?(.writeFailed)
check(active[0].pending != nil && active[1].pending == nil && active[2].mode == .dcA, "other replies cannot acknowledge a request")
channels[0].send([1, 3, 3, 1, 0, 0, 160, 63, 100])
check(active[0].pending == nil && active[0].mode == .dcA && active[1].mode == .dcV, "confirmed correct meter")
active[1].rename("负载端")
hub.toggleRecording()
channels[1].event?(.disconnected("断线测试"))
check(hub.meters.count == 3 && hub.meters.allSatisfy { $0.recording != nil }, "keep three live recordings")
check(active[1].reading == nil && hub.library.history.first?.source == "负载端", "disconnect clears and saves only lost meter")
channels[1].send(sample)
check(active[1].reading == nil && active[0].source == .live, "ignore late callbacks")
hub.scan()
hub.cancelSearch()
check(hub.meters.allSatisfy { $0.recording != nil } && channels[0].selected == devices[0].id, "scan cancellation is independent")
hub.scan()
let againRadio = ports.last!
againRadio.event?(.found(devices[1]))
hub.connect(devices[1])
againRadio.event?(.connected("Same name", writable: true))
againRadio.send(sample)
check(hub.meters.last?.deviceName == "负载端" && hub.meters.last?.slot == 1, "restore alias and reuse free slot")
check(hub.meters.last?.recording == nil && hub.recording, "new connection does not inherit running log")
hub.toggleRecording()
check(!hub.recording && hub.library.history.count == 8, "stop does not start new recordings")
hub.disconnect(active[0])
check(hub.meters.count == 3 && channels[0].selected == nil && channels[2].selected != nil, "disconnect only one")
connectMeter(4)
check(hub.meters.count == 4 && hub.meters.last?.slot == 0, "fourth slot reusable")
hub.tick(Date().addingTimeInterval(5))
check(hub.meters.isEmpty && !hub.demo, "remove every stale session in a single tick")
let afterLive = MeterHub(archive: multiArchive, preferences: multiDefaults, makeRadio: newRadio)
check(afterLive.meters.isEmpty && afterLive.library.history.count == 8, "no demo fallback or lost log on restart")

print(
  "PASS \(checks) Swift checks: protocol, simulator, range, relative value, logging, CSV and radio lifecycle"
)
