import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import Charts

private struct LogExport: Transferable {
  let measurement: Measurement

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .commaSeparatedText) { export in
      Data(export.measurement.csv().utf8)
    }
    .suggestedFileName { export in
      let log = export.measurement
      let timestamp = log.date.ISO8601Format().replacingOccurrences(of: ":", with: "-")
      return "\(log.mode.title)-\(timestamp).csv"
    }
  }
}

private struct ExportAction: View {
  let log: Measurement

  var body: some View {
    ShareLink(item: LogExport(measurement: log),
              preview: SharePreview(log.mode.title, image: Image(systemName: "tablecells"))) {
      Label("分享 CSV", systemImage: "square.and.arrow.up")
    }
  }
}

struct HistoryView: View {
  @Environment(MeterStore.self) private var meter
  @Environment(\.calendar) private var calendar
  @State private var search = ""
  @State private var removal: Measurement?
  @State private var restoreError = false

  private var groups: [Date: [Measurement]] {
    let filtered = meter.history.filter { log in
      search.isEmpty || [log.mode.title, log.source, log.scale.unit, log.summaryValue, log.date.formatted(date: .abbreviated, time: .omitted)]
        .contains { $0.localizedCaseInsensitiveContains(search) }
    }
    return Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.date) }
  }

  var body: some View {
    let sections = groups
    List {
      if let active = meter.recording {
        Section("正在记录") {
          LabeledContent(active.mode.title, value: active.elapsed).monospacedDigit()
          Button("停止并保存") { meter.record() }
        }
      }
      ForEach(sections.keys.sorted(by: >), id: \.self) { day in
        Section {
          ForEach(sections[day] ?? []) { log in
            NavigationLink { LogDetail(log: log) } label: { EntryLabel(log: log) }
              .accessibilityIdentifier(log.samples.count > 1 ? "savedRecording" : "savedReading")
              .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("删除", systemImage: "trash", role: .destructive) { removal = log }
              }
              .contextMenu {
                ExportAction(log: log)
                Button("删除记录", systemImage: "trash", role: .destructive) { removal = log }
              }
          }
        } header: {
          if calendar.isDateInToday(day) { Text("今天") }
          else if calendar.isDateInYesterday(day) { Text("昨天") }
          else { Text(day, format: .dateTime.year().month().day()) }
        }
      }
    }
    .listStyle(.insetGrouped)
    .overlay {
      if sections.isEmpty && meter.recording == nil {
        if search.isEmpty {
          ContentUnavailableView("还没有记录", systemImage: "clock.arrow.circlepath",
                                 description: Text("测量时轻点“记录”开始采样，或保持读数后轻点“保存”。"))
        } else { ContentUnavailableView.search(text: search) }
      }
    }
    .searchable(text: $search, prompt: "档位、设备或读数")
    .navigationTitle("历史记录")
    .navigationBarTitleDisplayMode(.large)
    .alert("删除这条记录？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
           presenting: removal) { log in
      Button("删除", role: .destructive) {
        meter.remove(log)
        restoreError = meter.history.contains { $0.id == log.id }
      }
      Button("取消", role: .cancel) {}
    } message: { _ in Text("删除后无法恢复。") }
    .alert("无法删除记录", isPresented: $restoreError) { Button("好", role: .cancel) {} }
  }
}

private struct EntryLabel: View {
  let log: Measurement
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    layout {
      VStack(alignment: .leading, spacing: 4) {
        Text(log.mode.title).font(.body.weight(.medium))
        HStack(spacing: 5) {
          Text(log.date, format: .dateTime.hour().minute().second())
          if log.demonstration { Text("· 演示") }
        }
        .foregroundStyle(.secondary).font(.caption)
      }
      if typeSize < .xxLarge { Spacer(minLength: 2) }
      VStack(alignment: typeSize >= .xxLarge ? .leading : .trailing, spacing: 4) {
        Text("\(log.summaryValue) \(log.scale.unit)").font(.headline.monospacedDigit())
        Text(log.samples.count == 1 ? "单次读数" : "\(log.elapsed) · \(log.samples.count) 点")
          .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
}

private struct LogDetail: View {
  let log: Measurement

  var body: some View {
    List {
      Section {
        VStack(alignment: .leading, spacing: 8) {
          Text(log.date, format: .dateTime.year().month().day().hour().minute().second())
            .font(.subheadline).foregroundStyle(.secondary)
          HStack(alignment: .firstTextBaseline) {
            Text(log.summaryValue).font(.system(.largeTitle, design: .rounded).weight(.semibold))
            Text(log.scale.unit).font(.title2).foregroundStyle(.secondary)
          }
          .lineLimit(1).minimumScaleFactor(0.6)
          if log.samples.count > 1 {
            Text("结束读数").font(.footnote).foregroundStyle(.secondary)
            TrendChart(samples: log.samples, scale: log.scale, height: 200)
              .padding(.vertical, 14)
            SampleSummary(samples: log.samples, scale: log.scale)
          }
        }
        .padding(.vertical, 8)
      }
      Section {
        LabeledContent("来源", value: log.source)
        if let reference = log.reference {
          LabeledContent("相对基准", value: "\(log.scale.format(reference)) \(log.scale.unit)")
        }
        if log.samples.count > 1 {
          LabeledContent("时长", value: log.elapsed)
          NavigationLink { SamplesView(log: log) } label: {
            LabeledContent("全部读数", value: String(log.samples.count))
          }
          .accessibilityIdentifier("allSamples")
        }
      }
      Section { ExportAction(log: log) }
    }
    .navigationTitle(log.mode.title)
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct SamplesView: View {
  let log: Measurement
  var body: some View {
    List(log.samples.indices, id: \.self) { index in
      let sample = log.samples[index]
      LabeledContent {
        Text((sample.value.map(log.scale.format) ?? "OL") + " " + log.scale.unit)
          .foregroundStyle(.primary).fontWeight(.medium)
      } label: {
        Text(sample.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second().secondFraction(.fractional(1)))
          .foregroundStyle(.secondary)
      }
      .monospacedDigit()
    }
    .navigationTitle("全部读数")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .topBarTrailing) { ExportAction(log: log) } }
  }
}
