import Combine
import SwiftUI

@main
struct MultimeterApp: App {
  @State private var model = MeterStore(
    radio: BluetoothMeter(),
    archive: Archive(root: URL.applicationSupportDirectory.appendingPathComponent("Readings")))
  @Environment(\.scenePhase) private var phase
  private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
  var body: some Scene {
    WindowGroup {
      MainView(model: model)
        .preferredColorScheme(model.theme == "自动" ? nil : model.theme == "深色" ? .dark : .light)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .onReceive(timer) { model.tick($0) }
        .onChange(of: phase) {
          if phase != .active {
            model.checkpoint()
          } else if model.source != .demo {
            model.tick(Date())
          }
        }
    }
  }
}

struct MainView: View {
  let model: MeterStore
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var tab = 0
  @State private var showDevices = false
  var body: some View {
    TabView(selection: $tab) {
      VStack(spacing: 0) {
        header
        MeasureView(model: model, devices: connect)
      }.background(Color.meterBackground)
        .tabItem { Label("实时测量", systemImage: "gauge.with.dots.needle.67percent") }.tag(0)
      HistoryView(model: model, back: { tab = 0 })
        .tabItem { Label("历史记录", systemImage: "clock.arrow.circlepath") }.tag(1)
        .badge(model.recording == nil ? 0 : 1)
      SettingsView(model: model, devices: { showDevices = true })
        .tabItem { Label("设置", systemImage: "gearshape") }.tag(2)
    }.overlay(alignment: .bottom) {
      if !model.message.isEmpty {
        Text(model.message).font(.subheadline).padding(.horizontal, 18).padding(.vertical, 12)
          .background(.regularMaterial, in: Capsule()).shadow(radius: 4).padding(.bottom, 68)
          .allowsHitTesting(false)
      }
    }.sheet(isPresented: $showDevices) { DevicesView(model: model) }
      .sensoryFeedback(.selection, trigger: model.mode)
      .sensoryFeedback(.selection, trigger: model.held)
      .sensoryFeedback(.selection, trigger: model.recording?.id)
  }
  private func connect() {
    showDevices = true
    if model.source == .offline {
      model.scan()
    }
  }

  private var header: some View {
    let vertical = typeSize.isAccessibilitySize
    let layout =
      vertical
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: 12))
    return layout {
      Text("测量").font(.largeTitle.bold()).fixedSize().accessibilityAddTraits(.isHeader)
      if !vertical { Spacer(minLength: 0) }
      if model.source == .demo || model.source == .live {
        Button(action: connect) {
          HStack(spacing: 6) {
            BluetoothMark().frame(width: 14, height: 21).accessibilityHidden(true)
            if model.source == .live {
              Text(model.deviceName).lineLimit(vertical ? 2 : 1).truncationMode(.middle)
              if !vertical, let power = model.reading?.battery {
                HStack(spacing: 3) {
                  Image(systemName: "battery.\(min(4,Int((Double(power)/25).rounded()))*25)percent")
                    .foregroundStyle(power < 20 ? Color.red : Color.secondary)
                    .accessibilityHidden(true)
                  Text("\(power)%").foregroundStyle(.secondary)
                }.font(.caption).fixedSize().accessibilityLabel("万用表电量百分之\(power)")
              }
              Image(systemName: "chevron.down").font(.caption2.bold())
            } else {
              Text("连接万用表")
            }
          }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityHint(model.source == .live ? "查看已连接的万用表" : "打开设备列表")
      }
    }.frame(maxWidth: 580, alignment: .leading)
      .padding(.horizontal, 16).padding(.vertical, 8)
  }
}

private struct BluetoothMark: Shape {
  func path(in rect: CGRect) -> Path {
    var mark = Path()
    mark.move(to: CGPoint(x: rect.minX + 2, y: rect.height * 0.25))
    mark.addLine(to: CGPoint(x: rect.maxX - 2, y: rect.height * 0.75))
    mark.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 1))
    mark.addLine(to: CGPoint(x: rect.midX, y: rect.minY + 1))
    mark.addLine(to: CGPoint(x: rect.maxX - 2, y: rect.height * 0.25))
    mark.addLine(to: CGPoint(x: rect.minX + 2, y: rect.height * 0.75))
    return mark.strokedPath(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
  }
}

