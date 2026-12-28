import SwiftUI
import Charts

/// Keep the zero mark steady for a signal that crosses zero.
struct RangeStrip: View {
  let scale: Scale
  let value: Double?
  let symmetric: Bool
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let limit = Double(scale.limit)
    let minValue = symmetric ? -limit : 0.0
    let fraction = value.map { ($0 - minValue) / (limit - minValue) }
    let zero = CGFloat(symmetric ? 0.5 : 0)
    VStack(spacing: 3) {
      Canvas { context, size in
        let inset: CGFloat = 2
        let w = size.width - 2 * inset
        let ticks = 80
        let ratio = fraction.map { CGFloat(min(1, max(0, $0))) }
        for i in 0...ticks {
          let position = CGFloat(i) / CGFloat(ticks)
          let active = ratio.map { min(zero, $0)...max(zero, $0) ~= position } ?? false
          let major = i.isMultiple(of: 10)
          let h: CGFloat = major ? 17 : i.isMultiple(of: 5) ? 12 : 8
          let x = inset + position * w
          var line = Path()
          line.move(to: CGPoint(x: x, y: size.height - h))
          line.addLine(to: CGPoint(x: x, y: size.height - 1))
          let color: Color = active ? .accentColor : .secondary.opacity(contrast == .increased ? 0.8 : 0.36)
          context.stroke(line, with: .color(color),
                         style: StrokeStyle(lineWidth: active ? 2 : 1.3, lineCap: .round))
        }
        if let ratio {
          let x = inset + ratio * w
          let bar = CGRect(x: x - 1.8, y: 1, width: 3.6, height: size.height - 1)
          context.fill(Path(roundedRect: bar, cornerRadius: 1.8), with: .color(.accentColor))
        }
      }
      .frame(height: 24)
      HStack {
        Text(symmetric ? "−\(scale.limit)" : "0")
        Spacer()
        Text("\(scale.limit)")
      }
      .overlay { if symmetric { Text("0") } }
      .font(.caption.monospacedDigit())
      .foregroundStyle(.secondary)
    }
    .accessibilityHidden(true)
  }
}

struct TrendChart: View {
  let samples: [Sample]
  let scale: Scale
  var seconds: Int? = nil
  var live = false
  var height: CGFloat = 190
  @State private var cursor: Date?
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.dynamicTypeSize) private var typeSize

  private var axisColor: Color {
    Color(uiColor: .label).opacity(contrast == .increased ? 1 : 0.65)
  }

  private func timeString(_ date: Date, short: Bool = false, fractional: Bool = false) -> String {
    let format = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
    if fractional { return date.formatted(format.second(.twoDigits).secondFraction(.fractional(1))) }
    return date.formatted(short ? format : format.second(.twoDigits))
  }

  var body: some View {
    let trace = Trace(samples, digits: scale.digits, seconds: seconds)
    let start = trace.limits.lowerBound
    let end = trace.limits.upperBound
    let short = end.timeIntervalSince(start) >= 600
    let fractional = end.timeIntervalSince(start) < 3
    let selected = cursor.flatMap { when in
      samples.min { abs($0.time.timeIntervalSince(when)) < abs($1.time.timeIntervalSince(when)) }
    }
    let axisTimes = typeSize >= .xxLarge || fractional
      ? [start, end] : [start, start.addingTimeInterval(end.timeIntervalSince(start) / 2), end]
    VStack(spacing: 10) {
      Chart {
        ForEach(trace.points) { point in
          if point.isolated {
            PointMark(x: .value("时间", point.time), y: .value(scale.unit, point.value))
              .symbolSize(28)
              .foregroundStyle(Color.accentColor)
          } else {
            AreaMark(x: .value("时间", point.time),
                     yStart: .value("下界", trace.bounds.lowerBound),
                     yEnd: .value(scale.unit, point.value), series: .value("区段", point.segment))
            .foregroundStyle(.linearGradient(colors: [Color.accentColor.opacity(0.22), Color.accentColor.opacity(0.015)],
                                             startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
            LineMark(x: .value("时间", point.time), y: .value(scale.unit, point.value),
                     series: .value("区段", point.segment))
            .lineStyle(StrokeStyle(lineWidth: contrast == .increased ? 3 : 2, lineCap: .round, lineJoin: .round))
            .foregroundStyle(Color.accentColor)
          }
        }
        if let sample = selected {
          RuleMark(x: .value("选中时间", sample.time))
            .foregroundStyle(.secondary)
            .annotation(position: .top, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
              VStack(alignment: .leading, spacing: 1) {
                Text(timeString(sample.time, fractional: true)).foregroundStyle(.secondary)
                Text((sample.value.map(scale.format) ?? "OL") + " " + scale.unit).bold()
              }
              .font(.caption.monospacedDigit())
              .padding(7)
              .background(.regularMaterial, in: .rect(cornerRadius: 9))
            }
          if let value = sample.value {
            PointMark(x: .value("时间", sample.time), y: .value(scale.unit, value))
              .foregroundStyle(Color.accentColor).symbolSize(60)
          }
        } else if let latest = samples.last, let y = latest.value, live {
          PointMark(x: .value("时间", latest.time), y: .value(scale.unit, y))
            .symbolSize(38)
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)
        }
      }
      .chartXScale(domain: trace.limits, range: .plotDimension(padding: 4))
      .chartYScale(domain: trace.bounds)
      .chartXSelection(value: $cursor)
      .chartXAxis {
        AxisMarks(values: axisTimes) { mark in
          if let date = mark.as(Date.self) {
            AxisValueLabel(anchor: mark.index == 0 ? .topLeading : mark.index == axisTimes.count - 1 ? .topTrailing : .top) {
              Text(timeString(date, short: short, fractional: fractional))
                .font(.caption.monospacedDigit()).foregroundStyle(axisColor)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.top, 5)
            }
          }
        }
      }
      .chartYAxis {
        AxisMarks(position: .trailing, values: trace.ticks) { mark in
          AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
            .foregroundStyle(.quaternary)
          if let v = mark.as(Double.self), mark.index.isMultiple(of: 2) || (height > 150 && typeSize < .xxLarge) {
            AxisValueLabel {
              Text(trace.axisLabel(v)).font(.caption.monospacedDigit()).foregroundStyle(axisColor)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
          }
        }
      }
      .frame(height: height)
      .overlay {
        if trace.points.isEmpty {
          Text("暂无有效读数").font(.subheadline).foregroundStyle(.secondary)
        }
      }
      .accessibilityLabel("测量曲线，单位 \(scale.unit)")
      .transaction { $0.animation = nil }
    }
  }
}

struct SampleSummary: View {
  let samples: [Sample]
  let scale: Scale
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let stats = Statistics(samples)
    let entries = [("最小值", stats?.low), ("平均值", stats?.mean), ("最大值", stats?.high)]
    let vertical = typeSize.isAccessibilitySize || scale.digits > 5
    let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 6))
    layout {
      ForEach(entries.indices, id: \.self) { i in
        let item = entries[i]
        let arrangement = vertical ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(spacing: 5))
        arrangement {
          Text(item.0).font(.subheadline).foregroundStyle(.secondary)
          if vertical { Spacer() }
          Text(item.1.map(scale.format) ?? "—")
            .font(.title3.weight(.medium).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.0)
        .accessibilityValue(item.1.map { "\(scale.format($0)) \(scale.unit)" } ?? "无读数")
      }
    }
  }
}
