import SwiftUI

extension Measurement {
  fileprivate var newest: String {
    guard let value = samples.last?.value else { return "OL" }
    return (reference == nil ? "" : "Δ ") + scale.format(value) + " " + scale.unit
  }
  fileprivate var invalidCount: Int { samples.filter { $0.value == nil }.count }
}

struct HistoryView: View {
  let model: MeterStore
  let back: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    NavigationStack {
      List {
        if let current = model.recording {
          Button("正在记录" + current.mode.title + " · " + current.elapsed, action: back)
        }
        ForEach(model.history) { log in
          NavigationLink {
            RecordView(model: model, log: log)
          } label: {
            row(log)
          }
        }
      }.overlay {
        if model.history.isEmpty && model.recording == nil {
          ContentUnavailableView {
            Label("暂无测量记录", systemImage: "chart.xyaxis.line")
          } description: {
            Text("轻点“开始记录”保存一段曲线，或先保持，再轻点“保存读数”。")
          } actions: {
            Button("返回测量", action: back)
          }
        }
      }.navigationTitle("历史记录")
    }
  }

  private func row(_ log: Measurement) -> some View {
    let stacked = typeSize >= .xxLarge
    let layout =
      stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
      : AnyLayout(HStackLayout(spacing: 8))
    return layout {
      if !stacked {
        FunctionSymbol(function: log.mode.function).foregroundStyle(.blue)
          .padding(6).background(.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
      }
      VStack(alignment: .leading, spacing: 4) {
        Text(log.mode.title + (log.reference == nil ? "" : " · 相对值")).font(.subheadline.bold())
        Text(log.date, format: .dateTime.month().day().hour().minute().second())
          .font(.caption).foregroundStyle(.secondary)
      }
      if !stacked { Spacer(minLength: 0) }
      VStack(alignment: stacked ? .leading : .trailing, spacing: 4) {
        Text(log.newest).font(.subheadline.monospacedDigit())
          .lineLimit(1).minimumScaleFactor(0.72)
        Text((log.demonstration ? "演示 · " : "") + "\(log.samples.count) 个读数")
          .font(.caption).foregroundStyle(.secondary)
      }
    }.padding(.vertical, 6)
  }
}

private struct RecordView: View {
  let model: MeterStore
  let log: Measurement
  @Environment(\.dismiss) private var dismiss
  @State private var confirmDelete = false
  @State private var file: URL?
  @State private var failed = false
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(log.mode.title + (log.reference == nil ? "" : " · 相对值")).font(.title2.bold())
        Text(log.date, format: .dateTime.year().month().day().hour().minute().second())
        Text(log.source + " · " + log.elapsed + " · \(log.samples.count) 个读数")
          .foregroundStyle(.secondary)
        if let reference = log.reference {
          Text("相对基准 " + log.scale.format(reference) + " " + log.scale.unit)
        }
        if log.samples.count == 1 {
          VStack(spacing: 8) {
            Text(log.newest).font(.largeTitle.weight(.semibold)).monospacedDigit()
              .lineLimit(1).minimumScaleFactor(0.6)
            if log.samples.first?.value == nil {
              Text("超出量程或开路").foregroundStyle(.secondary)
            }
          }.frame(maxWidth: .infinity).padding(.vertical, 10)
            .accessibilityElement(children: .combine)
        } else {
          let invalid = log.invalidCount
          if invalid > 0 {
            Text("\(invalid) 个 OL 读数（超出量程或开路）未计入统计。")
              .font(.subheadline).foregroundStyle(.secondary)
          }
          if invalid < log.samples.count {
            SummaryRow(samples: log.samples, scale: log.scale)
            Trend(samples: log.samples, scale: log.scale).frame(height: 220)
          }
        }
        if let file {
          ShareLink(item: file) {
            Label("导出 CSV", systemImage: "square.and.arrow.up").frame(
              maxWidth: .infinity, minHeight: 32)
          }.buttonStyle(.borderedProminent)
        }
        if failed { Text("无法生成 CSV，请检查可用空间。").foregroundStyle(.red) }
      }.panelStyle().padding()
    }.background(Color.meterBackground).navigationTitle("记录详情").navigationBarTitleDisplayMode(
      .inline
    )
    .toolbar {
      Button("删除", systemImage: "trash", role: .destructive) { confirmDelete = true }
    }.confirmationDialog("删除这条记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
      Button("永久删除", role: .destructive) {
        model.remove(log)
        dismiss()
      }
    }.task {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(
        "Meter-" + log.id.uuidString + ".csv")
      do {
        try log.csv().write(to: url, atomically: true, encoding: .utf8)
        file = url
      } catch { failed = true }
    }
  }
}
