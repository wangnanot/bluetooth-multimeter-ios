import Charts
import SwiftUI

/// Values may use incompatible units. Share the phone time axis, never a numeric y-axis.
private struct ChannelTrace: Identifiable {
  let id: UUID
  let title: String
  let color: Color
  let scale: Scale
  let trace: Trace
  let value: String
  let held: Bool
  var minimum: Double { trace.statistics?.low ?? 0 }
  var maximum: Double { trace.statistics?.high ?? 0 }

  init(meter: MeterStore, duration: Int, end: Date) {
    id = meter.id
    title = meter.deviceName
    color = meter.plotColor
    scale = meter.scale
    let points = meter.window(seconds: duration).filter { end.timeIntervalSince($0.time) <= Double(duration) }
    trace = Trace(points, digits: meter.scale.digits)
    value = meter.value.map(meter.scale.format) ?? (meter.reading == nil ? "—" : "OL")
    held = meter.held
  }

  init(log: Measurement) {
    id = log.id
    title = log.source
    color = MeterStore.color(for: log.channel ?? 0)
    scale = log.scale
    trace = Trace(log.samples, digits: log.scale.digits)
    value = log.summaryValue
    held = false
  }

  func position(_ value: Double) -> Double {
    minimum == maximum ? 0.5 : (value - minimum) / (maximum - minimum)
  }

  var extent: String {
    if trace.statistics == nil { return "暂无有效读数" }
    return "\(scale.format(minimum)) – \(scale.format(maximum)) \(scale.unit)"
  }
}

struct ComparisonView: View {
  @Environment(MeterHub.self) private var hub
  @State private var duration = 60
  var archive: [Measurement]? = nil

  var body: some View {
    let end = archive?.compactMap { $0.samples.last?.time }.max()
      ?? hub.meters.compactMap { $0.reading?.point.time }.max() ?? Date()
    let start = archive?.map(\.date).min() ?? end.addingTimeInterval(-Double(duration))
    let lines = archive?.map { ChannelTrace(log: $0) }
      ?? hub.meters.map { ChannelTrace(meter: $0, duration: duration, end: end) }
    List {
      Section {
        if archive == nil {
          Picker("时间范围", selection: $duration) {
            Text("15 秒").tag(15)
            Text("1 分钟").tag(60)
            Text("5 分钟").tag(300)
          }
          .pickerStyle(.segmented)
        }
        ComparisonChart(lines: lines, limits: min(start, end.addingTimeInterval(-1))...end)
          .frame(height: 230).padding(.vertical, 8)
      } footer: {
        Text("按 iPhone 接收时间对齐。每条曲线从自身的最小值到最大值缩放，方便比较变化时刻。")
      }
      Section("读数与变化范围") {
        ForEach(lines) { line in
          HStack(spacing: 12) {
            Capsule().fill(line.color).frame(width: 4, height: 40)
            VStack(alignment: .leading, spacing: 4) {
              HStack {
                Text(line.title).font(.headline)
                if line.held { Text("已保持").font(.caption) }
                Spacer()
                Text(line.value + " " + line.scale.unit).font(.headline.monospacedDigit())
              }
              Text(line.extent).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
          }
          .accessibilityElement(children: .combine)
        }
      }
      if let archive { Section { ExportAction(logs: archive) } }
    }
    .navigationTitle("趋势对比")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct ComparisonChart: View {
  let lines: [ChannelTrace]
  let limits: ClosedRange<Date>
  private let dashes: [[CGFloat]] = [[], [7, 3], [2, 3], [8, 3, 2, 3]]
  @Environment(\.accessibilityDifferentiateWithoutColor) private var distinct

  var body: some View {
    Chart {
      ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
        ForEach(line.trace.points) { point in
          if point.isolated {
            PointMark(x: .value("时间", point.time), y: .value("相对位置", line.position(point.value)))
              .foregroundStyle(line.color)
          } else {
            LineMark(x: .value("时间", point.time), y: .value("相对位置", line.position(point.value)),
                     series: .value("曲线", "\(index)-\(point.segment)"))
              .foregroundStyle(line.color)
              .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round,
                                     dash: distinct ? dashes[index % dashes.count] : []))
              .accessibilityLabel(line.title)
              .accessibilityValue("\(line.scale.format(point.value)) \(line.scale.unit)")
          }
        }
      }
    }
    .chartXScale(domain: limits, range: .plotDimension(padding: 4))
    .chartYScale(domain: -0.05...1.05)
    .chartYAxis(.hidden)
    .chartLegend(.hidden)
    .chartXAxis {
      AxisMarks(values: [limits.lowerBound, limits.upperBound]) { mark in
        if let date = mark.as(Date.self) {
          AxisValueLabel(anchor: mark.index == 0 ? .topLeading : .topTrailing) {
            Text(date.formatted(date: .omitted, time: .standard)).monospacedDigit()
          }
        }
      }
    }
    .transaction { $0.animation = nil }
  }
}
