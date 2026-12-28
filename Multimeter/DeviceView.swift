import SwiftUI
import UIKit

struct DeviceView: View {
  @Environment(MeterStore.self) private var meter
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var choosingDisconnect = false
  @State private var selectedDevice: Nearby?
  @State private var oldDemo: Setting?

  var body: some View {
    NavigationStack {
      List {
        if let log = meter.recording {
          Section {
            Label("正在记录 · \(log.elapsed)", systemImage: "record.circle").foregroundStyle(.red)
            Button("停止并保存记录") { meter.record() }
          } footer: { Text("保存记录后可以更换测量设备。") }
        }
        switch meter.source {
        case .live: connected
        case .scanning: scanning
        case .connecting:
          Section {
            HStack(spacing: 12) {
              ProgressView()
              Text("正在连接\(selectedDevice?.name ?? "万用表")")
            }
            Button("取消连接", role: .cancel) { meter.disconnect() }
          }
        case .offline, .demo: options
        }
      }
      .navigationTitle("万用表")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
        }
      }
      .confirmationDialog("断开与\(meter.deviceName)的连接？", isPresented: $choosingDisconnect,
                          titleVisibility: .visible) {
        Button("断开连接", role: .destructive) { meter.disconnect(); dismiss() }
        Button("取消", role: .cancel) {}
      }
      .onChange(of: meter.source) { old, new in
        if old == .connecting && new == .live { dismiss() }
      }
      .onDisappear {
        if meter.source == .scanning || meter.source == .connecting {
          if let oldDemo { meter.demo(oldDemo) } else { meter.disconnect() }
        }
      }
    }
  }

  @ViewBuilder private var options: some View {
    Section {
      Button { scan() } label: {
        Label(meter.warning.isEmpty ? "搜索附近的万用表" : "重新搜索", systemImage: "antenna.radiowaves.left.and.right")
      }
      .disabled(meter.recording != nil)
      .accessibilityIdentifier("scan")
      if meter.warning.contains("系统设置"), let settings = URL(string: UIApplication.openSettingsURLString) {
        Button("打开系统设置") { openURL(settings) }
      }
    } footer: {
      Text(meter.warning.isEmpty ? "打开万用表的蓝牙并靠近 iPhone。" : meter.warning)
    }
    Section {
      if meter.source == .demo {
        Label("演示模式", systemImage: "play.circle")
        Button("退出演示", role: .destructive) { meter.disconnect(); dismiss() }
          .disabled(meter.recording != nil)
          .accessibilityIdentifier("exitDemo")
      } else {
        Button { meter.demo(); dismiss() } label: {
          Label("使用演示模式", systemImage: "play.circle")
        }
      }
    } footer: { Text("演示数据由手机模拟，不能用于判断电路状态。") }
  }

  private func scan() {
    if meter.source == .demo { oldDemo = meter.reading?.setting }
    meter.scan()
  }

  @ViewBuilder private var scanning: some View {
    Section {
      HStack(spacing: 12) { ProgressView(); Text("正在搜索…").foregroundStyle(.secondary) }
      ForEach(meter.nearby) { device in
        Button {
          selectedDevice = device
          meter.connect(device)
        } label: {
          HStack {
            Label(device.name, systemImage: "sensor.tag.radiowaves.forward")
            Spacer()
            Text("\(device.rssi) dBm").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
          }
        }
      }
    } footer: { Text("轻点设备名称连接。仅显示支持万用表协议的蓝牙设备。") }
  }

  @ViewBuilder private var connected: some View {
    Section {
      LabeledContent("已连接", value: meter.deviceName)
      if let battery = meter.reading?.battery { LabeledContent("电池电量", value: "\(battery)%") }
      LabeledContent("档位控制", value: meter.isReadOnly ? "仅表端" : "支持远程切换")
    } footer: {
      if meter.isReadOnly { Text("请在万用表上切换档位和量程。") }
    }
    Section {
      Button("断开连接", role: .destructive) { choosingDisconnect = true }
        .disabled(meter.recording != nil || meter.pending != nil)
    }
  }
}

struct PreferencesView: View {
  @Environment(MeterStore.self) private var meter
  @AppStorage("meter.keepAwake") private var keepAwake = false

  var body: some View {
    @Bindable var options = meter
    Form {
      Section {
        Picker("记录间隔", selection: Binding(get: { meter.interval }, set: meter.changeInterval)) {
          ForEach([0.5, 1, 2, 5, 10, 30, 60], id: \.self) { seconds in
            Text(seconds == 60 ? "1 分钟" : "\(seconds.formatted()) 秒").tag(seconds)
          }
        }
        Picker("温度单位", selection: Binding(get: { meter.fahrenheit }, set: meter.changeTemperature)) {
          Text("摄氏度 (°C)").tag(false)
          Text("华氏度 (°F)").tag(true)
        }
      } header: { Text("测量") }
      footer: {
        Text(meter.recording == nil ? "连续记录最多保存 7,200 个读数。请保持 App 在前台。" : "停止记录后可以调整记录间隔和温度单位。")
      }
      .disabled(meter.recording != nil || meter.pending != nil)

      Section {
        Picker("外观", selection: $options.theme) {
          Text("跟随系统").tag("自动")
          Text("浅色").tag("浅色")
          Text("深色").tag("深色")
        }
        Toggle("测量时保持屏幕常亮", isOn: $keepAwake)
      } header: { Text("显示") }

      Section {
        NavigationLink("使用与安全") { GuidanceView() }
        LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
      }
    }
    .navigationTitle("设置")
  }
}

private struct GuidanceView: View {
  var body: some View {
    List {
      Section("安全") {
        Label("以万用表本机读数为准。无线传输可能有延迟，请勿仅凭手机读数判断电路是否带电。", systemImage: "exclamationmark.triangle")
        Text("切换档位或量程前先断开表笔，按万用表说明书核对插孔、量程和安全等级。")
      }
      Section("测量") {
        Text("轻点左上角的设备按钮连接蓝牙万用表。演示模式显示模拟数据。")
        Text("轻点读数可全屏查看。长按可复制。按住曲线可查看某一时刻的具体数值。")
        Text("保持会暂停屏幕更新。相对测量以当前读数为基准，显示之后的差值。OL 表示超量程或开路。")
      }
      Section("保存") {
        Text("轻点记录开始连续采样，再次轻点停止。先点保持，再点保存，可单独保存一个读数。")
        Text("记录保存在这台 iPhone 上，可从历史记录中分享 CSV 文件。切换档位或断开连接时会自动结束记录。")
      }
    }
    .navigationTitle("使用与安全")
    .navigationBarTitleDisplayMode(.inline)
  }
}
