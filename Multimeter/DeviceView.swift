import SwiftUI
import UIKit

struct DeviceView: View {
  @Environment(MeterHub.self) private var hub
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var disconnect: MeterStore?
  @State private var rename: MeterStore?
  @State private var joining = ""

  var body: some View {
    NavigationStack {
      List {
        if let candidate = hub.candidate {
          discovery(candidate)
        } else {
          if !hub.demo && !hub.meters.isEmpty { connected }
          if !hub.problem.isEmpty {
            Section {
              Text(hub.problem).foregroundStyle(.secondary)
              if hub.problem.contains("系统设置"), let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("打开系统设置") { openURL(settings) }
              }
            }
          }
          if hub.demo || hub.meters.count < MeterHub.limit {
            Section {
              Button { hub.scan() } label: {
                Label(hub.problem.isEmpty ? "搜索附近的万用表" : "重新搜索",
                      systemImage: "antenna.radiowaves.left.and.right")
              }
              .disabled(!hub.canScan)
              .accessibilityIdentifier("scan")
            } footer: {
              if hub.demo {
                Text("连接成功后自动退出演示。最多可同时连接 4 台万用表。")
              } else { Text("可同时连接 4 台万用表。搜索时已连接的设备会继续测量。") }
            }
          }
          if hub.demo || hub.meters.isEmpty { demonstrations }
        }
      }
      .navigationTitle("万用表")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
        }
      }
      .confirmationDialog("断开与\(disconnect?.deviceName ?? "万用表")的连接？", isPresented: Binding(
        get: { disconnect != nil }, set: { if !$0 { disconnect = nil } }
      ), titleVisibility: .visible, presenting: disconnect) { session in
        Button("断开连接", role: .destructive) {
          hub.disconnect(session)
          if hub.meters.isEmpty { dismiss() }
        }
        Button("取消", role: .cancel) {}
      } message: { session in
        Text(session.recording == nil ? "其他设备会继续测量。" : "将保存这台万用表的记录，其他设备会继续测量。")
      }
      .renameMeter($rename)
      .onDisappear {
        hub.cancelSearch()
        hub.problem = ""
      }
    }
  }

  private var demonstrations: some View {
    Section {
      if hub.meters.count != 4 {
        Button { hub.showDemo(count: 4); dismiss() } label: {
          Label("四表演示", systemImage: "square.grid.2x2")
        }
        .accessibilityIdentifier("demoFour")
      }
      if hub.meters.count != 1 {
        Button { hub.showDemo(count: 1); dismiss() } label: {
          Label("单表演示", systemImage: "gauge.with.dots.needle.50percent")
        }
        .accessibilityIdentifier("demoOne")
      }
      if hub.demo {
        Button("退出演示", role: .destructive) { hub.leaveDemo(); dismiss() }
          .accessibilityIdentifier("exitDemo")
      }
    } footer: {
      Text(hub.recording ? "请先停止记录再切换设备。" : "演示数据由 iPhone 模拟，不能用于判断电路状态。")
    }
    .disabled(hub.recording)
  }

  private func discovery(_ candidate: MeterStore) -> some View {
    Section {
      if candidate.source == .connecting {
        HStack { ProgressView(); Text("正在连接\(joining)") }
      } else {
        HStack { ProgressView(); Text("正在搜索…").foregroundStyle(.secondary) }
        ForEach(hub.available) { device in
          Button {
            joining = device.name
            hub.connect(device)
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                Text(String(device.id.uuidString.prefix(4))).font(.caption.monospaced()).foregroundStyle(.secondary)
              }
              Spacer()
              Text("\(device.rssi) dBm").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
          }
        }
      }
      Button("取消") { hub.cancelSearch() }
    } footer: { Text("仅显示支持万用表协议且尚未连接的蓝牙设备。") }
  }

  private var connected: some View {
    Section {
      ForEach(hub.meters) { session in
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text(session.deviceName).font(.headline)
            Text(session.isReadOnly ? "仅表端切换" : "支持远程切换").font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if let battery = session.reading?.battery {
            Text("\(battery)%").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
          }
          Menu {
            Button("重命名", systemImage: "pencil") { rename = session }
            Button("断开连接", systemImage: "antenna.radiowaves.left.and.right.slash", role: .destructive) {
              disconnect = session
            }
          } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
          .accessibilityLabel("管理\(session.deviceName)")
        }
      }
    } header: { Text("已连接 \(hub.meters.count) 台") }
    footer: {
      if hub.meters.count == MeterHub.limit { Text("已达 4 台上限。请先断开一台再添加。") }
    }
  }
}

private struct RenameMeter: ViewModifier {
  @Binding var target: MeterStore?
  @State private var text = ""

  func body(content: Content) -> some View {
    content
      .onChange(of: target?.id) { _, _ in text = target?.deviceName ?? "" }
      .alert("重命名万用表", isPresented: Binding(
        get: { target != nil }, set: { if !$0 { target = nil } }
      ), presenting: target) { meter in
        TextField("设备名称", text: $text)
        Button("存储") { meter.rename(text) }
        Button("取消", role: .cancel) {}
      } message: { _ in Text("名称只保存在这台 iPhone 上。留空可恢复默认名称。") }
  }
}

extension View {
  func renameMeter(_ target: Binding<MeterStore?>) -> some View {
    modifier(RenameMeter(target: target))
  }
}

struct PreferencesView: View {
  @Environment(MeterHub.self) private var hub
  @AppStorage("meter.keepAwake") private var keepAwake = false

  var body: some View {
    @Bindable var options = hub.library
    Form {
      Section {
        Picker("记录间隔", selection: $options.interval) {
          ForEach([0.5, 1, 2, 5, 10, 30, 60], id: \.self) { seconds in
            Text(seconds == 60 ? "1 分钟" : "\(seconds.formatted()) 秒").tag(seconds)
          }
        }
        Picker("温度单位", selection: $options.fahrenheit) {
          Text("摄氏度 (°C)").tag(false)
          Text("华氏度 (°F)").tag(true)
        }
      } header: { Text("测量") }
      footer: {
        Text(!hub.recording ? "连续记录最多保存 7,200 个读数。请保持 App 在前台。" : "停止记录后可以调整记录间隔和温度单位。")
      }
      .disabled(hub.locked)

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
    .navigationBarTitleDisplayMode(.large)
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
        Text("轻点设备按钮连接蓝牙万用表。可连接最多 4 台。选择“四表演示”即可试用多表总览。")
        Text("在总览轻点一台表查看详情，长按可重命名。轻点全屏可同时放大各表读数。")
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
