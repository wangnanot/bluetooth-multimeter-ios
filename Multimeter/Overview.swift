import SwiftUI
import UIKit

struct Overview: View {
  @Environment(MeterHub.self) private var hub
  @Environment(\.dynamicTypeSize) private var typeSize
  @Binding var monitoring: Bool
  @State private var rename: MeterStore?
  @State private var stopAll = false

  var body: some View {
    GeometryReader { proxy in
      let height = max(104, min(144, (proxy.size.height - 8) / CGFloat(max(1, hub.meters.count))))
      List {
        ForEach(hub.meters) { meter in
          NavigationLink(value: meter.id) {
            MeterRow(meter: meter, height: height)
          }
          .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 16))
          .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
          .accessibilityIdentifier("meter-\(meter.slot)")
          .contextMenu {
            Button("重命名", systemImage: "pencil") { rename = meter }
            if let value = meter.value {
              Button("复制读数", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = meter.scale.format(value) + " " + meter.scale.unit
              }
            }
            Button(meter.held ? "继续测量" : "保持读数", systemImage: meter.held ? "play" : "pause") {
              meter.hold()
            }.disabled(meter.controlsLocked)
            Button(meter.recording != nil ? "停止记录" : meter.held ? "保存读数" : "开始记录",
                   systemImage: meter.recording != nil ? "stop.circle" : "record.circle") {
              meter.record()
            }.disabled(meter.pending != nil || meter.reading == nil)
          }
        }
      }
      .listStyle(.plain)
      .scrollBounceBehavior(.basedOnSize)
    }
    .navigationTitle("万用表")
    .navigationBarTitleDisplayMode(.large)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button { hub.devicesPresented = true } label: {
          HStack(spacing: 5) {
            Image(systemName: hub.demo ? "play.circle" : hub.canScan ? "plus" : "antenna.radiowaves.left.and.right")
            Text(hub.demo ? "演示" : "\(hub.meters.count) 台").font(.subheadline.weight(.medium))
          }
        }
        .accessibilityLabel(hub.demo ? "管理演示设备" : "管理设备，已连接 \(hub.meters.count) 台")
        .accessibilityIdentifier("device")
      }
      ToolbarItemGroup(placement: .topBarTrailing) {
        NavigationLink { HistoryView() } label: { Label("历史记录", systemImage: "clock.arrow.circlepath") }
          .accessibilityIdentifier("journal")
        NavigationLink { PreferencesView() } label: { Label("设置", systemImage: "gearshape") }
          .accessibilityIdentifier("settings")
      }
      ToolbarItemGroup(placement: .bottomBar) {
        NavigationLink { ComparisonView() } label: {
          OverviewAction(title: "对比", icon: "chart.xyaxis.line")
        }
        .accessibilityIdentifier("compare")
        Spacer()
        Button {
          if hub.recording { stopAll = true } else { hub.toggleRecording() }
        } label: {
          OverviewAction(title: hub.recording ? "全部停止" : "全部记录",
                         icon: hub.recording ? "stop.circle.fill" : "record.circle", recording: true)
        }
        .disabled(!hub.canRecordAll)
        .accessibilityIdentifier("recordAll")
        .confirmationDialog("停止并保存所有正在记录的万用表？", isPresented: $stopAll, titleVisibility: .visible) {
          Button("停止并保存") { if hub.recording { hub.toggleRecording() } }
          Button("取消", role: .cancel) {}
        }
        Spacer()
        Button { monitoring = true } label: {
          OverviewAction(title: "全屏", icon: "arrow.up.left.and.arrow.down.right")
        }
        .accessibilityIdentifier("monitor")
      }
    }
    .renameMeter($rename)
  }
}

private struct OverviewAction: View {
  let title: String
  let icon: String
  var recording = false

  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: icon)
        .font(recording ? .title2 : .body.weight(.medium))
        .foregroundStyle(recording ? Color.red : Color.primary)
        .accessibilityHidden(true)
      Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
    }
    .dynamicTypeSize(...DynamicTypeSize.xLarge)
    .accessibilityLabel(title)
  }
}

