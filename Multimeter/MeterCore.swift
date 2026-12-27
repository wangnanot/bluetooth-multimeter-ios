import Foundation

enum Function: String, CaseIterable, Identifiable {
  case voltage = "电压"
  case current = "电流"
  case resistance = "电阻"
  case continuity = "通断"
  case capacitance = "电容"
  case diode = "二极管"
  case frequency = "频率"
  case temperature = "温度"
  var id: String { rawValue }
  var hasAC: Bool { self == .voltage || self == .current }
  func mode(ac: Bool = false) -> Mode {
    switch self {
    case .voltage: return ac ? .acV : .dcV
    case .current: return ac ? .acA : .dcA
    case .resistance: return .resistance
    case .continuity: return .continuity
    case .capacitance: return .capacitance
    case .diode: return .diode
    case .frequency: return .frequency
    case .temperature: return .temperature
    }
  }
}

struct Scale: Codable, Equatable {
  let unit: String
  let limit: Int
  let digits: Int
  let factor: Double
  init(_ unit: String, _ limit: Int, _ digits: Int, _ factor: Double = 1) {
    self.unit = unit
    self.limit = limit
    self.digits = digits
    self.factor = factor
  }
  var name: String { "\(limit) \(unit)" }
  var full: Double { Double(limit) * factor }
  func display(fahrenheit: Bool) -> Scale {
    fahrenheit && unit == "°C" ? Scale("°F", 1832, 1, 5 / 9) : self
  }
  func convert(_ raw: Double, reference: Double? = nil) -> Double {
    (raw - (reference ?? 0)) / factor + (unit == "°F" && reference == nil ? 32 : 0)
  }
  // Keep one unit throughout a recording, including when the meter switches to a finer scale.
  func preservingResolution(of incoming: Scale) -> Scale {
    let places = incoming.digits + Int(log10(factor / incoming.factor).rounded())
    return Scale(unit, limit, max(digits, places), factor)
  }
  func format(_ value: Double) -> String {
    let number = abs(value) < 0.5 * pow(10.0, -Double(digits)) ? 0 : value
    return String(format: "%.*f", digits, number)
  }
}

enum Mode: UInt8, CaseIterable, Codable {
  case dcV = 1
  case acV, dcA, acA, resistance, continuity, capacitance, diode, frequency, temperature
  var function: Function {
    switch self {
    case .dcV, .acV: return .voltage
    case .dcA, .acA: return .current
    case .resistance: return .resistance
    case .continuity: return .continuity
    case .capacitance: return .capacitance
    case .diode: return .diode
    case .frequency: return .frequency
    case .temperature: return .temperature
    }
  }
  var ac: Bool { self == .acV || self == .acA }
  var title: String { (function.hasAC ? (ac ? "交流" : "直流") : "") + function.rawValue }
  var scales: [Scale] {
    switch self {
    case .dcV, .acV:
      return [
        .init("mV", 200, 2, 1e-3), .init("V", 2, 4), .init("V", 20, 3), .init("V", 200, 2),
        .init("V", 600, 1),
      ]
    case .dcA, .acA:
      return [
        .init("mA", 2, 4, 1e-3), .init("mA", 20, 3, 1e-3), .init("mA", 200, 2, 1e-3),
        .init("A", 10, 3),
      ]
    case .resistance:
      return [
        .init("Ω", 200, 2), .init("kΩ", 2, 4, 1e3), .init("kΩ", 20, 3, 1e3),
        .init("kΩ", 200, 2, 1e3), .init("MΩ", 2, 4, 1e6), .init("MΩ", 20, 3, 1e6),
      ]
    case .continuity: return [.init("Ω", 200, 2)]
    case .capacitance:
      return [
        .init("nF", 20, 3, 1e-9), .init("nF", 200, 2, 1e-9), .init("μF", 2, 4, 1e-6),
        .init("μF", 20, 3, 1e-6), .init("μF", 200, 2, 1e-6), .init("mF", 2, 4, 1e-3),
      ]
    case .diode: return [.init("V", 2, 4)]
    case .frequency:
      return [
        .init("Hz", 200, 2), .init("kHz", 2, 4, 1e3), .init("kHz", 20, 3, 1e3),
        .init("kHz", 200, 2, 1e3), .init("MHz", 2, 4, 1e6),
      ]
    case .temperature: return [.init("°C", 1000, 1)]
    }
  }
  var demo: (base: Double, noise: Double) {
    switch self {
    case .dcV: return (12.48, 0.044)
    case .acV: return (220.6, 0.91)
    case .dcA: return (1.246, 0.018)
    case .acA: return (3.124, 0.034)
    case .resistance: return (996, 1.6)
    case .continuity: return (0.42, 0.06)
    case .capacitance: return (9.982e-6, 2.9e-8)
    case .diode: return (0.634, 0.003)
    case .frequency: return (50, 0.03)
    case .temperature: return (26.4, 0.17)
    }
  }
}

