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

    private func removePanel(back levels: Int = 0) {
        for _ in 0..<levels { waitFor("BackButton").tap() }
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

    private func showStatistics(_ option: String) {
        waitFor("statistics").tap()
        waitFor(option).tap()
    }

    private func choosePeriod(_ title: String, publicAccess: Bool = true) {
        waitFor("period").tap()
        waitFor(title)
        if publicAccess { XCTAssertFalse(element("7 天").exists) }
        element(title).tap()
        XCTAssertEqual(waitFor("period").value as? String, title)
    }

    func testHomeLeadsDirectlyToReadingsAndSynchronizedHistory() {
        launchUnconfigured()
        enter("fleet.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("allNodes").label, "6 台全部在线")
        let traffic = waitFor("homeTraffic").label
        for label in ["675", "KB/s", "10.6", "MB/s", "662", "GB"] {
            XCTAssertTrue(traffic.contains(label))
        }
        let leader = waitFor("flowInsight").label
        XCTAssertTrue(leader.contains("西部存储") && leader.contains("92%"))
        XCTAssertTrue(waitFor("risingLatency").label.contains("1 台"))
        for id in 0...2 { XCTAssertTrue(waitFor("server-node-" + String(id)).isHittable) }
        let osaka = element("server-node-1")
        XCTAssertTrue((osaka.value as? String)?.contains("延迟升至 154 ms") == true)
        osaka.tap()
        let cpu = waitFor("metric-CPU")
        let download = waitFor("metric-下载")
        let line = waitFor("route-ct")
        XCTAssertTrue(line.isHittable)
        XCTAssertTrue((line.value as? String)?.contains("延迟升高") == true)
        XCTAssertTrue((element("metric-磁盘").value as? String)?.contains("可用 71.2 GB") == true)
        cpu.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 1.65)).tap()
        waitFor("cursorTime")
        XCTAssertFalse((cpu.value as? String)?.hasPrefix("3%，") == true)
        XCTAssertFalse((download.value as? String)?.hasPrefix("50.8 KB/s") == true)
        XCTAssertFalse((line.value as? String)?.contains("延迟升高") == true)
        waitFor("resumeLive").tap()
        XCTAssertTrue((cpu.value as? String)?.hasPrefix("3%，") == true)
        XCTAssertTrue((line.value as? String)?.contains("154 ms") == true)
        waitFor("BackButton").tap()
        waitFor("flowInsight").tap()
        XCTAssertTrue((waitFor("metric-上传").value as? String)?.contains("9.77 MB/s") == true)
        removePanel(back: 1)
    }

    func testHomeSearchSurvivesOpeningServer() {
        launchUnconfigured()
        enter("fleet.test", into: "address")
        waitFor("connect").tap()
        waitFor("searchServers").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Osaka")
        waitFor("找到 1 台")
        XCTAssertFalse(element("server-node-0").exists)
        waitFor("server-node-1").tap()
        waitFor("metric-CPU")
        waitFor("BackButton").tap()
        waitFor("找到 1 台")
        XCTAssertEqual(field.value as? String, "Osaka")
        waitFor("关闭").tap()
        waitFor("server-node-0")
        XCTAssertEqual(waitFor("allNodes").label, "6 台全部在线")
        removePanel()
    }

    func testAppAppearanceFollowsChoiceAcrossLaunchAndPanelRemoval() {
        launchUnconfigured()
        waitFor("welcomeAppearance").tap()
        waitFor("深色").tap()
        app.terminate()
        app.launch()
        XCTAssertEqual(waitFor("welcomeAppearance").value as? String, "深色")
        enter("one.test", into: "address")
        waitFor("connect").tap()
        waitFor("settings").tap()
        XCTAssertTrue(waitFor("深色").isSelected)
        waitFor("浅色").tap()
        XCTAssertTrue(waitFor("浅色").isSelected)
        XCTAssertFalse(element("savePanel").exists)
        waitFor("closeSettings").tap()
        XCTAssertTrue(waitFor("server-node-0").isHittable)
        app.terminate()
        app.launch()
        waitFor("settings").tap()
        XCTAssertTrue(waitFor("浅色").isSelected)
        waitFor("closeSettings").tap()
        removePanel()
        XCTAssertEqual(waitFor("welcomeAppearance").value as? String, "浅色")
        element("welcomeAppearance").tap()
        waitFor("跟随系统").tap()
        XCTAssertEqual(waitFor("welcomeAppearance").value as? String, "跟随系统")
    }

    func testPublicPanelAndPinnedServer() {
        launchUnconfigured()
        enter("pulse.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("offlineFilter").label, "1 台离线")
        XCTAssertEqual(waitFor("attentionFilter").label, "1 台需关注")
        waitFor("allNodes").tap()
        waitFor("sort-default")
        let overview = waitFor("server-node-0").value as? String ?? ""
        for label in ["CPU", "内存", "磁盘", "下载", "上传", "电信延迟", "联通延迟"] {
            XCTAssertTrue(overview.contains(label), "Missing \(label) in \(overview)")
        }
        XCTAssertLessThan(element("server-node-2").frame.minY, element("server-node-3").frame.minY)
        XCTAssertLessThan(element("server-node-3").frame.minY, element("server-node-0").frame.minY)
        waitFor("需关注").tap()
        XCTAssertTrue((waitFor("server-node-3").value as? String)?.contains("电信丢包率 8%") == true)
        XCTAssertFalse(element("server-node-0").exists)
        XCTAssertFalse(element("server-node-2").exists)
        waitFor("离线").tap()
        XCTAssertTrue(waitFor("server-node-2").label.contains("离线"))
        XCTAssertFalse(element("server-node-0").exists)
        waitFor("全部").tap()
        waitFor("server-node-1").tap()
        waitFor("pin").tap()
        XCTAssertEqual(waitFor("pin").label, "取消置顶")
        for name in ["CPU", "内存", "磁盘", "下载", "上传"] {
            XCTAssertTrue(waitFor("metric-" + name).isHittable)
        }
        let route = waitFor("route-ct")
        XCTAssertTrue(route.isHittable)
        XCTAssertTrue(route.label.contains("电信"))
        XCTAssertTrue((route.value as? String)?.contains("延迟 58 ms，丢包 0%") == true)
        choosePeriod("6 小时")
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
        waitFor("allNodes").tap()
        waitFor("sort-default")
        XCTAssertTrue(waitFor("server-node-1").label.contains("置顶"))
        XCTAssertLessThan(element("server-node-1").frame.minY, element("server-node-0").frame.minY)
        removePanel(back: 1)
    }

    func testReadOnlyPasswordAndHistory() async {
        launchUnconfigured()
        enter("private.test", into: "address")
        waitFor("connect").tap()
        XCTAssertTrue(waitFor("connectionIssue").label.contains("App 口令"))
        enter("sample", into: "password")
        waitFor("connect").tap()
        waitFor("allNodes")
        let later = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["以后"]
        if later.waitForExistence(timeout: 3) { later.tap() }
        app.terminate()
        app.launch()
        waitFor("allNodes").tap()
        waitFor("sort-default")
        waitFor("server-node-0").tap()
        choosePeriod("7 天", publicAccess: false)
        let menu = waitFor("period")
        let initialMenuFrame = menu.frame
        waitFor("route-ct").tap()
        waitFor("metric-电信延迟")
        XCTAssertTrue(waitFor("peak-电信延迟").exists)
        // The charts exist before the automatic scroll folds the large title.
        // Resolve the tap target only once the toolbar has moved above its old frame.
        let collapsed = XCTNSPredicateExpectation(predicate: NSPredicate { object, _ in
            guard let menu = object as? XCUIElement else { return false }
            let frame = menu.frame
            return !frame.isEmpty && frame.maxY <= initialMenuFrame.minY
        }, object: menu)
        await fulfillment(of: [collapsed], timeout: 15)
        let details = waitFor("distribution-电信延迟")
        XCTAssertTrue(details.isHittable)
        details.tap()
        XCTAssertTrue(waitFor("latencyDistribution").label.contains("P95"))
        waitFor("metric-电信丢包率")
        XCTAssertTrue(waitFor("peak-电信丢包率").exists)
        XCTAssertTrue(element("peak-电信延迟").exists)
        waitFor("peak-电信丢包率").tap()
        XCTAssertTrue(waitFor("cursorTime").exists)
        XCTAssertTrue((element("metric-电信丢包率").value as? String)?.hasPrefix("8%，") == true)
        waitFor("metric-电信丢包率").tap()
        XCTAssertFalse(element("peak-电信丢包率").exists)
        XCTAssertTrue(element("peak-电信延迟").exists)
        waitFor("resumeLive").tap()
        XCTAssertEqual(waitFor("period").value as? String, "7 天")
        waitFor("BackButton").tap()
        removePanel(back: 1)
        app.terminate()
        app.launch()
        XCTAssertFalse(waitFor("connect").isEnabled)
    }

    func testLivePacketLossAndPeriodChange() {
        launchUnconfigured()
        enter("live.test", into: "address")
        waitFor("connect").tap()
        waitFor("attentionFilter").tap()
        waitFor("sort-default")
        XCTAssertTrue(waitFor("需关注").isSelected)
        waitFor("server-node-1").tap()
        let first = waitFor("route-node_1")
        XCTAssertTrue(first.label.contains("华北多线接入节点"))
        XCTAssertTrue((first.value as? String)?.contains("全丢包，丢包 100%") == true)
        XCTAssertLessThan(first.frame.minY, waitFor("route-ct").frame.minY)
        first.tap()
        let delay = waitFor("metric-华北多线接入节点延迟")
        let loss = waitFor("metric-华北多线接入节点丢包率")
        XCTAssertTrue((delay.value as? String)?.hasPrefix("全丢包") == true)
        XCTAssertTrue((loss.value as? String)?.hasPrefix("100%") == true)
        XCTAssertTrue(loss.isHittable)
        XCTAssertLessThan(loss.frame.minY, waitFor("route-ct").frame.minY)
        first.tap()
        waitFor("metric-下载").tap()
        waitFor("peak-下载").tap()
        let time = waitFor("cursorTime").label
        waitFor("metric-CPU").tap()
        waitFor("peak-CPU")
        XCTAssertEqual(waitFor("cursorTime").label, time)
        XCTAssertTrue((element("metric-CPU").value as? String)?.hasPrefix("76%，") == true)
        choosePeriod("24 小时")
        XCTAssertFalse(element("cursorTime").exists)
        XCTAssertTrue((waitFor("metric-CPU").value as? String)?.hasPrefix("95.2%，") == true)
        waitFor("BackButton").tap()
        removePanel(back: 1)
    }

    func testHealthySummaryIncludesVisibleCount() {
        launchUnconfigured()
        enter("healthy.test", into: "address")
        waitFor("connect").tap()
        let status = waitFor("allNodes")
        XCTAssertEqual(status.label, "7 台全部在线")
        // An icon-only label can still report the entire string to VoiceOver.
        XCTAssertGreaterThan(status.frame.width, status.frame.height)
        XCTAssertFalse(element("attentionFilter").exists)
        XCTAssertFalse(element("offlineFilter").exists)
        removePanel()
    }

    func testClusterScopeAndNodeOrder() {
        launchUnconfigured()
        enter("pulse.test", into: "address")
        waitFor("connect").tap()
        waitFor("scope").tap()
        waitFor("存储").tap()
        XCTAssertEqual(waitFor("allNodes").label, "2 台全部在线")
        XCTAssertTrue(waitFor("outsideIssues").label.contains("2 台"))
        waitFor("allNodes").tap()
        waitFor("sort-default")
        waitFor("server-node-4")
        XCTAssertFalse(element("server-node-0").exists)
        waitFor("BackButton").tap()
        waitFor("outsideIssues").tap()
        waitFor("offlineFilter").tap()
        waitFor("sort-default")
        XCTAssertTrue(waitFor("离线").isSelected)
        waitFor("server-node-2")
        XCTAssertFalse(element("server-node-0").exists)
        waitFor("全部").tap()
        waitFor("sort-CPU").tap()
        XCTAssertLessThan(waitFor("server-node-3").frame.minY, waitFor("server-node-0").frame.minY)
        XCTAssertLessThan(element("server-node-0").frame.minY, element("server-node-2").frame.minY)
        waitFor("sort-default").tap()
        XCTAssertLessThan(waitFor("server-node-2").frame.minY, element("server-node-3").frame.minY)
        removePanel(back: 1)
    }

    func testCapacityAndActivity() {
        launchUnconfigured()
        enter("fleet.test", into: "address")
        waitFor("connect").tap()
        showStatistics("resources")
        XCTAssertTrue(waitFor("capacity-CPU").label.contains("14.8%"))
        XCTAssertTrue(waitFor("capacity-内存").label.contains("35.9%"))
        XCTAssertTrue(waitFor("capacity-磁盘").label.contains("48.9%"))
        waitFor("compareNode").tap()
        waitFor("西部存储").tap()
        for name in ["CPU", "内存", "磁盘"] {
            XCTAssertTrue((waitFor("capacity-" + name).value as? String)?.contains("西部存储") == true)
        }
        waitFor("capacity-磁盘").tap()
        XCTAssertTrue(waitFor("usage-node-4").label.contains("430 GB"))
        let io = waitFor("disk-summary")
        XCTAssertTrue(io.label.contains("1060 次/秒"))
        waitFor("usageOrder").tap()
        waitFor("等待最长").tap()
        XCTAssertTrue(waitFor("usage-node-1").label.contains("17.25 ms"))
        XCTAssertLessThan(element("usage-node-1").frame.minY, element("usage-node-4").frame.minY)
        waitFor("BackButton").tap()
        XCTAssertTrue(waitFor("traffic").label.contains("92%"))
        waitFor("traffic").tap()
        XCTAssertTrue(waitFor("network-node-4").label.contains("92"))
        waitFor("networkOrder").tap()
        waitFor("下载占比").tap()
        XCTAssertTrue(waitFor("network-node-5").label.contains("31.9%"))
        waitFor("networkOrder").tap()
        waitFor("TCP 连接").tap()
        XCTAssertTrue(waitFor("network-node-3").label.contains("TCP 774"))
        waitFor("BackButton").tap()
        removePanel(back: 1)
    }

    func testLastIntervalIsSeparateFromLive() {
        launchUnconfigured()
        enter("forty.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("allNodes").label, "37/40 台在线")
        showStatistics("showLines")
        XCTAssertTrue(waitFor("lossCoverage").label.contains("4/111"))
        XCTAssertTrue(waitFor("lastLossCount").label.contains("12 条丢包"))
        let group = waitFor("group-cu").value as? String ?? ""
        XCTAssertTrue(group.contains("2/25 台") && group.contains("4 台全丢包"))
        waitFor("lossTimeline").coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: 0.5)).tap()
        waitFor("lineTime")
        XCTAssertTrue(waitFor("lossCoverage").label.contains("12/111"))
        waitFor("lineLive").tap()
        XCTAssertTrue(waitFor("lossCoverage").label.contains("4/111"))
        removePanel(back: 1)
    }

    func testLineSurveyPreservesTheSample() {
        launchUnconfigured()
        enter("fleet.test", into: "address")
        waitFor("connect").tap()
        showStatistics("resources")
        let summary = waitFor("lineSummary")
        XCTAssertTrue(summary.label.contains("延迟升高"))
        summary.tap()
        XCTAssertTrue(waitFor("lossCoverage").label.contains("0/18"))
        XCTAssertTrue(waitFor("line-node-1-ct").label.contains("154"))
        let time = waitFor("lossTimeline")
        time.coordinate(withNormalizedOffset: CGVector(dx: 0.475, dy: 0.5)).tap()
        let stamp = waitFor("lineTime").label
        XCTAssertTrue(element("lossCoverage").label.contains("3/18"))
        XCTAssertTrue((element("group-ct").value as? String)?.contains("3/3 台") == true)
        XCTAssertTrue(waitFor("该段 3 台丢包 · 1 组线路").exists)
        let line = waitFor("line-node-1-ct")
        XCTAssertTrue(line.label.contains("91") && line.label.contains("8%"))
        line.tap()
        let sample = waitFor("originalSample")
        XCTAssertTrue(sample.label.contains(stamp) && sample.label.contains("8%"))
        waitFor("cursorTime")
        waitFor("BackButton").tap()
        waitFor("按节点").tap()
        XCTAssertEqual(waitFor("lineTime").label, stamp)
        XCTAssertTrue((waitFor("group-node-node-1").value as? String)?.contains("1/3 条") == true)
        XCTAssertTrue(waitFor("line-node-1-ct").label.contains("华东电信骨干线路"))
        waitFor("按线路").tap()
        XCTAssertTrue(waitFor("line-node-1-ct").label.contains("Osaka"))
        waitFor("lineLive").tap()
        XCTAssertTrue(waitFor("lossCoverage").label.contains("0/18"))
        removePanel(back: 2)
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
