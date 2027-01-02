import XCTest

final class MeterUITests: XCTestCase {
  private let app = XCUIApplication()

  override func setUpWithError() throws {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
  }

  private func launch(theme: String = "浅色", size: String = "UICTContentSizeCategoryL", count: Int = 1) {
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-theme", theme,
                           "-UIPreferredContentSizeCategoryName", size, "-leftDemo", "NO", "-demoCount", String(count)]
    app.launch()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
  }

  private func capture(_ name: String) {
    Thread.sleep(forTimeInterval: 0.8)
    let screenshot = XCUIScreen.main.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = "Native-" + name
    attachment.lifetime = .keepAlways
    add(attachment)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(attachment.name! + ".png")
    try? screenshot.pngRepresentation.write(to: file)
  }

  private func tap(_ id: String, _ label: String) {
    let target = app.descendants(matching: .any).matching(identifier: id).firstMatch
    if target.waitForExistence(timeout: 2), target.isHittable { target.tap(); return }
    let fallback = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    XCTAssertTrue(fallback.waitForExistence(timeout: 4), "Missing \(id)")
    fallback.tap()
  }

  func testFourMeters() {
    launch()
    tap("device", "演示")
    capture("18-choose")
    tap("demoFour", "四表演示")
    let elements = app.descendants(matching: .any)
    for i in 0..<4 {
      XCTAssertTrue(elements.matching(identifier: "meter-\(i)").firstMatch.waitForExistence(timeout: 8))
    }
    capture("19-four")
    tap("monitor", "全屏")
    capture("20-monitor")
    tap("tile-1", "输出电压")
    XCTAssertTrue(app.navigationBars["输出电压"].waitForExistence(timeout: 8))
    tap("hold", "保持")
    capture("21-one")
    app.navigationBars.buttons.firstMatch.tap()
    capture("22-held")
    tap("meter-1", "输出电压")
    tap("hold", "继续")
    app.navigationBars.buttons.firstMatch.tap()
    tap("compare", "对比")
    XCTAssertTrue(app.navigationBars["趋势对比"].waitForExistence(timeout: 8))
    capture("23-compare")
  }

  func testGroupRecording() {
    launch(count: 4)
    tap("recordAll", "全部记录")
    Thread.sleep(forTimeInterval: 2)
    capture("24-group")
    tap("recordAll", "全部停止")
    let stop = app.buttons["停止并保存"].firstMatch
    XCTAssertTrue(stop.waitForExistence(timeout: 4))
    stop.tap()
    tap("journal", "历史记录")
    let logs = app.descendants(matching: .any).matching(identifier: "savedRecording")
    XCTAssertTrue(logs.firstMatch.waitForExistence(timeout: 8))
    capture("25-history")
    XCTAssertGreaterThanOrEqual(logs.count, 4)
  }

  func testMonitorDark() {
    launch(theme: "深色", count: 4)
    tap("monitor", "全屏")
    capture("26-monitor-dark")
    XCUIDevice.shared.orientation = .landscapeLeft
    capture("27-monitor-wide")
    XCUIDevice.shared.orientation = .portrait
    tap("monitorDone", "完成")
    tap("device", "演示")
    tap("demoOne", "单表演示")
    XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "readout").firstMatch.waitForExistence(timeout: 8))
  }

  func testAppearance() {
    launch()
    capture("01-meter")
    launch(theme: "深色")
    capture("02-dark")
    XCUIDevice.shared.orientation = .landscapeLeft
    capture("03-landscape")
    XCUIDevice.shared.orientation = .portrait
    launch(size: "UICTContentSizeCategoryAccessibilityL")
    capture("04-large-type")
  }

  func testMeasurements() {
    launch()
    tap("hold", "保持")
    capture("05-hold")
    tap("record", "保存")
    tap("hold", "继续")
    tap("relative", "相对")
    capture("06-relative")
    tap("relative", "还原")
    tap("record", "记录")
    Thread.sleep(forTimeInterval: 2.5)
    capture("07-recording")
    tap("record", "停止")
    tap("journal", "历史记录")
    let rows = app.descendants(matching: .any)
    XCTAssertTrue(rows.matching(identifier: "savedReading").firstMatch.waitForExistence(timeout: 8))
    let recording = rows.matching(identifier: "savedRecording").firstMatch
    XCTAssertTrue(recording.waitForExistence(timeout: 8))
    capture("08-history")
    recording.tap()
    let samples = rows.matching(identifier: "allSamples").firstMatch
    XCTAssertTrue(samples.waitForExistence(timeout: 10))
    capture("09-detail")
    samples.tap()
    XCTAssertTrue(app.navigationBars["全部读数"].waitForExistence(timeout: 10))
    capture("17-samples")
  }

  func testMode() {
    launch()
    tap("mode", "直流电压")
    capture("10-mode")
    let option = app.buttons["电阻"].firstMatch
    XCTAssertTrue(option.waitForExistence(timeout: 5))
    option.tap()
    capture("11-resistance")
    tap("range", "自动量程")
    capture("12-range")
  }

  func testDevices() {
    launch()
    tap("device", "演示")
    capture("13-device")
    XCTAssertTrue(app.staticTexts["搜索附近的万用表"].exists || app.buttons["scan"].exists)
    tap("exitDemo", "退出演示")
    capture("14-offline")
  }

  func testPreferences() {
    launch()
    tap("settings", "设置")
    capture("15-settings")
    XCTAssertTrue(app.staticTexts["使用与安全"].exists || app.buttons["使用与安全"].exists)
  }

  func testFocus() {
    launch()
    tap("readout", "直流电压")
    capture("16-focus")
    XCTAssertTrue(app.buttons["完成"].exists)
  }
}
