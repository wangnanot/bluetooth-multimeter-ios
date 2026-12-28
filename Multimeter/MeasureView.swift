import SwiftUI
import UIKit

struct MeasureView: View {
  @Environment(MeterStore.self) private var meter
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var phase
  @AppStorage("meter.keepAwake") private var keepAwake = false
  @AppStorage("meter.windowSeconds") private var seconds = 60
  @State private var showingDevices = false
  @State private var proposed: Setting?
  @State private var expanded = false
  @State private var visible = false
  @State private var notice: String?

  private var showingMeter: Bool { meter.reading != nil }
  private var alertVisible: Binding<Bool> {
    Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } })
  }
  private var shouldStayAwake: Bool {
    keepAwake && phase == .active && (visible || expanded) && showingMeter
  }

  var body: some View {
    Group {
      if showingMeter {
        workspace
      } else {
        connectionPrompt
      }
    }
    .navigationTitle("测量")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button { showingDevices = true } label: { ConnectionLabel() }
          .accessibilityLabel("连接万用表，当前\(meter.deviceName)")
          .accessibilityIdentifier("device")
      }
      ToolbarItemGroup(placement: .topBarTrailing) {
        NavigationLink { HistoryView() } label: {
          Label("历史记录", systemImage: "clock.arrow.circlepath")
        }
        .accessibilityIdentifier("journal")
        NavigationLink { PreferencesView() } label: {
          Label("设置", systemImage: "gearshape")
        }
        .accessibilityIdentifier("settings")
      }
      if showingMeter {
        ToolbarItemGroup(placement: .bottomBar) {
          holdButton
          Spacer()
          recordingButton
          Spacer()
          relativeButton
        }
      }
    }
    .onAppear { visible = true }
    .onDisappear { visible = false }
    .onChange(of: shouldStayAwake, initial: true) { _, awake in
      UIApplication.shared.isIdleTimerDisabled = awake
    }
    .sheet(isPresented: $showingDevices) {
      DeviceView()
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }
    .fullScreenCover(isPresented: $expanded) { FocusReadout() }
    .alert("切换到\(proposed?.mode.title ?? meter.mode.title)？", isPresented: alertVisible, presenting: proposed) { setting in
      Button("切换") {
        if meter.source == .live && meter.canConfigure { meter.request(setting) }
      }
      Button("取消", role: .cancel) {}
    } message: { setting in
      Text("请先断开表笔，确认插孔和量程安全。万用表确认切换前，屏幕仍显示原档位。")
    }
    .alert("测量提示", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
      Button("好", role: .cancel) {}
    } message: { Text(notice ?? "") }
    .onChange(of: meter.message) { _, text in
      if !text.isEmpty && text != "已保存至历史记录" { notice = text }
    }
    .sensoryFeedback(.selection, trigger: meter.held)
    .sensoryFeedback(.selection, trigger: meter.reference != nil)
    .sensoryFeedback(.start, trigger: meter.recording != nil) { _, active in active }
    .sensoryFeedback(.success, trigger: meter.history.first?.id) { before, after in
      before != after && meter.message == "已保存至历史记录"
    }
  }

  private var workspace: some View {
    GeometryReader { proxy in
      let wide = proxy.size.width > 600 && !typeSize.isAccessibilitySize
      let height = proxy.size.height
      let compact = height < 585 || typeSize.isAccessibilitySize
      let samples = meter.window(seconds: seconds)
      ScrollView {
        if wide {
          HStack(spacing: 30) {
            readout(compact: true)
            trend(samples, height: min(260, max(88, height - 128)), compact: true)
          }
          .padding(.horizontal, 22)
          .frame(minHeight: height)
        } else {
          VStack(spacing: 0) {
            Spacer(minLength: compact ? 4 : 8)
            readout(compact: compact)
            Spacer(minLength: compact ? 8 : 22)
            let plotHeight = compact ? max(96, min(140, height - 400)) : min(300, height * 0.275)
            trend(samples, height: plotHeight, compact: compact)
            Spacer(minLength: compact ? 10 : 15)
          }
          .padding(.horizontal, 22)
          .frame(maxWidth: 620, minHeight: height)
          .frame(maxWidth: .infinity)
        }
      }
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  private func readout(compact: Bool) -> some View {
    VStack(spacing: 0) {
      if meter.canConfigure {
        Menu {
          Picker("测量档位", selection: Binding(get: { meter.mode }, set: { mode in
            change(to: Setting(mode: mode))
          })) {
            ForEach(Mode.allCases, id: \.self) { mode in
              Text(mode.title).tag(mode)
            }
          }
        } label: { modeLabel(chooser: true) }
        .menuOrder(.fixed)
        .accessibilityLabel("测量档位，\(meter.mode.title)")
        .accessibilityIdentifier("mode")
      } else {
        modeLabel(chooser: false)
      }

      Button { expanded = true } label: {
        Digits(pointSize: compact ? 84 : 100)
          .frame(maxWidth: .infinity)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("轻点放大读数")
      .accessibilityIdentifier("readout")
      .contextMenu {
        if let value = meter.value {
          Button("复制读数", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = meter.scale.format(value) + " " + meter.scale.unit
          }
        }
        Button("放大读数", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
      }
      .padding(.bottom, compact ? 4 : 12)
      RangeStrip(scale: meter.scale, value: meter.value,
                 symmetric: meter.reference != nil || meter.samples.contains { ($0.value ?? 0) < 0 })
        .padding(.horizontal, 5)
      rangeControl
      if stateText != nil {
        Text(stateText ?? "").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
    }
    .frame(maxWidth: .infinity)
  }

  private var stateText: String? {
    var items = [String]()
    if meter.held { items.append("已保持") }
    if let text = meter.referenceText { items.append(text) }
    if let raw = meter.reading?.point.value, meter.mode == .continuity {
      items.append(raw < 30 ? "导通" : "未导通")
    } else if meter.value == nil {
      items.append(meter.mode == .continuity ? "开路" : "超出量程")
    }
    return items.isEmpty ? nil : items.joined(separator: " · ")
  }

  private func modeLabel(chooser: Bool) -> some View {
    HStack(spacing: 6) {
      Text(meter.mode.title).font(.title3.weight(.semibold)).foregroundStyle(Color.primary)
      if chooser {
        Image(systemName: "chevron.down.circle.fill")
          .symbolRenderingMode(.hierarchical).font(.body.weight(.semibold))
      }
    }
    .frame(minHeight: 44).contentShape(Rectangle())
  }

  @ViewBuilder private var rangeControl: some View {
    let setting = meter.reading?.setting ?? Setting()
    let title = (setting.manual == nil ? "自动量程" : "手动量程") + "  " + meter.scale.name
    if meter.pending != nil {
      HStack { ProgressView(); Text("等待万用表确认") }.font(.subheadline).frame(minHeight: 44)
    } else if meter.canConfigure && meter.mode.scales.count > 1 {
      Menu {
        Picker("量程", selection: Binding<Int?>(get: { setting.manual }, set: { index in
          change(to: Setting(mode: setting.mode, manual: index))
        })) {
          Text("自动量程").tag(nil as Int?)
          ForEach(meter.mode.scales.indices, id: \.self) { index in
            Text(meter.mode.scales[index].name).tag(Optional(index))
          }
        }
      } label: {
        HStack(spacing: 5) {
          Text(title)
          Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
        }
        .font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
      }
      .menuOrder(.fixed).accessibilityIdentifier("range")
    } else {
      Text(meter.mode.scales.count == 1 ? "量程  " + meter.scale.name : title)
        .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
    }
  }

  private func change(to setting: Setting) {
    guard meter.canConfigure, meter.reading?.setting != setting else { return }
    if meter.source == .demo { meter.request(setting) }
    else if meter.source == .live { proposed = setting }
  }

  private func trend(_ samples: [Sample], height: CGFloat, compact: Bool) -> some View {
    VStack(spacing: compact ? 10 : 16) {
      let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
      layout {
        if let log = meter.recording {
          Label(log.elapsed, systemImage: "record.circle")
            .monospacedDigit().foregroundStyle(.red)
            .accessibilityLabel("正在记录，已用时 \(log.elapsed)")
        } else if meter.message == "已保存至历史记录" {
          Label("已保存", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
          Text(meter.held ? "已暂停" : "趋势").accessibilityAddTraits(.isHeader)
        }
        if typeSize < .xxLarge { Spacer(minLength: 10) }
        Picker("趋势时间", selection: $seconds) {
          Text("15 秒").tag(15)
          Text("1 分钟").tag(60)
          Text("5 分钟").tag(300)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: typeSize >= .xxLarge ? .infinity : 220)
      }
      .font(.headline)
      TrendChart(samples: samples, scale: meter.scale, seconds: seconds, live: !meter.held, height: height)
      SampleSummary(samples: samples, scale: meter.scale)
    }
    .frame(maxWidth: .infinity)
  }

  private var holdButton: some View {
    Button { meter.hold() } label: {
      MeterAction(title: meter.held ? "继续" : "保持", symbol: meter.held ? "play.fill" : "pause.fill")
    }
    .disabled(meter.controlsLocked)
    .accessibilityIdentifier("hold")
  }

  private var recordingButton: some View {
    let active = meter.recording != nil
    return Button { meter.record() } label: {
      HStack(spacing: 6) {
        Image(systemName: active ? "stop.circle.fill" : meter.held ? "square.and.arrow.down" : "record.circle")
          .foregroundStyle(meter.held ? Color.accentColor : Color.red)
          .font(.title2)
        Text(active ? "停止" : meter.held ? "保存" : "记录").fontWeight(.semibold).lineLimit(1)
      }
      .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    .disabled(meter.pending != nil)
    .accessibilityIdentifier("record")
  }

  private var relativeButton: some View {
    Button { meter.relative() } label: {
      MeterAction(title: meter.reference == nil ? "相对" : "还原",
                  symbol: meter.reference == nil ? "plusminus" : "arrow.uturn.backward")
    }
    .disabled(meter.controlsLocked || (meter.value == nil && meter.reference == nil))
    .accessibilityIdentifier("relative")
  }

  private var connectionPrompt: some View {
    ContentUnavailableView {
      if meter.source == .offline {
        Label(meter.warning.isEmpty ? "未连接万用表" : "连接已断开", systemImage: "antenna.radiowaves.left.and.right.slash")
      } else {
        ProgressView().controlSize(.large)
        Text(meter.source == .live ? "等待读数" : meter.deviceName)
      }
    } description: {
      Text(meter.warning.isEmpty ? "打开万用表的蓝牙，保持设备在附近。" : meter.warning)
    } actions: {
      Button(meter.source == .offline ? "连接万用表" : "查看设备") { showingDevices = true }
        .buttonStyle(.borderedProminent).controlSize(.large)
      if meter.source == .offline { Button("试用演示模式") { meter.demo() } }
    }
  }
}

private struct MeterAction: View {
  let title: String
  let symbol: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).font(.body.weight(.semibold)).accessibilityHidden(true)
      Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
    }
    .dynamicTypeSize(...DynamicTypeSize.xLarge)
    .accessibilityLabel(title)
  }
}

struct Digits: View {
  @Environment(MeterStore.self) private var meter
  let pointSize: CGFloat

  var body: some View {
    let value = meter.value.map(meter.scale.format) ?? "OL"
    HStack(alignment: .firstTextBaseline, spacing: pointSize * 0.075) {
      Text(value)
        .font(.system(size: pointSize, weight: .medium, design: .rounded))
        .monospacedDigit()
      if meter.value != nil {
        Text(meter.scale.unit)
          .font(.system(size: pointSize * 0.42, weight: .medium, design: .rounded))
          .foregroundStyle(.secondary)
      }
    }
    .lineLimit(1).minimumScaleFactor(0.42).allowsTightening(true)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(meter.mode.title)
    .accessibilityValue("\(value) \(meter.scale.unit)，\(meter.status)")
  }
}

struct ConnectionLabel: View {
  @Environment(MeterStore.self) private var meter
  var body: some View {
    HStack(spacing: 5) {
      switch meter.source {
      case .demo:
        Image(systemName: "play.circle")
        Text("演示")
      case .live:
        Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.green)
        if let battery = meter.reading?.battery {
          Text("\(battery)%").monospacedDigit()
        } else { Text("已连接") }
      case .offline:
        Image(systemName: "antenna.radiowaves.left.and.right")
        Text("连接")
      case .scanning, .connecting:
        ProgressView()
        Text(meter.source == .scanning ? "搜索" : "连接")
      }
    }
    .font(.subheadline.weight(.medium))
  }
}

private struct FocusReadout: View {
  @Environment(MeterStore.self) private var meter
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      GeometryReader { proxy in
        VStack(spacing: 12) {
          Spacer(minLength: 0)
          Digits(pointSize: min(190, proxy.size.width * 0.29))
          Text(meter.status.isEmpty ? meter.deviceName : meter.status)
            .font(.headline).foregroundStyle(.secondary).multilineTextAlignment(.center)
          if let reference = meter.referenceText { Text(reference).foregroundStyle(.secondary) }
          Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .navigationTitle(meter.mode.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
        if meter.recording == nil {
          ToolbarItem(placement: .bottomBar) {
            Button { meter.hold() } label: {
              MeterAction(title: meter.held ? "继续测量" : "保持读数",
                          symbol: meter.held ? "play.fill" : "pause.fill")
            }
            .disabled(meter.controlsLocked)
          }
        }
      }
      .onChange(of: meter.reading == nil) { _, lost in if lost { dismiss() } }
    }
  }
}
