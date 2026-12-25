import XCTest

@MainActor
final class PulseUITests: XCTestCase {
    private let app = XCUIApplication()

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @discardableResult
    private func waitFor(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let item = element(identifier)
        XCTAssertTrue(item.exists || item.waitForExistence(timeout: 15), "Missing \(identifier)", file: file, line: line)
        return item
    }

    private func enter(_ value: String, into field: String) {
        let input = waitFor(field)
        input.tap()
        input.typeText(value)
    }

    private func removePanel() {
        waitFor("settings").tap()
        waitFor("移除面板").tap()
        let confirmation = app.buttons["移除"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10))
        confirmation.tap()
        waitFor("connect")
    }

    private func launchUnconfigured() {
        continueAfterFailure = false
        app.launch()
        if element("settings").waitForExistence(timeout: 3) { removePanel() }
        XCTAssertFalse(waitFor("connect").isEnabled)
    }

    func testPublicPanelAndPinnedServer() {
        launchUnconfigured()
        enter("pulse.test", into: "address")
        waitFor("connect").tap()
        let overview = waitFor("server-node-0").value as? String ?? ""
        for label in ["CPU", "内存", "磁盘", "下载", "上传", "电信延迟", "联通延迟"] {
            XCTAssertTrue(overview.contains(label), "Missing \(label) in \(overview)")
        }
        XCTAssertLessThan(element("server-node-2").frame.minY, element("server-node-3").frame.minY)
        XCTAssertLessThan(element("server-node-3").frame.minY, element("server-node-0").frame.minY)
        waitFor("attentionFilter").tap()
        XCTAssertTrue((waitFor("server-node-3").value as? String)?.contains("电信丢包率 8%") == true)
        XCTAssertFalse(element("server-node-0").exists)
        XCTAssertFalse(element("server-node-2").exists)
        waitFor("offlineFilter").tap()
        XCTAssertTrue(waitFor("server-node-2").label.contains("离线"))
        XCTAssertFalse(element("server-node-0").exists)
        waitFor("offlineFilter").tap()
        waitFor("server-node-1").tap()
        waitFor("pin").tap()
        XCTAssertEqual(waitFor("pin").label, "取消置顶")
        XCTAssertFalse(element("7 天").exists)
        for name in ["CPU", "内存", "磁盘", "下载", "上传", "电信延迟", "电信丢包率"] {
            XCTAssertTrue(waitFor("metric-" + name).isHittable)
        }
        waitFor("6 小时").tap()
        XCTAssertTrue(waitFor("6 小时").isSelected)
        waitFor("metric-内存").tap()
        XCTAssertTrue(waitFor("peak-内存").isHittable)
        let memory = waitFor("metric-内存")
        XCTAssertEqual(memory.label, "内存")
        XCTAssertTrue((memory.value as? String)?.hasPrefix("26%，") == true)
        waitFor("peak-内存").tap()
        XCTAssertTrue(waitFor("cursorTime").isHittable)
        waitFor("resumeLive").tap()
        XCTAssertFalse(element("cursorTime").exists)
        XCTAssertTrue((memory.value as? String)?.hasPrefix("26%，") == true)
        app.terminate()
        app.launch()
        XCTAssertTrue(waitFor("server-node-1").label.contains("置顶"))
        XCTAssertLessThan(element("server-node-1").frame.minY, element("server-node-0").frame.minY)
        removePanel()
    }

    func testReadOnlyPasswordAndHistory() {
        launchUnconfigured()
        enter("private.test", into: "address")
        waitFor("connect").tap()
        XCTAssertTrue(waitFor("connectionIssue").label.contains("App 口令"))
        enter("sample", into: "password")
        waitFor("connect").tap()
        waitFor("server-node-0")
        let later = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["以后"]
        if later.waitForExistence(timeout: 3) { later.tap() }
        app.terminate()
        app.launch()
        waitFor("server-node-0").tap()
        waitFor("7 天").tap()
        XCTAssertTrue(waitFor("7 天").isSelected)
        waitFor("metric-电信延迟").tap()
        XCTAssertTrue(waitFor("peak-电信延迟").exists)
        waitFor("metric-电信丢包率").tap()
        XCTAssertTrue(waitFor("peak-电信丢包率").exists)
        XCTAssertTrue(element("peak-电信延迟").exists)
        waitFor("peak-电信丢包率").tap()
        XCTAssertTrue(waitFor("cursorTime").exists)
        XCTAssertTrue((element("metric-电信丢包率").value as? String)?.hasPrefix("8%，") == true)
        waitFor("metric-电信丢包率").tap()
        XCTAssertFalse(element("peak-电信丢包率").exists)
        XCTAssertTrue(element("peak-电信延迟").exists)
        waitFor("resumeLive").tap()
        XCTAssertTrue(waitFor("7 天").isSelected)
        waitFor("BackButton").tap()
        removePanel()
        app.terminate()
        app.launch()
        XCTAssertFalse(waitFor("connect").isEnabled)
    }

    func testLivePacketLossAndPeriodChange() {
        launchUnconfigured()
        enter("live.test", into: "address")
        waitFor("connect").tap()
        waitFor("server-node-1").tap()
        let delay = waitFor("metric-华北多线接入节点延迟")
        let loss = waitFor("metric-华北多线接入节点丢包率")
        XCTAssertTrue((delay.value as? String)?.hasPrefix("全丢包") == true)
        XCTAssertTrue((loss.value as? String)?.hasPrefix("100%") == true)
        XCTAssertTrue(loss.isHittable)
        XCTAssertLessThan(loss.frame.minY, waitFor("metric-华东电信骨干线路延迟").frame.minY)
        waitFor("metric-下载").tap()
        waitFor("peak-下载").tap()
        let time = waitFor("cursorTime").label
        waitFor("metric-CPU").tap()
        waitFor("peak-CPU")
        XCTAssertEqual(waitFor("cursorTime").label, time)
        XCTAssertTrue((element("metric-CPU").value as? String)?.hasPrefix("76%，") == true)
        waitFor("24 小时").tap()
        XCTAssertFalse(element("cursorTime").exists)
        XCTAssertTrue((waitFor("metric-CPU").value as? String)?.hasPrefix("95.2%，") == true)
        waitFor("BackButton").tap()
        removePanel()
    }

    func testHealthySummaryIncludesVisibleCount() {
        launchUnconfigured()
        enter("healthy.test", into: "address")
        waitFor("connect").tap()
        let status = waitFor("fleetStatus")
        XCTAssertEqual(status.label, "7 台全部在线")
        // An icon-only label can still report the entire string to VoiceOver.
        XCTAssertGreaterThan(status.frame.width, status.frame.height)
        XCTAssertFalse(element("attentionFilter").exists)
        XCTAssertFalse(element("offlineFilter").exists)
        removePanel()
    }

    func testEmptyPanelAndFailedChange() {
        launchUnconfigured()
        enter("empty.test", into: "address")
        waitFor("connect").tap()
        waitFor("还没有服务器")
        waitFor("settings").tap()
        enter("?invalid=1", into: "address")
        // A query string is not a valid panel address.
        waitFor("savePanel").tap()
        waitFor("connectionIssue")
        app.terminate()
        app.launch()
        waitFor("还没有服务器")
        removePanel()
    }
}