extension MeterStore {
  static func color(for slot: Int) -> Color {
    let colors: [Color] = [.blue, .teal, .orange, .purple]
    return colors.indices.contains(slot) ? colors[slot] : .blue
  }
  var plotColor: Color { Self.color(for: slot) }
  var caption: String {
    guard let reading else { return "等待读数" }
    var parts = [mode.title]
    if held { parts.append("已保持") }
    else if let log = recording { parts.append(log.elapsed) }
    else if pending != nil { parts.append("正在切换") }
    else if reading.point.value == nil { parts.append(mode == .continuity ? "开路" : "超量程") }
    else if reference != nil { parts.append("相对值") }
    else if mode.scales.count > 1 {
      parts.append(reading.setting.manual == nil ? "自动量程" : "手动 " + scale.name)
    } else if mode == .continuity, let raw = reading.point.value {
      parts.append(raw < 30 ? "导通" : "未导通")
    } else { parts.append(scale.name) }
    return parts.joined(separator: " · ")
  }
}

private struct MeterRow: View {
  let meter: MeterStore
  let height: CGFloat
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let large = typeSize >= .xxLarge
    let compact = height < 120
    VStack(alignment: .leading, spacing: compact ? 2 : 6) {
      HStack {
        Text(meter.deviceName).font(.headline).lineLimit(large ? 2 : 1)
        Spacer(minLength: 8)
        BatteryLevel(battery: meter.reading?.battery)
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      }
      HStack(spacing: 12) {
        SmallDigits(meter: meter, size: large ? 48 : (compact ? 32 : 39))
          .frame(maxWidth: .infinity, alignment: .leading)
        if !large {
          Sparkline(meter: meter)
            .frame(maxWidth: 119, minHeight: compact ? 32 : 42, maxHeight: compact ? 32 : 42)
        }
      }
      HStack(spacing: 5) {
        if meter.recording != nil { Image(systemName: "record.circle").foregroundStyle(.red) }
        Text(meter.caption).monospacedDigit()
      }
      .font(.subheadline).foregroundStyle(.secondary)
    }
    .padding(.trailing, 4)
    .padding(.vertical, large ? 14 : compact ? 6 : 10)
    .frame(minHeight: height, alignment: .leading)
    .accessibilityElement(children: .combine)
    .accessibilityHint("轻点查看这台万用表，长按显示快捷操作")
  }
}

private struct BatteryLevel: View {
  let battery: Int?

  var body: some View {
    if let percent = battery {
      let level = min(100, ((percent + 12) / 25) * 25)
      HStack(spacing: 4) {
        Text("\(percent)%").monospacedDigit()
        Image(systemName: "battery.\(level)percent").imageScale(.large)
      }
      .font(.caption.weight(.medium))
      .foregroundStyle(percent <= 15 ? Color.red : Color.secondary)
      .accessibilityElement(children: .ignore).accessibilityLabel("电池电量 \(percent)%")
    }
  }
}

private struct SmallDigits: View {
  let meter: MeterStore
  let size: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let number = meter.value
    let text = number.map(meter.scale.format) ?? (meter.reading == nil ? "—" : "OL")
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      if meter.reference != nil { Text("Δ").font(.headline) }
      Text(text)
        .font(.system(size: size, weight: .medium, design: .rounded)).monospacedDigit()
        .contentTransition(.numericText(value: number ?? 0))
        // Avoid rolling through intermediate digits on each 500 ms notification.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: meter.mode)
      if number != nil {
        Text(meter.scale.unit)
          .font(.system(size: size * 0.51, weight: .medium, design: .rounded))
          .foregroundStyle(.secondary)
      }
    }
    .lineLimit(1).minimumScaleFactor(0.4).allowsTightening(true)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel((meter.reference == nil ? "" : "相对值 ") + text + " " + meter.scale.unit)
  }
}