struct Setting: Equatable {
  var mode: Mode = .dcV
  var manual: Int? = nil
}

struct Reading {
  let setting: Setting
  let index: Int
  let battery: Int?
  let point: Sample
  var scale: Scale { setting.mode.scales[index] }
}

enum MeterProtocol {
  static let service = "93110001-e159-4609-8c47-441d97e14b31"
  static let notify = "93110002-e159-4609-8c47-441d97e14b31"
  static let control = "93110003-e159-4609-8c47-441d97e14b31"
  static func encode(_ setting: Setting) -> Data? {
    if let index = setting.manual, !setting.mode.scales.indices.contains(index) { return nil }
    return Data([1, setting.mode.rawValue, UInt8(setting.manual ?? 255)])
  }
  static func decode(_ data: Data, date: Date = Date()) -> Reading? {
    guard data.count == 9 else { return nil }
    let bytes = [UInt8](data)
    guard bytes[0] == 1, let mode = Mode(rawValue: bytes[1]),
      bytes[3] <= 3, bytes[8] <= 100 || bytes[8] == 255
    else { return nil }
    let index = Int(bytes[2])
    guard mode.scales.indices.contains(index) else { return nil }
    let bits = bytes[4...7].reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    let raw = Double(Float(bitPattern: bits))
    let overload = bytes[3] & 2 != 0
    guard overload || (raw.isFinite && abs(raw) <= mode.scales[index].full * 1.000001) else {
      return nil
    }
    return Reading(
      setting: .init(mode: mode, manual: bytes[3] & 1 == 1 ? nil : index), index: index,
      battery: bytes[8] == 255 ? nil : Int(bytes[8]),
      point: .init(time: date, value: overload ? nil : raw))
  }
}

struct Sample: Codable {
  let time: Date
  let value: Double?
  func displayed(_ scale: Scale, reference: Double?) -> Sample {
    Sample(time: time, value: value.map { scale.convert($0, reference: reference) })
  }
}

struct Statistics {
  let low, mean, high: Double
  init?(_ samples: [Sample]) {
    let values = samples.compactMap(\.value)
    guard let min = values.min(), let max = values.max() else { return nil }
    low = min
    high = max
    mean = values.reduce(0, +) / Double(values.count)
  }
}

struct Simulator {
  var setting = Setting()
  private var i = 0
  mutating func next(_ time: Date) -> Reading {
    i += 1
    let spec = setting.mode.demo
    let t = Double(i)
    let signal =
      sin(t * 0.156) * 0.76 + sin(t * 0.087) * 0.58 + 0.32 * sin(t * 0.62)
      + Double.random(in: -0.31...0.31)
    let value = spec.base + spec.noise * signal
    let scales = setting.mode.scales
    let index = setting.manual ?? scales.firstIndex { abs(value) <= $0.full } ?? scales.count - 1
    let scale = scales[index]
    let rounded = Double(scale.format(value / scale.factor)).map { $0 * scale.factor }
    return Reading(
      setting: setting, index: index, battery: 86,
      point: Sample(time: time, value: abs(value) <= scale.full ? rounded : nil))
  }
}

struct Measurement: Identifiable, Codable {
  var id = UUID()
  let mode: Mode
  let source: String
  let demonstration: Bool
  var scale: Scale
  let reference: Double?
  var samples: [Sample]
  var date: Date { samples.first?.time ?? .distantPast }
  var elapsed: String {
    let seconds = max(0, Int((samples.last?.time ?? date).timeIntervalSince(date)))
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }
  func csv() -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let basis = reference.map(scale.format) ?? ""
    let rows = samples.map { sample in
      [
        formatter.string(from: sample.time), demonstration ? "演示" : "蓝牙", mode.title,
        sample.value.map(scale.format) ?? "OL", scale.unit, basis,
      ].joined(separator: ",")
    }
    return "\u{FEFF}时间(UTC),来源,测量模式,读数,单位,相对测量基准\r\n" + rows.joined(separator: "\r\n")
  }
}

struct Archive {
  let root: URL
  private func file(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".json") }
  func load() throws -> [Measurement] {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let files = try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil)
    return try files.filter { $0.pathExtension == "json" }.map {
      try JSONDecoder().decode(Measurement.self, from: Data(contentsOf: $0))
    }.sorted { $0.date > $1.date }
  }
  func put(_ measurement: Measurement) throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try JSONEncoder().encode(measurement).write(to: file(measurement.id), options: .atomic)
  }
  func delete(_ measurement: Measurement) throws {
    let url = file(measurement.id)
    if FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
  }
}
