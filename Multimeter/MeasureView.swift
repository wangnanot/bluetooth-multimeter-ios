import SwiftUI

struct MeasureView: View {
  let model: MeterStore
  let devices: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var request: Setting?
  @State private var modeAfterDismiss: Mode?
  @State private var rangeSheet = false
  @State private var moreSheet = false
  @State private var zoom = false
  @State private var reconnect = false
  @State private var seconds = 60
  private let shortcuts: [Function] = [.voltage, .current, .resistance]

  var body: some View {
    ScrollView {
      VStack(spacing: 12) {
        if model.reading == nil {
          connectionState(connect: devices).panelStyle()
        } else {
          gauge
          if !model.isReadOnly { modes }
          chart(expanded: false).panelStyle()
        }
      }.frame(maxWidth: 580).padding(.horizontal, 16).padding(.bottom, 20)
        .frame(maxWidth: .infinity)
    }.background(Color.meterBackground)
      .sheet(isPresented: $rangeSheet) { ranges }
      .sheet(isPresented: $moreSheet, onDismiss: selectAfterDismiss) { more }
      .sheet(isPresented: $zoom) { enlarged }
      .onChange(of: model.source) {
        request = nil
        modeAfterDismiss = nil
        moreSheet = false
        rangeSheet = false
      }
      .alert(
        "确认切换档位", isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }),
        presenting: request
      ) { target in
        Button("已断开表笔，切换档位") {
          if model.source == .live && model.canConfigure { model.request(target) }
        }
        Button("取消", role: .cancel) {}
      } message: { target in
        Text("即将请求切换到" + target.mode.title + "。请先断开表笔与被测电路，检查插孔和量程，以表端实际档位为准。")
      }
  }

  private func connectionState(connect: @escaping () -> Void) -> some View {
    VStack(spacing: 16) {
      switch model.source {
      case .offline:
        Image(systemName: "antenna.radiowaves.left.and.right.slash")
          .font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
        Text(model.warning.isEmpty ? "未连接万用表" : "连接已断开").font(.title2.bold())
        Text(model.warning.isEmpty ? "打开万用表的蓝牙，并将设备靠近 iPhone。" : model.warning)
          .foregroundStyle(.secondary)
        Button(action: connect) {
          Text(model.warning.isEmpty ? "连接万用表" : "重新连接")
            .frame(maxWidth: .infinity, minHeight: 34)
        }.buttonStyle(.borderedProminent)
        Button {
          model.demo()
        } label: {
          Text("使用演示").frame(minHeight: 44).contentShape(Rectangle())
        }
      case .live:
        ProgressView()
        Text("已连接，等待读数").font(.headline)
        Text(model.deviceName).foregroundStyle(.secondary)
      case .scanning, .connecting, .demo:
        ProgressView(model.source == .scanning ? "正在搜索万用表" : "正在连接")
      }
    }.multilineTextAlignment(.center).padding(.vertical, 24).frame(maxWidth: .infinity)
  }

  private func select(_ mode: Mode) {
    guard model.canConfigure, mode != model.mode else { return }
    let target = Setting(mode: mode)
    if model.source == .demo {
      model.request(target)
    } else {
      request = target
    }
  }

  // Present the safety alert after the extra mode list is fully dismissed.
  private func selectAfterDismiss() {
    if let mode = modeAfterDismiss { select(mode) }
    modeAfterDismiss = nil
  }

  private var gauge: some View {
    let vertical = typeSize.isAccessibilitySize
    let layout =
      vertical
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 10))
    return VStack(spacing: 12) {
      layout {
        Text(model.mode.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
        if !vertical { Spacer(minLength: 0) }
        if model.mode.function.hasAC && !model.isReadOnly {
          Picker(
            "直流或交流",
            selection: Binding(
              get: { model.mode.ac }, set: { select(model.mode.function.mode(ac: $0)) })
          ) {
            Text("⎓  DC").tag(false).accessibilityLabel("直流")
            Text("∿  AC").tag(true).accessibilityLabel("交流")
          }.pickerStyle(.segmented).frame(maxWidth: vertical ? .infinity : 132, minHeight: 44)
            .disabled(!model.canConfigure)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      MeterDial(model: model) { if model.canConfigure { rangeSheet = true } }
      Divider()
      actions
      if model.recording != nil {
        Text(model.isReadOnly ? "停止记录后可使用保持和相对值。" : "停止记录后可使用保持、相对值或切换档位。").font(.footnote)
          .foregroundStyle(.secondary)
      }
      if model.isReadOnly {
        Text("只读设备，请在万用表上切换档位和量程。")
          .font(.footnote).foregroundStyle(.secondary)
      }
    }.panelStyle()
  }

  private func action(
    _ name: String, icon: String?, color: Color, text: Color, disabled: Bool,
    perform: @escaping () -> Void
  ) -> some View {
    Button(action: perform) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 5) {
          if let icon {
            Image(systemName: icon).font(.footnote.weight(.semibold)).accessibilityHidden(true)
          }
          Text(name)
        }.fixedSize()
        Text(name)
      }.font(.subheadline.weight(.semibold)).monospacedDigit()
        .foregroundStyle(disabled ? Color.secondary : text)
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8).padding(.horizontal, 3)
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(disabled ? Color.tile : color, in: RoundedRectangle(cornerRadius: 13))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(disabled)
  }

  private var actions: some View {
    let layout =
      typeSize >= .xxLarge
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    let rel = model.reference != nil
    let label = model.recording.map { "停止 " + $0.elapsed } ?? (model.held ? "保存读数" : "开始记录")
    let primary = Color(red: 0.025, green: 0.405, blue: 0.84)
    let stop = Color(red: 0.78, green: 0.17, blue: 0.14)
    return layout {
      action(
        model.held ? "继续" : "保持", icon: model.held ? "play.fill" : "pause.fill", color: primary,
        text: .white,
        disabled: model.controlsLocked, perform: model.hold)
      action(
        rel ? "退出相对值" : "相对值", icon: rel ? nil : "triangle", color: .tile, text: .primary,
        disabled: model.controlsLocked || (!rel && model.value == nil), perform: model.relative)
      action(
        label,
        icon: model.recording != nil ? "stop.fill" : model.held ? "bookmark" : "record.circle",
        color: model.recording == nil ? .tile : stop,
        text: model.recording == nil ? .primary : .white,
        disabled: model.recording == nil && model.controlsLocked, perform: model.record
      )
      .accessibilityLabel(model.recording == nil ? label : "停止记录")
      .accessibilityValue(model.recording?.elapsed ?? "")
    }
  }

  private var modes: some View {
    let columns = Array(
      repeating: GridItem(.flexible(), spacing: 4), count: typeSize >= .xxLarge ? 2 : 4)
    let special = !shortcuts.contains(model.mode.function)
    return LazyVGrid(columns: columns, spacing: 4) {
      ForEach(shortcuts) { function in
        shortcut(function, selected: function == model.mode.function) { select(function.mode()) }
      }
      shortcut(special ? model.mode.function : nil, selected: special, more: true) {
        moreSheet = true
      }
    }.disabled(!model.canConfigure)
      .opacity(model.canConfigure ? 1 : 0.5)
      .padding(7).background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
  }

  private func shortcut(
    _ function: Function?, selected: Bool, more: Bool = false, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      VStack(spacing: 3) {
        if let function {
          FunctionSymbol(function: function).scaleEffect(0.76)
        } else {
          Image(systemName: "ellipsis.circle").font(.title3).frame(height: 28)
        }
        HStack(spacing: 3) {
          Text(function?.rawValue ?? "更多")
          if more { Image(systemName: "chevron.down").font(.caption2.bold()) }
        }.font(.footnote.weight(.medium))
      }.multilineTextAlignment(.center).padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 54)
        .foregroundStyle(selected || more ? Color.accentColor : Color.primary)
        .background(
          selected ? Color.accentColor.opacity(0.10) : .clear,
          in: RoundedRectangle(cornerRadius: 12)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(
        more && selected ? (model.mode.title + "，更多档位") : (function?.rawValue ?? "更多档位")
      )
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var more: some View {
    NavigationStack {
      List(Function.allCases.filter { !shortcuts.contains($0) }) { item in
        Button {
          modeAfterDismiss = item.mode()
          moreSheet = false
        } label: {
          HStack(spacing: 16) {
            FunctionSymbol(function: item)
            Text(item.rawValue).foregroundStyle(.primary)
            Spacer()
            if model.mode.function == item { Image(systemName: "checkmark") }
          }.frame(minHeight: 44)
        }.disabled(!model.canConfigure)
          .accessibilityAddTraits(model.mode.function == item ? .isSelected : [])
      }.navigationTitle("更多档位").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("取消") { moreSheet = false } }
    }.presentationDetents([.medium, .large])
  }

  private var ranges: some View {
    NavigationStack {
      List {
        rangeChoice("自动量程", index: nil)
        ForEach(model.mode.scales.indices, id: \.self) { i in
          rangeChoice(model.mode.scales[i].name, index: i)
        }
      }.navigationTitle("选择量程").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("取消") { rangeSheet = false } }
    }.presentationDetents([.medium, .large])
      .onChange(of: model.mode) { rangeSheet = false }
  }

  private func rangeChoice(_ title: String, index: Int?) -> some View {
    let selected = model.reading?.setting.manual == index
    return Button {
      rangeSheet = false
      if model.canConfigure { model.request(Setting(mode: model.mode, manual: index)) }
    } label: {
      HStack {
        Text(title).foregroundStyle(.primary)
        Spacer()
        if selected { Image(systemName: "checkmark") }
      }
    }.disabled(!model.canConfigure)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func timeTitle(_ n: Int) -> String {
    n > 60 ? "最近 \(n / 60) 分钟" : "最近 \(n) 秒"
  }

  private var timeMenu: some View {
    Menu {
      Picker("时间范围", selection: $seconds) {
        ForEach([20, 60, 180, 300], id: \.self) { n in Text(timeTitle(n)).tag(n) }
      }
    } label: {
      HStack(spacing: 4) {
        Text(timeTitle(seconds))
        Image(systemName: "chevron.down").font(.caption2.bold())
      }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
    }.accessibilityLabel("统计时间范围").accessibilityValue(timeTitle(seconds))
  }

  private func chart(expanded: Bool) -> some View {
    let points = model.window(seconds: seconds)
    let stack = typeSize >= .xxLarge
    let layout =
      stack
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: 4))
    return VStack(alignment: .leading, spacing: 12) {
      layout {
        if expanded {
          Text(model.mode.title + " · " + model.scale.unit).font(.headline)
        } else {
          Text("曲线与统计").font(.headline).accessibilityAddTraits(.isHeader)
        }
        if !stack { Spacer(minLength: 0) }
        HStack(spacing: 2) {
          timeMenu
          if !expanded {
            Button {
              zoom = true
            } label: {
              Image(systemName: "arrow.up.left.and.arrow.down.right")
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("放大曲线")
          }
        }
      }
      if expanded || model.held || model.reference != nil || model.recording != nil {
        chartContext(expanded: expanded)
      }
      SummaryRow(samples: points, scale: model.scale)
      Trend(samples: points, scale: model.scale, seconds: seconds).frame(
        height: expanded ? 320 : 148)
    }
  }

  private func chartContext(expanded: Bool) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      if expanded && model.source == .live {
        Text(model.deviceName).foregroundStyle(.secondary)
      }
      if !model.status.isEmpty {
        Text(model.status).fontWeight(.medium).foregroundStyle(.primary)
      }
      if let reference = model.referenceText {
        Text(reference).foregroundStyle(.secondary)
      }
    }.font(.subheadline).accessibilityElement(children: .combine)
  }

  private var enlarged: some View {
    NavigationStack {
      ScrollView {
        if model.reading != nil {
          chart(expanded: true).padding(20)
        } else {
          connectionState {
            reconnect = true
            model.scan()
          }.padding(20)
        }
      }.navigationTitle("曲线与统计").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("完成") { zoom = false } }
        .sheet(isPresented: $reconnect) { DevicesView(model: model) }
    }
  }
}
