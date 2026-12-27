import SwiftUI

extension Color {
  static let meterBackground = Color(uiColor: .systemGroupedBackground)
  static let panel = Color(uiColor: .secondarySystemGroupedBackground)
  static let tile = Color(uiColor: .tertiarySystemFill)
}

extension View {
  func panelStyle() -> some View {
    padding(18).background(Color.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
      .shadow(color: .black.opacity(0.025), radius: 6, y: 2)
  }
}

struct FunctionSymbol: View {
  let function: Function
  var body: some View {
    Group {
      switch function {
      case .voltage: Text("V")
      case .current: Text("A")
      case .resistance: Text("Ω")
      case .frequency: Text("Hz").font(.system(size: 22, weight: .medium))
      case .temperature: Image(systemName: "thermometer.medium")
      case .continuity: Image(systemName: "speaker.wave.2")
      case .capacitance, .diode:
        Path { p in
          p.move(to: CGPoint(x: 1, y: 14))
          p.addLine(to: CGPoint(x: 9, y: 14))
          p.move(to: CGPoint(x: 19, y: 14))
          p.addLine(to: CGPoint(x: 27, y: 14))
          p.move(to: CGPoint(x: 19, y: 5))
          p.addLine(to: CGPoint(x: 19, y: 23))
          p.move(to: CGPoint(x: 9, y: 5))
          p.addLine(to: CGPoint(x: 9, y: 23))
          if function == .diode {
            p.addLine(to: CGPoint(x: 19, y: 14))
            p.addLine(to: CGPoint(x: 9, y: 5))
          }
        }.stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      }
    }.font(.system(size: 25, weight: .medium)).frame(width: 28, height: 28).accessibilityHidden(
      true)
  }
}

struct MeterDial: View {
  let model: MeterStore
  let pickRange: () -> Void
  @Environment(\.colorScheme) private var scheme
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 58

  private var number: String {
    model.value.map(model.scale.format) ?? (model.reading == nil ? "—" : "OL")
  }
  private var status: String {
    model.status.isEmpty ? "实时测量" : model.status
  }
  private var statusColor: Color {
    if model.value == nil { return .red }
    if model.held {
      return scheme == .dark
        ? Color(red: 1, green: 0.77, blue: 0.45)
        : Color(red: 0.52, green: 0.26, blue: 0.07)
    }
    return .secondary
  }
  private var readingText: Text {
    let symbol = Text(model.reference == nil ? "" : "Δ ")
      .font(.system(size: digitSize * 0.62, weight: .semibold)).foregroundColor(.blue)
    let digits = Text(number).font(.system(size: digitSize, weight: .semibold).monospacedDigit())
    let unit = Text(model.value == nil ? "" : " " + model.scale.unit)
      .font(.system(size: digitSize * 0.46, weight: .semibold))
    return symbol + digits + unit
  }
  private var spokenReading: String {
    var parts = [status]
    if model.value != nil { parts.append(number + " " + model.scale.unit) }
    if let reference = model.referenceText { parts.append(reference) }
    return parts.joined(separator: "，")
  }
  private var rangeText: String {
    let label =
      model.mode.scales.count == 1 ? "量程" : (model.reading?.setting.manual == nil ? "自动量程" : "手动量程")
    return label + " " + model.scale.name
  }

  var body: some View {
    VStack(spacing: 6) {
      VStack(spacing: 2) {
        ZStack(alignment: .top) {
          // Use the displayed precision so a rounded zero never shows negative ticks.
          DialFace(value: Double(number), limit: model.scale.limit)
            .aspectRatio(320.0 / 132, contentMode: .fit)
          if !typeSize.isAccessibilitySize {
            VStack(spacing: 0) {
              Color.clear.aspectRatio(320.0 / 84, contentMode: .fit)
              indicator.padding(.horizontal, 50).frame(minHeight: 36)
            }
          }
        }.frame(maxWidth: 360)
        if typeSize.isAccessibilitySize { indicator }
        readingText.lineLimit(1).minimumScaleFactor(0.32)
          .foregroundStyle(model.reading != nil && model.value == nil ? Color.red : .primary)
        if let reference = model.referenceText {
          Text(reference).monospacedDigit().foregroundStyle(.secondary)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(model.mode.title)
      .accessibilityValue(spokenReading)
      rangeControl
    }
    .multilineTextAlignment(.center)
  }

  private var indicator: some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      if model.source == .demo && status.count < 13 {
        Image(systemName: "waveform.path.ecg").foregroundStyle(
          model.held ? statusColor : Color.accentColor
        )
        .accessibilityHidden(true)
      }
      Text(status).fixedSize(horizontal: false, vertical: true)
    }.font(.subheadline.weight(.semibold)).foregroundStyle(statusColor)
  }

