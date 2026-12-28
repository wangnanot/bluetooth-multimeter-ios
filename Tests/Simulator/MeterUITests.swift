import XCTest

final class MeterUITests: XCTestCase {
  private let app = XCUIApplication()

  override func setUpWithError() throws {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
  }

  private func launch(theme: String = "浅色", size: String = "UICTContentSizeCategoryL") {
    app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-theme", theme,
                           "-UIPreferredContentSizeCategoryName", size, "-leftDemo", "NO"]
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