/// A small time-accurate plot. Each run of valid points ends at the next OL.
struct Sparkline: View {
  let meter: MeterStore
  var body: some View {
    let points = meter.window(seconds: 60)
    let trace = Trace(points, digits: meter.scale.digits, seconds: 60)
    let color = meter.plotColor
    let end = points.last?.time
    Canvas { context, size in
      let rect = CGRect(origin: .zero, size: size).insetBy(dx: 3.5, dy: 3.5)
      guard rect.width > 0, rect.height > 0 else { return }
      let duration = trace.limits.upperBound.timeIntervalSince(trace.limits.lowerBound)
      let span = trace.bounds.upperBound - trace.bounds.lowerBound
      var line = Path()
      var segment = -1
      var start = CGPoint.zero, last = CGPoint.zero
      func paint() {
        guard segment >= 0 else { return }
        var area = line
        area.addLine(to: CGPoint(x: last.x, y: size.height))
        area.addLine(to: CGPoint(x: start.x, y: size.height))
        area.closeSubpath()
        context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.27), color.opacity(0.01)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        context.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        if start == last || trace.points.last?.time == end && last.x >= rect.maxX - 0.1 {
          context.fill(Path(ellipseIn: CGRect(x: last.x - 2.8, y: last.y - 2.8, width: 5.6, height: 5.6)),
                       with: .color(color))
        }
      }
      for p in trace.points {
        let pt = CGPoint(x: rect.minX + rect.width * p.time.timeIntervalSince(trace.limits.lowerBound) / duration,
                         y: rect.maxY - rect.height * (p.value - trace.bounds.lowerBound) / span)
        if p.segment != segment {
          paint()
          segment = p.segment
          start = pt
          line = Path()
          line.move(to: pt)
        } else { line.addLine(to: pt) }
        last = pt
      }
      paint()
    }
    .accessibilityHidden(true)
  }
}

struct MonitorView: View {
  @Environment(MeterHub.self) private var hub
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize
  let select: (UUID) -> Void

  var body: some View {
    NavigationStack {
      GeometryReader { proxy in
        let landscape = proxy.size.width > proxy.size.height
        let columns = (hub.meters.count > 2 || landscape) && !typeSize.isAccessibilitySize ? 2 : 1
        let rows = max(1, (hub.meters.count + columns - 1) / columns)
        let width = proxy.size.width / CGFloat(columns)
        let height = (proxy.size.height - CGFloat(rows - 1)) / CGFloat(rows)
        ScrollView {
          VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { row in
              if row != 0 { Divider() }
              HStack(spacing: 0) {
                ForEach(0..<columns, id: \.self) { column in
                  let index = row * columns + column
                  if hub.meters.indices.contains(index) {
                    if column > 0 { Divider() }
                    let session = hub.meters[index]
                    Button { select(session.id) } label: {
                      monitorTile(session, width: width, height: height)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tile-\(session.slot)")
                  }
                }
              }
            }
          }
        }
        .scrollBounceBehavior(.basedOnSize)
      }
      .navigationTitle(hub.demo ? "全屏监测 · 演示" : "全屏监测")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { dismiss() }.accessibilityIdentifier("monitorDone")
        }
      }
    }
  }

  private func monitorTile(_ meter: MeterStore, width: CGFloat, height: CGFloat) -> some View {
    let compact = height < 215
    return VStack(spacing: compact ? 4 : 12) {
      HStack(spacing: 5) {
        if meter.recording != nil { Image(systemName: "record.circle").foregroundStyle(.red) }
        Text(meter.deviceName).font(.headline).lineLimit(2).multilineTextAlignment(.center)
      }
      SmallDigits(meter: meter, size: min(compact ? 57 : 84, width * 0.23))
      Text(meter.caption).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
      if !compact && !typeSize.isAccessibilitySize {
        Sparkline(meter: meter).frame(height: min(78, height * 0.21)).padding(.top, 8)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, minHeight: max(height, 96))
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}