  private var rangeControl: some View {
    let enabled = model.canConfigure && model.mode.scales.count > 1
    return Button {
      if enabled { pickRange() }
    } label: {
      HStack(spacing: 6) {
        Text(rangeText)
        if enabled { Image(systemName: "chevron.down").font(.caption.bold()) }
      }
      .font(.body.weight(.medium)).padding(.horizontal, 12)
      .frame(minHeight: 44).contentShape(Rectangle())
    }
    .disabled(!enabled)
  }
}

private struct DialFace: View {
  let value: Double?
  let limit: Int
  var body: some View {
    Canvas { ctx, size in
      let s = size.width / 320
      guard s > 0, limit > 0 else { return }
      ctx.scaleBy(x: s, y: s)
      // Relative differences can exceed the hardware range. Never pin those to full scale.
      let level = value.map { abs($0) / Double(limit) }.flatMap {
        $0 <= 1.000001 ? min(1, $0) : nil
      }
      let sign = (value ?? 0) < 0 ? -1.0 : 1.0
      func point(_ f: Double, _ radius: Double) -> CGPoint {
        let radians = (f - 0.5) * 136 * Double.pi / 180
        return CGPoint(x: 160 + sin(radians) * radius, y: 158 - cos(radians) * radius)
      }
      func arc(_ f: Double) -> Path {
        var path = Path()
        path.addArc(
          center: CGPoint(x: 160, y: 158), radius: 149, startAngle: .degrees(-158),
          endAngle: .degrees(-158 + 136 * f), clockwise: false)
        return path
      }
      let stroke = StrokeStyle(lineWidth: 7, lineCap: .round)
      ctx.stroke(arc(1), with: .color(.secondary.opacity(0.16)), style: stroke)
      if let level, level > 0 {
        let paint = Gradient(colors: [Color(red: 0.29, green: 0.77, blue: 1), Color.blue])
        ctx.stroke(
          arc(level),
          with: .linearGradient(
            paint, startPoint: point(0, 149), endPoint: point(0.6, 149)), style: stroke)
      }
      for i in 0...80 {
        let f = Double(i) / 80
        let major = i % 20 == 0
        let medium = i % 4 == 0
        var tick = Path()
        tick.move(to: point(f, 138))
        tick.addLine(to: point(f, major ? 126 : medium ? 130 : 133))
        ctx.stroke(
          tick, with: .color(.secondary.opacity(major ? 0.85 : 0.55)),
          lineWidth: major ? 1.6 : medium ? 1.1 : 0.8)
        if major {
          let label = i == 0 ? "0" : String(format: "%g", sign * Double(limit) * f)
          let end = i == 0 || i == 80
          var p = point(f, end ? 139 : 111)
          if end { p.y += 16 }
          ctx.draw(
            Text(label).font(.system(size: max(11 / s, 12), weight: .medium))
              .foregroundColor(.secondary), at: p)
        }
      }
      if let level {
        let p = point(level, 149)
        let knob = Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
        ctx.addFilter(.shadow(color: .blue.opacity(0.25), radius: 2, y: 1))
        ctx.fill(knob, with: .color(.blue))
        ctx.stroke(knob, with: .color(.white), lineWidth: 2)
      }
    }.accessibilityHidden(true)
  }
}

struct SummaryRow: View {
  let samples: [Sample]
  let scale: Scale
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let stats = Statistics(samples)
    let stacked = typeSize >= .xxLarge || scale.digits > 5
    let layout =
      stacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 6))
    layout {
      metric("最小值", stats?.low, stacked)
      metric("平均值", stats?.mean, stacked)
      metric("最大值", stats?.high, stacked)
    }
  }

  private func metric(_ name: String, _ value: Double?, _ stacked: Bool) -> some View {
    let number = value.map { scale.format($0) + " " + scale.unit }
    return VStack(alignment: stacked ? .leading : .center, spacing: 6) {
      Text(name).font(.footnote).foregroundStyle(.secondary)
      Text(number ?? "—").font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
    }
    .frame(maxWidth: .infinity, alignment: stacked ? .leading : .center)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(number ?? "没有有效读数")
  }
}