struct DevicesView: View {
  let model: MeterStore
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      List {
        Section {
          Label(
            model.deviceName,
            systemImage: model.source == .demo ? "waveform" : "antenna.radiowaves.left.and.right")
          if model.source == .demo { Text("当前显示模拟数据，仅供体验。").foregroundStyle(.secondary) }
          if model.source == .live {
            Text(model.reading == nil ? "蓝牙已连接，正在等待首个读数" : "蓝牙已连接").foregroundStyle(.green)
            if let power = model.reading?.battery { LabeledContent("万用表电量", value: "\(power)%") }
            if model.isReadOnly { Text("设备仅支持读取，请在万用表上切换档位。").foregroundStyle(.secondary) }
          }
          if !model.warning.isEmpty { Text(model.warning).foregroundStyle(.red) }
          if model.recording != nil { Text("切换设备将结束并保存当前记录。").font(.footnote) }
        }
        if model.source == .scanning || model.source == .connecting {
          Section {
            HStack {
              ProgressView()
              Text(model.source == .scanning ? "正在搜索附近的万用表" : "正在连接")
            }
            if model.source == .scanning {
              ForEach(model.nearby) { device in
                Button {
                  model.connect(device)
                } label: {
                  VStack(alignment: .leading) {
                    Text(device.name)
                    Text(String(device.id.uuidString.prefix(8)) + " · \(device.rssi) dBm").font(
                      .caption
                    ).foregroundStyle(.secondary)
                  }
                }
              }
            }
            Button("取消", role: .cancel) {
              model.disconnect()
              dismiss()
            }
          }
        } else {
          Section {
            if model.source != .live { Button("搜索蓝牙万用表") { model.scan() } }
            if model.source == .offline {
              Button("使用演示设备") {
                model.demo()
                dismiss()
              }
            } else {
              Button(model.source == .demo ? "退出演示" : "断开连接", role: .destructive) {
                model.disconnect()
                dismiss()
              }
            }
          } footer: {
            Text("仅支持采用万用表 BLE v1 协议的设备。请打开万用表的蓝牙并靠近手机。")
          }
        }
      }.navigationTitle("蓝牙万用表").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if model.source != .scanning && model.source != .connecting {
            Button("完成") { dismiss() }
          }
        }
        .onChange(of: model.source) { if model.source == .live { dismiss() } }
        .onDisappear {
          if model.source == .scanning || model.source == .connecting { model.disconnect() }
        }
    }.presentationDetents([.medium, .large])
  }
}

struct SettingsView: View {
  @Bindable var model: MeterStore
  let devices: () -> Void
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Button(action: devices) { LabeledContent("蓝牙设备", value: model.deviceName) }
          Picker("记录间隔", selection: Binding(get: { model.interval }, set: model.changeInterval)) {
            Text("0.5 秒").tag(0.5)
            Text("1 秒").tag(1.0)
            Text("2 秒").tag(2.0)
          }.disabled(model.recording != nil || model.pending != nil)
          Picker(
            "温度单位", selection: Binding(get: { model.fahrenheit }, set: model.changeTemperature)
          ) {
            Text("°C").tag(false)
            Text("°F").tag(true)
          }.disabled(model.recording != nil || model.pending != nil)
          Picker("外观", selection: $model.theme) {
            ForEach(["自动", "浅色", "深色"], id: \.self) { Text($0).tag($0) }
          }
        } footer: {
          if model.recording != nil { Text("停止记录后可调整间隔与温度单位。") }
          Text("记录期间请保持 App 在前台。每条最多 7,200 个读数，记录保存在本机。")
        }
        Section("安全使用") {
          Text("演示读数仅供体验。蓝牙可能延迟或中断，请勿依靠手机读数判断电路是否安全。")
          Text("切换档位前先断开表笔，确认额定范围与插孔。请勿将电流档并接在电源两端。测量电阻、通断、电容和二极管前请先断电并放电。")
        }
        Section("关于万用表") {
          Text("保持会暂停显示和统计。相对值以轻点时的读数为基准。OL 表示超出量程或开路。")
          Text("曲线和统计使用同一时间范围。轻点“最近”可调整范围，放大后仍沿用所选时段。最小值、平均值和最大值仅统计有效读数。")
          LabeledContent("版本", value: "0.1.0 · BLE v1")
        }
      }.navigationTitle("设置")
    }
  }
}
