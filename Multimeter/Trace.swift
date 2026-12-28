import Foundation

/// A plot keeps the original time base. Open circuits separate adjoining line segments.
struct Trace {
  struct Point: Identifiable {
    let id: Int
    let time: Date
    let value: Double
    let segment: Int
    let isolated: Bool
  }

  let points: [Point]
  let statistics: Statistics?
  let bounds: ClosedRange<Double>
  let limits: ClosedRange<Date>
  let ticks: [Double]
  let step: Double

  init(_ samples: [Sample], digits: Int, seconds: Int? = nil) {
    let end = samples.last?.time ?? Date()
    let start = seconds.map { end.addingTimeInterval(-Double($0)) } ?? samples.first?.time ?? end
    limits = min(start, end.addingTimeInterval(-1))...end
    let stats = Statistics(samples)
    statistics = stats
    let quantum = pow(10.0, -Double(digits))
    let low = stats?.low ?? 0
    let high = stats?.high ?? 0
    let middle = low + (high - low) / 2
    let rough = max(quantum, (high - low) * 0.29)
    let power = pow(10.0, floor(log10(rough)))
    let factor = [1.0, 2, 5, 10].first { $0 * power >= rough } ?? 10
    let increment = factor * power
    let center = (middle / increment).rounded() * increment
    let count = max(2, Int(ceil(max(center - low, high - center) / increment - 1e-8)))
    step = increment
    ticks = (-count...count).map { center + Double($0) * increment }
    let span = (Double(count) + 0.22) * increment
    bounds = (center - span)...(center + span)

    // Keep peaks in long recordings, without plotting thousands of indistinguishable points.
    let width = max(1, (samples.count + 179) / 180)
    var output: [Point] = []
    var segment = 0
    var i = 0
    while i < samples.count {
      guard samples[i].value != nil else { i += 1; continue }
      let first = i
      while i < samples.count, samples[i].value != nil { i += 1 }
      let last = i - 1
      func append(_ j: Int) {
        guard let value = samples[j].value else { return }
        output.append(Point(id: j, time: samples[j].time, value: value, segment: segment, isolated: first == last))
      }
      append(first)
      var j = first + 1
      while j < last {
        let next = min(j + width, last)
        var bottom = j
        var top = j
        for k in j..<next {
          if (samples[k].value ?? 0) < (samples[bottom].value ?? 0) { bottom = k }
          if (samples[k].value ?? 0) > (samples[top].value ?? 0) { top = k }
        }
        append(min(bottom, top))
        if bottom != top { append(max(bottom, top)) }
        j = next
      }
      if last != first { append(last) }
      segment += 1
    }
    points = output
  }

  func axisLabel(_ value: Double) -> String {
    let places = min(12, max(0, -Int(floor(log10(step) + 1e-8))))
    return String(format: "%.*f", places, abs(value) < step * 0.0001 ? 0 : value)
  }
}

extension Measurement {
  var summaryValue: String {
    samples.last?.value.map(scale.format) ?? "OL"
  }
}