struct Trend: View {
  let samples: [Sample]
  let scale: Scale
  var seconds: Int? = nil
  @GestureState private var cursor: Date? = nil
  @State private var selectedTime: Date?
  @AccessibilityFocusState private var focused: Bool
  @ScaledMetric(relativeTo: .caption) private var axisSize: CGFloat = 12

  var body: some View {
    if let first = samples.first, let last = samples.last {
      let origin =
        seconds.map { last.time.addingTimeInterval(-Double(max(1, $0))) }
        ?? min(first.time, last.time)
      let visible = samples.filter { $0.time >= origin && $0.time <= last.time }
      GeometryReader { geometry in
        plot(visible, origin: origin, end: last.time, width: geometry.size.width)
      }
    } else {
      Text("等待读数").foregroundStyle(.secondary).font(.subheadline)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  // A timestamp stays attached to the same sample as the live window advances.
  private func index(in visible: [Sample]) -> Int {
    guard let time = cursor ?? selectedTime else { return visible.count - 1 }
    return visible.indices.min {
      abs(visible[$0].time.timeIntervalSince(time)) < abs(visible[$1].time.timeIntervalSince(time))
    } ?? 0
  }

  // Touch hit testing and plotting use the same time scale and axis margins.
  private struct TimeAxis {
    let origin: Date
    let duration: TimeInterval
    let left: CGFloat
    let right: CGFloat

    func x(_ t: Date) -> CGFloat {
      left + (right - left) * t.timeIntervalSince(origin) / duration
    }
    func date(at x: CGFloat) -> Date {
      let position = min(1, max(0, (x - left) / (right - left)))
      return origin.addingTimeInterval(duration * position)
    }
  }

  private var fontSize: CGFloat { min(axisSize, 16) }
  private func plot(_ visible: [Sample], origin: Date, end: Date, width: CGFloat) -> some View {
    let left = min(width * 0.45, CGFloat(max(7, scale.digits + 5)) * fontSize * 0.62 + 8)
    let axis = TimeAxis(
      origin: origin, duration: max(0.01, end.timeIntervalSince(origin)),
      left: left, right: max(left + 1, width - 10))
    let index = index(in: visible)
    let selected = visible[index]
    let inspecting = cursor != nil || selectedTime != nil
    let label = selected.value.map { scale.format($0) + " " + scale.unit } ?? "OL"
    let time = selected.time.formatted(
      .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
        .secondFraction(.fractional(1)))
    let stats = Statistics(visible)
    let aboveCenter = (selected.value ?? 0) > ((stats?.low ?? 0) + (stats?.high ?? 0)) / 2
    return Canvas { ctx, size in
      draw(
        in: &ctx, size: size, visible: visible, stats: stats, axis: axis, point: selected,
        inspecting: inspecting)
    }
    .overlay(alignment: aboveCenter ? .bottom : .top) {
      if inspecting {
        Text(label + " · " + time).font(.footnote.weight(.medium)).monospacedDigit()
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
          .allowsHitTesting(false)
      } else if stats == nil {
        Text("暂无有效读数").font(.subheadline).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .contentShape(Rectangle())
    .simultaneousGesture(
      DragGesture(minimumDistance: 6).updating($cursor) { drag, time, _ in
        guard abs(drag.translation.width) >= abs(drag.translation.height) else { return }
        time = axis.date(at: drag.location.x)
      }
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("读数曲线")
    .accessibilityValue(time + "，" + (selected.value == nil ? "O L" : label))
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: selectedTime = visible[min(index + 1, visible.count - 1)].time
      case .decrement: selectedTime = visible[max(index - 1, 0)].time
      @unknown default: break
      }
    }
    .accessibilityFocused($focused)
    .onChange(of: focused) { selectedTime = focused ? end : nil }
    .onChange(of: seconds) { selectedTime = nil }
  }

  private func draw(
    in ctx: inout GraphicsContext, size: CGSize, visible: [Sample],
    stats: Statistics?, axis: TimeAxis, point: Sample, inspecting: Bool
  ) {
    let left = axis.left
    let right = axis.right
    let low = stats?.low ?? 0
    let high = stats?.high ?? Double(scale.limit)
    let span = max(4 * pow(10.0, -Double(scale.digits)), (high - low) * 1.4)
    let center = (low + high) / 2
    let top = fontSize
    let bottom = max(top + 10, size.height - fontSize - 18)
    func y(_ value: Double) -> CGFloat { top + (bottom - top) * (0.5 - (value - center) / span) }
    for i in 0...4 {
      let f = Double(i) / 4
      let lineY = top + (bottom - top) * f
      var grid = Path()
      grid.move(to: CGPoint(x: left, y: lineY))
      grid.addLine(to: CGPoint(x: right, y: lineY))
      ctx.stroke(
        grid, with: .color(.secondary.opacity(0.24)),
        style: StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
      if stats != nil {
        let label = scale.format(center + (0.5 - f) * span)
        ctx.draw(
          Text(label).font(.system(size: fontSize)).foregroundColor(.secondary),
          at: CGPoint(x: left - 6, y: lineY), anchor: .trailing)
      }
      let offset = Int(((f - 1) * axis.duration).rounded())
      let time = seconds == nil ? String(format: "%.1fs", axis.duration * f) : "\(offset)s"
      if (seconds != nil && right - left >= fontSize * 16) || i % 2 == 0 {
        ctx.draw(
          Text(time).font(.system(size: fontSize)).foregroundColor(.secondary),
          at: CGPoint(x: left + (right - left) * f, y: bottom + 17),
          anchor: i == 4 ? .trailing : .center)
      }
    }
    var line = Path()
    var previous: Sample?
    var firstX = left
    func finish(_ ctx: inout GraphicsContext) {
      guard let last = previous else { return }
      var area = line
      area.addLine(to: CGPoint(x: axis.x(last.time), y: bottom))
      area.addLine(to: CGPoint(x: firstX, y: bottom))
      area.closeSubpath()
      ctx.fill(
        area,
        with: .linearGradient(
          Gradient(colors: [.blue.opacity(0.23), .blue.opacity(0.01)]),
          startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom)))
      ctx.stroke(
        line, with: .color(.blue),
        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      line = Path()
      previous = nil
    }
    for p in visible {
      guard let value = p.value else {
        finish(&ctx)
        continue
      }
      if let last = previous, p.time.timeIntervalSince(last.time) > 3.5 { finish(&ctx) }
      let pos = CGPoint(x: axis.x(p.time), y: y(value))
      if previous == nil {
        firstX = pos.x
        line.move(to: pos)
      }
      line.addLine(to: pos)
      previous = p
    }
    finish(&ctx)
    let px = axis.x(point.time)
    if inspecting {
      var marker = Path()
      marker.move(to: CGPoint(x: px, y: top))
      marker.addLine(to: CGPoint(x: px, y: bottom))
      ctx.stroke(marker, with: .color(.secondary), lineWidth: 1)
    }
    if let v = point.value {
      let py = y(v)
      ctx.fill(
        Path(ellipseIn: CGRect(x: px - 7, y: py - 7, width: 14, height: 14)),
        with: .color(.blue.opacity(0.2)))
      ctx.fill(
        Path(ellipseIn: CGRect(x: px - 4, y: py - 4, width: 8, height: 8)), with: .color(.blue))
    }
  }
}
