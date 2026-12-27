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
        if !element("settings").exists { tab("总览") }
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
        // A failed run can leave a combined workspace in the test Keychain.
        while element("settings").waitForExistence(timeout: 3) {
            waitFor("settings").tap()
            let profile = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editPanel-'")).firstMatch
            if profile.exists { profile.tap() }
            waitFor("移除面板").tap()
            waitFor("移除").tap()
            if element("connect").waitForExistence(timeout: 2) { break }
        }
        XCTAssertFalse(waitFor("connect").isEnabled)
    }

    private func tab(_ title: String) {
        let button = app.tabBars.buttons[title]
        if !button.exists && !button.waitForExistence(timeout: 3) {
            // Minimized tabs expand from the leading edge of the safe area.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.94)).tap()
        }
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func section(_ title: String) {
        waitFor("compareSections").tap()
        let action = app.buttons[title].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 8))
        action.tap()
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
        cpu.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 1.42)).tap()
        waitFor("cursorTime")
        XCTAssertFalse((cpu.value as? String)?.hasPrefix("3%，") == true)
        XCTAssertFalse((download.value as? String)?.hasPrefix("50.8 KB/s") == true)
        XCTAssertFalse((line.value as? String)?.contains("延迟升高") == true)
        waitFor("resumeLive").tap()
        XCTAssertTrue((cpu.value as? String)?.hasPrefix("3%，") == true)
        XCTAssertTrue((line.value as? String)?.contains("154 ms") == true)
        waitFor("BackButton").tap()
        waitFor("homeTraffic").tap()
        let leader = waitFor("flowInsight").label
        XCTAssertTrue(leader.contains("西部存储") && leader.contains("92%"))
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

    func testRepositoryThemeAndPairedServerNavigation() {
        launchUnconfigured()
        waitFor("welcomeAppearance").tap()
        waitFor("themeMenu").tap()
        waitFor("theme-Pulse").tap()
        waitFor("themeApply").tap()
        waitFor("themeClose").tap()
        enter("fleet.test", into: "address")
        waitFor("connect").tap()
        waitFor("settings").tap()
        waitFor("themeEditor").tap()
        let importY = waitFor("themeRepository").frame.midY
        enter("github.test/lab/orbit", into: "themeRepository")
        waitFor("themeFetch").tap()
        let custom = "theme-custom-折光"
        let imported = waitFor(custom)
        XCTAssertFalse(imported.isSelected)
        XCTAssertTrue(waitFor("theme-Pulse").isSelected)
        XCTAssertEqual(waitFor("themeRepository").frame.midY, importY, accuracy: 1)
        imported.tap()
        waitFor("themeMetrics")
        waitFor("themePreviewAppearance").tap()
        XCTAssertEqual(waitFor("themePreviewAppearance").label, "预览浅色")
        waitFor("数字").tap()
        waitFor("themeSave")
        waitFor("BackButton").tap()
        XCTAssertEqual(waitFor(custom).value as? String, "双列 · 圆环")
        XCTAssertTrue(waitFor("theme-Pulse").isSelected)
        waitFor("themeUse-custom-折光").tap()
        XCTAssertTrue(waitFor(custom).isSelected)
        waitFor("themeUndo").tap()
        XCTAssertTrue(waitFor("theme-Pulse").isSelected)
        XCTAssertEqual(waitFor("themeRepository").frame.midY, importY, accuracy: 1)
        waitFor("themeMore-custom-折光").tap()
        waitFor("themeDelete").tap()
        waitFor("themeConfirmDelete").tap()
        XCTAssertTrue(imported.waitForNonExistence(timeout: 5))
        enter("github.test/lab/collection", into: "themeRepository")
        waitFor("themeFetch").tap()
        waitFor("岛屿")
        waitFor("折光").tap()
        XCTAssertFalse(waitFor(custom).isSelected)
        waitFor(custom).tap()
        waitFor("themeApply").tap()
        XCTAssertTrue(waitFor(custom).isSelected)
        app.terminate()
        app.launch()
        let left = waitFor("server-node-0")
        let right = waitFor("server-node-1")
        XCTAssertLessThan(left.frame.midX, right.frame.midX)
        XCTAssertEqual(left.frame.minY, right.frame.minY, accuracy: 2)
        right.tap()
        waitFor("metric-CPU")
        XCTAssertTrue(waitFor("reportStatus").label.contains("1 条线路延迟升高"))
        XCTAssertTrue((waitFor("route-ct").value as? String)?.contains("154 ms") == true)
        waitFor("BackButton").tap()
        waitFor("settings")
        left.tap()
        XCTAssertTrue((waitFor("metric-CPU").value as? String)?.hasPrefix("71%") == true)
        waitFor("BackButton").tap()
        waitFor("settings").tap()
        waitFor("themeEditor").tap()
        enter("github.test/lab/invalid", into: "themeRepository")
        waitFor("themeFetch").tap()
        waitFor("themeRepositoryError")
        XCTAssertTrue(waitFor(custom).isSelected)
        waitFor(custom).tap()
        waitFor("themeMetrics")
        waitFor("BackButton").tap()
        waitFor("theme-Pulse").tap()
        waitFor("themeApply").tap()
        XCTAssertTrue(waitFor("theme-Pulse").isSelected)
        waitFor("BackButton").tap()
        waitFor("closeSettings").tap()
        XCTAssertLessThan(waitFor("server-node-0").frame.minY, waitFor("server-node-1").frame.minY)
        removePanel()
    }

    func testThemeLibrarySaveExportDeleteAndRestore() {
        launchUnconfigured()
        waitFor("welcomeAppearance").tap()
        waitFor("themeMenu").tap()
        if !waitFor("theme-Pulse").isSelected { waitFor("themeUse-Pulse").tap() }
        enter("github.test/lab/orbit", into: "themeRepository")
        waitFor("themeFetch").tap()
        let custom = "theme-custom-折光"
        waitFor(custom).tap()
        waitFor("数字").tap()
        waitFor("themeSave").tap()
        XCTAssertTrue(waitFor("theme-Pulse").isSelected)
        XCTAssertEqual(waitFor(custom).value as? String, "双列 · 数字")
        app.terminate()
        app.launch()
        waitFor("welcomeAppearance").tap()
        waitFor("themeMenu").tap()
        XCTAssertEqual(waitFor(custom).value as? String, "双列 · 数字")
        XCTAssertTrue(waitFor("theme-Pulse").isSelected)
        waitFor("themeMore-custom-折光").tap()
        waitFor("themeExport").tap()
        waitFor("存入 Pulse 文件夹").tap()
        XCTAssertTrue(waitFor("themeShare").label.contains("折光"))
        waitFor("themeUse-custom-折光").tap()
        waitFor("themeMore-custom-折光").tap()
        waitFor("themeDelete").tap()
        waitFor("取消").tap()
        XCTAssertTrue(waitFor(custom).isSelected)
        waitFor("themeMore-custom-折光").tap()
        waitFor("themeDelete").tap()
        waitFor("themeConfirmDelete").tap()
        XCTAssertTrue(element(custom).waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitFor("theme-Pulse").isSelected)
        XCTAssertTrue(waitFor("themeShare").exists)
        waitFor("themeClose").tap()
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
        XCTAssertTrue((route.value as? String)?.contains("延迟 58 ms，丢包率 0%") == true)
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
        removePanel()
    }

    func testDeniedPanelWaitsForExplicitRetry() {
        launchUnconfigured()
        enter("revoke.test", into: "address")
        waitFor("connect").tap()
        waitFor("面板访问受限")
        let retry = waitFor("重试")
        // Two simulated polling intervals pass without sending a third request.
        XCTAssertFalse(element("allNodes").waitForExistence(timeout: 5))
        XCTAssertFalse(element("server-node-0").exists)
        retry.tap()
        waitFor("allNodes")
        removePanel()
    }

    func testPrivatePanelUserAgentAndFailedEdit() {
        launchUnconfigured()
        enter("gate.test", into: "address")
        waitFor("connect").tap()
        XCTAssertTrue(waitFor("connectionIssue").label.contains("Cloudflare"))
        waitFor("agentOptions").tap()
        enter("bad!value", into: "userAgent")
        waitFor("applyAgent").tap()
        waitFor("agentIssue")
        waitFor("resetAgent").tap()
        enter("Pulse-Test/1.0", into: "userAgent")
        waitFor("applyAgent").tap()
        XCTAssertEqual(waitFor("agentOptions").value as? String, "自定义")
        waitFor("connect").tap()
        XCTAssertTrue(waitFor("connectionIssue").label.contains("App 口令"))
        enter("sample", into: "password")
        waitFor("connect").tap()
        waitFor("allNodes")
        app.terminate()
        app.launch()
        waitFor("server-node-0").tap()
        choosePeriod("7 天", publicAccess: false)
        waitFor("route-ct")
        waitFor("BackButton").tap()
        waitFor("settings").tap()
        waitFor("agentOptions").tap()
        XCTAssertEqual(waitFor("userAgent").value as? String, "Pulse-Test/1.0")
        waitFor("resetAgent").tap()
        waitFor("applyAgent").tap()
        waitFor("savePanel").tap()
        XCTAssertTrue(waitFor("connectionIssue").label.contains("Cloudflare"))
        waitFor("closeSettings").tap()
        waitFor("settings").tap()
        XCTAssertEqual(waitFor("agentOptions").value as? String, "自定义")
        enter("/other", into: "address")
        XCTAssertEqual(waitFor("agentOptions").value as? String, "默认")
        XCTAssertEqual(waitFor("password").value as? String, "")
        waitFor("closeSettings").tap()
        removePanel()
        XCTAssertEqual(waitFor("agentOptions").value as? String, "默认")
    }

    private let teamNodePrefix = "00000000-0000-4000-8000-00000000000"

    private func changeSwitchAndSave(_ id: String, to enabled: Bool) {
        let control = waitFor(id)
        XCTAssertEqual(control.value as? String, enabled ? "0" : "1")
        // The accessibility frame spans the entire form row. Touch the switch itself.
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.865, dy: 0.5)).tap()
        XCTAssertEqual(control.value as? String, enabled ? "1" : "0")
        let save = waitFor("adminSave")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(control.waitForNonExistence(timeout: 10))
    }

    private func declinePasswordSave() {
        let service = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        // On a cold launch the system service can enter the foreground before
        // the save-password sheet exposes its buttons to accessibility.
        guard service.wait(for: .runningForeground, timeout: 4) else { return }
        let later = service.buttons["以后"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 15))
        later.tap()
        XCTAssertTrue(later.waitForNonExistence(timeout: 10))
    }

    private func signIn() {
        waitFor("loginPanel").tap()
        enter("operator", into: "loginName")
        enter("sample", into: "loginPassword")
        waitFor("signIn").tap()
        XCTAssertTrue(app.tabBars.buttons["管理"].waitForExistence(timeout: 15))
        XCTAssertEqual(waitFor("allNodes").label, "3/4 台在线")
        XCTAssertTrue(waitFor("homePlans").label.contains("内部备份"))
    }

    private func signOut() {
        waitFor("settings").tap()
        waitFor("currentAccount")
        waitFor("logout").tap()
        waitFor("confirmLogout").tap()
        XCTAssertTrue(app.tabBars.buttons["管理"].waitForNonExistence(timeout: 10))
    }

    func testCombinedPanelsRestorePinsAndReadFromTheRightServer() {
        launchUnconfigured()
        enter("komari.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("allNodes").label, "2 台全部在线")
        waitFor("server-node-0").tap()
        XCTAssertTrue(waitFor("planShortcut").label.contains("247 GB"))
        XCTAssertEqual(waitFor("route-task_7").label, "广州联通")
        for metric in ["CPU", "内存", "磁盘"] {
            XCTAssertTrue(app.buttons["metric-" + metric].waitForExistence(timeout: 15))
        }
        waitFor("pin").tap()
        waitFor("BackButton").tap()
        waitFor("panelSwitcher").tap()
        waitFor("addPanel").tap()
        enter("hub.test", into: "address")
        waitFor("connect").tap()
        waitFor("server-1")
        XCTAssertTrue(waitFor("homePlans").label.contains("318 GB"))
        XCTAssertTrue(waitFor("homeTraffic").label.contains("550 GB"))
        waitFor("panelSwitcher").tap()
        waitFor("showAllPanels").tap()
        XCTAssertTrue(waitFor("server-0:node-0").label.contains("置顶"))
        XCTAssertTrue(waitFor("server-1:1").label.contains("hub.test"))
        XCTAssertEqual(waitFor("allNodes").label, "3/4 台在线")
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(waitFor("server-0:node-0").label.contains("置顶"))
        waitFor("server-1:1").tap()
        XCTAssertEqual(waitFor("pin").label, "置顶")
        XCTAssertTrue(waitFor("planShortcut").label.contains("318 GB"))
        XCTAssertEqual(waitFor("route-task_7").value as? String, "延迟 30 ms，区间丢包率 5%")
        choosePeriod("7 天", publicAccess: false)
        XCTAssertEqual(waitFor("route-task_7").value as? String, "延迟 30 ms，区间丢包率 1.7%")
        waitFor("BackButton").tap()
        waitFor("settings").tap()
        waitFor("editPanel-hub.test").tap()
        waitFor("移除面板").tap()
        waitFor("移除").tap()
        XCTAssertTrue(waitFor("server-node-0").label.contains("置顶"))
        removePanel()
    }

    func testPrivateHubUsesEmergencyPasswordAndRevokesPrivateReadings() {
        launchUnconfigured()
        enter("hub-lock.test", into: "address")
        waitFor("connect").tap()
        enter("sample", into: "loginPassword")
        XCTAssertFalse(element("loginName").exists)
        waitFor("signIn").tap()
        waitFor("server-3")
        declinePasswordSave()
        tab("管理")
        waitFor("providerSite")
        XCTAssertFalse(element("cloudUsage").exists)
        waitFor("manage-1").tap()
        enter("LAB", into: "editNodeGroup")
        waitFor("adminSave").tap()
        waitFor("manage-1")
        tab("总览")
        XCTAssertTrue(waitFor("server-1").label.contains("LAB"))
        signOut()
        waitFor("面板访问受限")
        XCTAssertFalse(element("server-3").exists)
        removePanel()
    }

    func testNezhaPublicMonitoringAndLatency() {
        launchUnconfigured()
        enter("nezha.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("allNodes").label, "5/6 台在线")
        XCTAssertFalse(element("server-7").exists)
        waitFor("server-1").tap()
        waitFor("metric-CPU")
        let route = waitFor("route-task_10")
        XCTAssertEqual(route.label, "上海电信")
        XCTAssertFalse((route.value as? String ?? "").contains("丢包"))
        route.tap()
        XCTAssertFalse(element("latencyDistribution").exists)
        choosePeriod("6 小时")
        XCTAssertTrue(waitFor("latencyDistribution").label.contains("P95"))
        waitFor("planShortcut").tap()
        XCTAssertTrue(waitFor("balance").label.contains("剩余 183 GB"))
        XCTAssertTrue(waitFor("trafficCycle").label.contains("面板周期流量规则"))
        waitFor("BackButton").tap()
        tab("线路")
        waitFor("latencyCoverage")
        waitFor("line-1-task_10")
        XCTAssertFalse(element("lossCoverage").exists)
        tab("总览")
        removePanel()
    }

    func testNezhaPrivateAccessIsReadOnly() {
        launchUnconfigured()
        enter("nz-lock.test", into: "address")
        waitFor("connect").tap()
        waitFor("查看密码").tap()
        enter("sample", into: "loginPassword")
        waitFor("signIn").tap()
        XCTAssertEqual(waitFor("allNodes").label, "6/7 台在线")
        declinePasswordSave()
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        signOut()
        waitFor("面板访问受限")
        XCTAssertFalse(element("server-7").exists)
        waitFor("登录面板").tap()
        enter("sample", into: "loginPassword")
        waitFor("signIn").tap()
        XCTAssertEqual(waitFor("allNodes").label, "6/7 台在线")
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        removePanel()
    }

    func testLiteAutoIdentificationAndTraffic() {
        launchUnconfigured()
        enter("lite.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("allNodes").label, "5/6 台在线")
        XCTAssertFalse(element("server-node-6").exists)
        waitFor("server-node-0").tap()
        waitFor("metric-CPU")
        XCTAssertEqual(waitFor("route-task_7").label, "广州联通")
        waitFor("planShortcut").tap()
        waitFor("liteReset")
        waitFor("liteResidual")
        waitFor("BackButton").tap()
        tab("线路")
        waitFor("line-node-0-task_7")
        tab("总览")
        removePanel()
    }

    func testLitePrivatePanelEditsBaseAllowanceOnly() {
        launchUnconfigured()
        enter("lite-lock.test", into: "address")
        waitFor("loginPanel").tap()
        enter("Tester", into: "loginName")
        enter("sample", into: "loginPassword")
        waitFor("signIn").tap()
        XCTAssertTrue(waitFor("loginError").label.contains("两步验证"))
        enter("111111", into: "loginCode")
        waitFor("signIn").tap()
        XCTAssertEqual(waitFor("allNodes").label, "6/7 台在线")
        declinePasswordSave()
        tab("管理")
        waitFor("manage-node-0").tap()
        // The dashboard includes an extra 100 GB supplied by a traffic pack.
        XCTAssertEqual(waitFor("editNodeLimit").value as? String, "400")
        waitFor("adminCancel").tap()
        tab("总览")
        signOut()
        waitFor("面板访问受限")
        XCTAssertFalse(element("server-node-0").exists)
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        removePanel()
    }

    func testKomariSecondFactorAndReadOnlyAPIKey() {
        launchUnconfigured()
        enter("k-lock.test", into: "address")
        waitFor("loginPanel").tap()
        enter("Tester", into: "loginName")
        enter("sample", into: "loginPassword")
        waitFor("signIn").tap()
        XCTAssertTrue(waitFor("loginError").label.contains("两步验证"))
        enter("111111", into: "loginCode")
        waitFor("signIn").tap()
        waitFor("server-node-2")
        declinePasswordSave()
        tab("管理")
        waitFor("manage-node-2")
        waitFor("providerSite").tap()
        XCTAssertEqual(waitFor("siteName").value as? String, "星河网络")
        XCTAssertEqual(waitFor("publicAccess").value as? String, "0")
        waitFor("adminCancel").tap()
        tab("总览")
        signOut()
        waitFor("面板访问受限")
        waitFor("登录面板").tap()
        waitFor("API Key").tap()
        enter("sample-key", into: "loginPassword")
        waitFor("signIn").tap()
        waitFor("server-node-2")
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        removePanel()
    }

    func testVisitorAndAccountUseTheSameDashboard() {
        launchUnconfigured()
        enter("team.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("allNodes").label, "2/3 台在线")
        XCTAssertFalse(waitFor("homePlans").label.contains("内部备份"))
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        waitFor("settings").tap()
        signIn()
        app.terminate()
        app.launch()
        XCTAssertEqual(waitFor("allNodes").label, "3/4 台在线")
        XCTAssertTrue(app.tabBars.buttons["管理"].exists)
        waitFor("settings").tap()
        waitFor("currentAccount")
        enter("/other", into: "address")
        waitFor("loginPanel")
        XCTAssertFalse(element("currentAccount").exists)
        waitFor("closeSettings").tap()
        XCTAssertTrue(app.tabBars.buttons["管理"].waitForExistence(timeout: 10))
        waitFor("server-" + teamNodePrefix + "0").tap()
        choosePeriod("7 天", publicAccess: false)
        waitFor("route-ct")
        waitFor("BackButton").tap()
        signOut()
        XCTAssertEqual(waitFor("allNodes").label, "2/3 台在线")
        XCTAssertFalse(element("server-" + teamNodePrefix + "1").exists)
        XCTAssertFalse(waitFor("homePlans").label.contains("内部备份"))
        waitFor("server-" + teamNodePrefix + "0").tap()
        choosePeriod("6 小时")
        removePanel(back: 1)
    }

    func testPrivatePanelCanSignInDirectlyAndReturnToReadOnly() {
        launchUnconfigured()
        enter("office.test", into: "address")
        waitFor("connect").tap()
        XCTAssertTrue(waitFor("connectionIssue").label.contains("登录"))
        signIn()
        signOut()
        waitFor("面板访问受限")
        XCTAssertFalse(element("allNodes").exists)
        waitFor("settings").tap()
        enter("sample", into: "password")
        waitFor("savePanel").tap()
        XCTAssertEqual(waitFor("allNodes").label, "3/4 台在线")
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        declinePasswordSave()
        removePanel()
    }

    func testAdminMutationsReachMonitoringAndGuestViews() {
        launchUnconfigured()
        enter("team.test", into: "address")
        signIn()
        tab("管理")
        waitFor("adminServer-" + teamNodePrefix + "1")
        waitFor("cloudUsage").tap()
        XCTAssertTrue(waitFor("workersMeter").label.contains("28,470"))
        waitFor("BackButton").tap()
        waitFor("siteSettings").tap()
        waitFor("site-访问与展示").tap()
        changeSwitchAndSave("siteExpiry", to: false)
        waitFor("site-访问与展示")
        waitFor("BackButton").tap()
        waitFor("adminServer-" + teamNodePrefix + "0").tap()
        changeSwitchAndSave("nodeHidden", to: true)
        XCTAssertTrue(waitFor("adminServer-" + teamNodePrefix + "0").label.contains("已隐藏"))
        waitFor("adminAdd").tap()
        enter("NewNode", into: "nodeName")
        waitFor("adminSave").tap()
        waitFor("adminAdd")
        tab("总览")
        XCTAssertEqual(waitFor("allNodes").label, "3/5 台在线")
        let plans = waitFor("homePlans")
        XCTAssertFalse(plans.label.contains("最近到期"))
        plans.tap()
        XCTAssertEqual(waitFor("table-plan").label, "套餐流量")
        XCTAssertTrue(waitFor("sort-plan-剩余").isSelected)
        XCTAssertFalse(element("sort-plan-到期时间").exists)
        XCTAssertFalse(waitFor("plan-" + teamNodePrefix + "0").label.contains("到期"))
        tab("总览")
        signOut()
        XCTAssertEqual(waitFor("allNodes").label, "1/3 台在线")
        XCTAssertFalse(element("server-" + teamNodePrefix + "0").exists)
        XCTAssertFalse(element("server-" + teamNodePrefix + "1").exists)
        removePanel()
    }

    func testExpiredSessionRevokesManagementAndHiddenReadings() {
        launchUnconfigured()
        enter("expire.test", into: "address")
        signIn()
        tab("管理")
        waitFor("登录已过期")
        app.buttons["好"].firstMatch.tap()
        XCTAssertEqual(waitFor("allNodes").label, "2/3 台在线")
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        XCTAssertFalse(waitFor("homePlans").label.contains("内部备份"))
        app.terminate()
        app.launch()
        XCTAssertEqual(waitFor("allNodes").label, "2/3 台在线")
        XCTAssertFalse(app.tabBars.buttons["管理"].exists)
        removePanel()
    }

    func testReadOnlyPasswordAndHistory() {
        launchUnconfigured()
        enter("private.test", into: "address")
        waitFor("connect").tap()
        XCTAssertTrue(waitFor("connectionIssue").label.contains("App 口令"))
        enter("sample", into: "password")
        waitFor("connect").tap()
        waitFor("allNodes")
        declinePasswordSave()
        app.terminate()
        app.launch()
        waitFor("allNodes").tap()
        waitFor("sort-default")
        waitFor("server-node-0").tap()
        choosePeriod("7 天", publicAccess: false)
        let menu = waitFor("period")
        let initialMenuFrame = menu.frame
        waitFor("route-ct").tap()
        XCTAssertTrue(waitFor("latencyDistribution").label.contains("P95"))
        XCTAssertTrue(waitFor("peak-电信延迟").exists)
        let loss = waitFor("peak-电信丢包率")
        if !loss.isHittable { app.swipeUp() }
        loss.tap()
        waitFor("cursorTime")
        XCTAssertTrue((waitFor("route-ct").value as? String)?.contains("丢包率 8%") == true)
        XCTAssertEqual(menu.frame.minY, initialMenuFrame.minY, accuracy: 1)
        waitFor("resumeLive").tap()
        XCTAssertEqual(waitFor("period").value as? String, "7 天")
        waitFor("route-ct").tap()
        XCTAssertFalse(element("peak-电信丢包率").exists)
        XCTAssertFalse(element("peak-电信延迟").exists)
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
        // A live value is already visible while the history request is in flight.
        // Rows only become interactive once the corresponding plots are ready.
        XCTAssertTrue(app.buttons["route-node_1"].waitForExistence(timeout: 15))
        let first = waitFor("route-node_1")
        XCTAssertTrue(first.label.contains("华北多线接入节点"))
        XCTAssertTrue((first.value as? String)?.contains("全丢包，丢包率 100%") == true)
        for probe in ["ct", "cu", "node_1"] {
            XCTAssertTrue(waitFor("route-" + probe).isHittable)
        }
        first.tap()
        XCTAssertTrue(waitFor("peak-华北多线接入节点丢包率").exists)
        XCTAssertTrue(first.isSelected)
        first.tap()
        XCTAssertFalse(element("peak-华北多线接入节点丢包率").exists)
        if !element("metric-下载").isHittable { app.swipeDown() }
        waitFor("metric-下载").tap()
        waitFor("peak-下载").tap()
        let time = waitFor("cursorTime").label
        let cpu = waitFor("metric-CPU")
        if cpu.frame.minY < element("period").frame.maxY {
            app.swipeDown()
        }
        XCTAssertEqual(waitFor("cursorTime").label, time)
        XCTAssertGreaterThanOrEqual(cpu.frame.minY, element("period").frame.maxY)
        cpu.tap()
        waitFor("peak-CPU")
        XCTAssertEqual(waitFor("cursorTime").label, time)
        XCTAssertTrue((element("metric-CPU").value as? String)?.hasPrefix("76%，") == true)
        choosePeriod("24 小时")
        XCTAssertFalse(element("cursorTime").exists)
        XCTAssertTrue((waitFor("metric-CPU").value as? String)?.hasPrefix("95.2%，") == true)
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
        tab("总览")
        waitFor("outsideIssues").tap()
        waitFor("offlineFilter").tap()
        waitFor("sort-default")
        XCTAssertTrue(waitFor("离线").isSelected)
        waitFor("server-node-2")
        XCTAssertFalse(element("server-node-0").exists)
        waitFor("全部").tap()
        XCTAssertTrue(waitFor("全部").isSelected)
        waitFor("sort-CPU").tap()
        XCTAssertLessThan(waitFor("server-node-3").frame.minY, waitFor("server-node-0").frame.minY)
        XCTAssertLessThan(element("server-node-0").frame.minY, element("server-node-2").frame.minY)
        waitFor("sort-default").tap()
        XCTAssertLessThan(waitFor("server-node-2").frame.minY, element("server-node-3").frame.minY)
        removePanel()
    }

    func testComparisonJumpsFollowThemeOrder() {
        func useTheme(_ name: String) {
            waitFor("welcomeAppearance").tap()
            waitFor("themeMenu").tap()
            if !waitFor("theme-" + name).isSelected { waitFor("themeUse-" + name).tap() }
            waitFor("themeClose").tap()
        }

        func checkResources() {
            let title = waitFor("table-资源")
            XCTAssertGreaterThan(title.frame.minY, waitFor("compareSections").frame.maxY)
            XCTAssertLessThan(title.frame.maxY, app.frame.midY)
            XCTAssertTrue(waitFor("capacity-CPU").isHittable)
        }

        launchUnconfigured()
        useTheme("青屿") // Plans precede resources.
        enter("pulse.test", into: "address")
        waitFor("connect").tap()
        waitFor("allNodes").tap()
        checkResources()
        section("流量与到期")
        XCTAssertTrue(waitFor("全部").isHittable)
        XCTAssertTrue(waitFor("table-plan").isHittable)
        section("资源")
        checkResources()
        removePanel()

        // When the panel hides both plan columns, resources become the first visible section.
        enter("hidden-plans.test", into: "address")
        waitFor("connect").tap()
        waitFor("homeTraffic").tap()
        waitFor("table-network")
        section("资源")
        checkResources()
        XCTAssertTrue(waitFor("全部").isHittable)
        removePanel()
        useTheme("Pulse")
    }

    func testCapacityAndActivity() {
        launchUnconfigured()
        enter("fleet.test", into: "address")
        waitFor("connect").tap()
        waitFor("allNodes")
        tab("对比")
        XCTAssertTrue(waitFor("capacity-CPU").label.contains("14.8%"))
        XCTAssertTrue(waitFor("capacity-内存").label.contains("35.9%"))
        XCTAssertTrue(waitFor("capacity-磁盘").label.contains("48.9%"))
        waitFor("sort-磁盘").tap()
        XCTAssertLessThan(waitFor("server-node-4").frame.minY, waitFor("server-node-0").frame.minY)
        waitFor("capacity-磁盘").tap()
        XCTAssertTrue(waitFor("usage-node-4").label.contains("430 GB"))
        let io = waitFor("disk-summary")
        XCTAssertTrue(io.label.contains("1060 次/秒"))
        waitFor("usageOrder").tap()
        waitFor("等待最长").tap()
        XCTAssertTrue(waitFor("usage-node-1").label.contains("17.25 ms"))
        XCTAssertLessThan(element("usage-node-1").frame.minY, element("usage-node-4").frame.minY)
        waitFor("BackButton").tap()
        section("实时网速")
        XCTAssertTrue(waitFor("flowInsight").label.contains("92%"))
        XCTAssertTrue(waitFor("network-node-4").label.contains("92"))
        waitFor("sort-network-下载").tap()
        XCTAssertTrue(waitFor("network-node-5").label.contains("31.9%"))
        XCTAssertLessThan(element("network-node-5").frame.minY, element("network-node-4").frame.minY)
        section("连接与进程")
        XCTAssertTrue(waitFor("连接与进程-node-3").label.contains("TCP 774"))
        waitFor("sort-连接与进程-TCP").tap()
        XCTAssertLessThan(element("连接与进程-node-3").frame.minY, element("连接与进程-node-1").frame.minY)
        removePanel()
    }

    func testLastIntervalIsSeparateFromLive() {
        launchUnconfigured()
        enter("forty.test", into: "address")
        waitFor("connect").tap()
        XCTAssertEqual(waitFor("allNodes").label, "37/40 台在线")
        tab("线路")
        XCTAssertTrue(waitFor("lossCoverage").label.contains("4/111"))
        XCTAssertTrue(waitFor("lastLossCount").label.contains("12 条丢包"))
        XCTAssertTrue(element("lossCoverage").label.contains("4 台有丢包"))
        XCTAssertTrue(waitFor("lineServer-node-9").isHittable)
        waitFor("lossTimeline").coordinate(withNormalizedOffset: CGVector(dx: 0.975, dy: 0.5)).tap()
        waitFor("lineTime")
        XCTAssertTrue(waitFor("lossCoverage").label.contains("12/111"))
        waitFor("lineLive").tap()
        XCTAssertTrue(waitFor("lossCoverage").label.contains("4/111"))
        removePanel()
    }

    func testLineSurveyPreservesTheSample() {
        launchUnconfigured()
        enter("fleet.test", into: "address")
        waitFor("connect").tap()
        XCTAssertTrue(waitFor("risingLatency").label.contains("延迟升高"))
        tab("线路")
        XCTAssertTrue(waitFor("lossCoverage").label.contains("0/18"))
        XCTAssertTrue(waitFor("line-node-1-ct").label.contains("154"))
        let time = waitFor("lossTimeline")
        time.coordinate(withNormalizedOffset: CGVector(dx: 0.475, dy: 0.5)).tap()
        let stamp = waitFor("lineTime").label
        XCTAssertTrue(element("lossCoverage").label.contains("3/18"))
        XCTAssertTrue(element("lossCoverage").label.contains("3 台有丢包"))
        let line = waitFor("line-node-1-ct")
        XCTAssertTrue(line.label.contains("91") && line.label.contains("8%"))
        line.tap()
        let sample = waitFor("originalSample")
        XCTAssertTrue(sample.label.contains(stamp) && sample.label.contains("8%"))
        waitFor("cursorTime")
        XCTAssertTrue(waitFor("route-ct").isSelected)
        waitFor("BackButton").tap()
        XCTAssertEqual(waitFor("lineTime").label, stamp)
        XCTAssertTrue(waitFor("line-node-1-ct").label.contains("华东电信骨干线路"))
        XCTAssertTrue(waitFor("line-node-1-ct").label.contains("Osaka"))
        XCTAssertFalse(element("lineGrouping").exists)
        waitFor("lineLive").tap()
        XCTAssertTrue(waitFor("lossCoverage").label.contains("0/18"))
        removePanel()
    }

    func testExpiryAllowanceAndBillingDetails() {
        launchUnconfigured()
        enter("pulse.test", into: "address")
        waitFor("connect").tap()
        let plans = waitFor("homePlans")
        for value in ["剩余流量", "1.5 TB", "最近到期", "今天到期", "Frankfurt", "1 台流量超额", "1 台已过期"] {
            XCTAssertTrue(plans.label.contains(value), plans.label)
        }
        XCTAssertTrue((waitFor("server-node-3").value as? String)?.contains("剩余 54.6 GB") == true)
        XCTAssertTrue((waitFor("server-node-2").value as? String)?.contains("62 天后到期") == true)
        plans.tap()
        let title = waitFor("table-plan")
        XCTAssertGreaterThan(title.frame.minY, waitFor("compareSections").frame.maxY)
        let summary = waitFor("planTotals").label
        for value in ["498 GB", "总限额", "2 TB", "7 天内到期", "2 台", "已过期"] {
            XCTAssertTrue(summary.contains(value), summary)
        }
        XCTAssertLessThan(waitFor("plan-node-3").frame.minY, waitFor("plan-node-1").frame.minY)
        XCTAssertTrue(waitFor("plan-node-4").label.contains("已过期 2 天"))
        XCTAssertTrue(waitFor("plan-node-6").label.contains("205 天后到期"))
        XCTAssertTrue(waitFor("plan-node-2").label.contains("62 天后到期"))
        XCTAssertTrue(element("plan-node-1").label.contains("3 天后到期"))
        XCTAssertTrue(element("plan-node-1").label.contains("剩余 2.6 GB"))
        let top = title.frame.minY
        waitFor("sort-plan-已用").tap()
        waitFor("sort-plan-剩余").tap()
        XCTAssertEqual(title.frame.minY, top, accuracy: 1)
        XCTAssertLessThan(element("plan-node-4").frame.minY, element("plan-node-1").frame.minY)
        element("plan-node-6").tap()
        XCTAssertTrue(waitFor("planShortcut").label.contains("205 天后到期"))
        element("planShortcut").tap()
        XCTAssertTrue(waitFor("expiryDate").label.contains("205 天后到期"))
        waitFor("BackButton").tap()
        element("plan-node-3").tap()
        let plan = waitFor("planShortcut")
        XCTAssertTrue(plan.label.contains("剩余 54.6 GB") && plan.label.contains("今天到期"))
        plan.tap()
        XCTAssertTrue(waitFor("balance").label.contains("128 GB"))
        XCTAssertTrue(waitFor("expiryDate").isHittable)
        XCTAssertTrue(element("expiryDate").label.contains("今天到期"))
        XCTAssertEqual(waitFor("planDetails").value as? String, "已展开")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "上传与下载取较大值")).firstMatch.exists)
        waitFor("metric-进程").tap()
        XCTAssertTrue(waitFor("peak-进程").exists)
        removePanel(back: 1)
    }

    func testDateOnlyComparisonKeepsCountdownAndSkipsHiddenUsage() {
        launchUnconfigured()
        enter("dates.test", into: "address")
        waitFor("connect").tap()
        waitFor("homePlans").tap()
        XCTAssertEqual(waitFor("table-plan").label, "到期时间")
        XCTAssertTrue(waitFor("sort-plan-到期时间").isSelected)
        XCTAssertFalse(element("sort-plan-已用").exists)
        XCTAssertFalse(element("sort-plan-剩余").exists)
        XCTAssertFalse(waitFor("planTotals").label.contains("限额"))
        XCTAssertTrue(waitFor("plan-node-3").label.contains("今天到期"))
        XCTAssertTrue(waitFor("plan-node-6").label.contains("205 天后到期"))
        removePanel()
    }

    func testComparisonPairsLongCountdownAndSmallSharesWithServer() {
        launchUnconfigured()
        enter("compare.test", into: "address")
        waitFor("connect").tap()
        waitFor("homePlans").tap()
        let planTitle = waitFor("table-plan")
        let coverage = waitFor("summary-plan")
        XCTAssertEqual(coverage.label, "5 台有限额")
        XCTAssertEqual(planTitle.frame.midY, coverage.frame.midY, accuracy: 2)
        XCTAssertLessThan(planTitle.frame.maxX, coverage.frame.minX)
        let node = waitFor("plan-node-1")
        for value in ["1731 天后到期", "已用 7.3 GB", "剩余 193 GB"] {
            XCTAssertTrue(node.label.contains(value), node.label)
        }
        XCTAssertEqual(node.frame.height, waitFor("plan-node-5").frame.height, accuracy: 1)
        let unmetered = waitFor("plan-node-2")
        XCTAssertTrue(unmetered.label.contains("未设限额") && unmetered.label.contains("未设到期日"))
        section("实时网速")
        let network = waitFor("table-network")
        let monthly = waitFor("summary-network")
        XCTAssertEqual(network.frame.midY, monthly.frame.midY, accuracy: 2)
        XCTAssertTrue(monthly.label.contains("本月收发"))
        let down = waitFor("total-download")
        let up = waitFor("total-upload")
        XCTAssertLessThan(down.frame.maxX, up.frame.minX)
        XCTAssertEqual(down.frame.minY, up.frame.minY, accuracy: 1)
        let low = waitFor("network-node-1")
        XCTAssertTrue(low.label.contains("下载 54 B/s，占 <0.1%"), low.label)
        waitFor("sort-network-上传").tap()
        let major = waitFor("network-node-4")
        XCTAssertTrue(major.label.contains("49.6%") && major.label.contains("53.1%"), major.label)
        XCTAssertLessThan(major.frame.minY, low.frame.minY)
        section("本月收发")
        XCTAssertTrue(waitFor("toggle-本月收发").label.contains("合计下载 456 GB，上传 198 GB"))
        removePanel()
    }

    func testSlowPeriodChangeKeepsExpandedHistoryInPlace() async {
        launchUnconfigured()
        enter("slow.test", into: "address")
        waitFor("connect").tap()
        waitFor("server-node-3").tap()
        let download = waitFor("metric-下载")
        let firstRange = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "峰值"), object: download)
        await fulfillment(of: [firstRange], timeout: 15)
        waitFor("metric-CPU").tap()
        waitFor("peak-CPU")
        let top = download.frame.minY
        let period = waitFor("period")
        period.tap()
        waitFor("6 小时").tap()
        XCTAssertTrue(element("peak-CPU").exists)
        XCTAssertEqual(download.frame.minY, top, accuracy: 1)
        let nextRange = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "6 小时"), object: period)
        await fulfillment(of: [nextRange], timeout: 15)
        XCTAssertTrue(element("peak-CPU").isHittable)
        XCTAssertEqual(download.frame.minY, top, accuracy: 1)
        removePanel(back: 1)
    }

    private func waitForWarningChange(in item: XCUIElement, matching text: String) async throws {
        let warning = item.label.contains(text)
        // Capturing XCTest's entire debug hierarchy for every false predicate
        // can skip a whole four-second warning cycle. Sample just this label.
        let deadline = ContinuousClock.now + .seconds(15)
        while item.label.contains(text) == warning {
            guard ContinuousClock.now < deadline else {
                XCTFail("15 秒内未观察到「\(text)」警示切换")
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    func testLossWarningPreservesHomeAndDetailPositions() async throws {
        launchUnconfigured()
        enter("change.test", into: "address")
        waitFor("connect").tap()
        let row = waitFor("server-node-0")
        let next = waitFor("server-node-1")
        let start = row.frame
        let after = next.frame
        try await waitForWarningChange(in: row, matching: "需关注")
        XCTAssertEqual(row.frame, start)
        XCTAssertEqual(next.frame, after)
        XCTAssertTrue(row.label.contains("日本"))
        XCTAssertFalse(row.label.contains("电信"))
        XCTAssertTrue((row.value as? String)?.contains("丢包率") == true)
        row.tap()
        let picker = waitFor("period")
        let top = picker.frame.minY
        let cpu = waitFor("metric-CPU")
        let first = cpu.frame
        for label in ["内存", "磁盘"] {
            let frame = waitFor("metric-" + label).frame
            XCTAssertEqual(frame.minY, first.minY, accuracy: 1)
            XCTAssertEqual(frame.width, first.width, accuracy: 1)
        }
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.43))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.66))
        lower.press(forDuration: 0.12, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.22)
        XCTAssertEqual(picker.frame.minY, top, accuracy: 1)
        let scrolled = cpu.frame.minY
        XCTAssertLessThan(scrolled, first.minY)
        try await waitForWarningChange(in: waitFor("reportStatus"), matching: "丢包")
        XCTAssertEqual(picker.frame.minY, top, accuracy: 1)
        XCTAssertEqual(cpu.frame.minY, scrolled, accuracy: 1)

        // The pan recognizer can consume a different distance on each drag.
        // Pull past the top edge to measure the actual resting position.
        let returnEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.72))
        upper.press(forDuration: 0.12, thenDragTo: returnEnd, withVelocity: .slow, thenHoldForDuration: 0.22)
        XCTAssertEqual(picker.frame.minY, top, accuracy: 1)
        XCTAssertEqual(cpu.frame.minY, first.minY, accuracy: 3)
        XCTAssertFalse(element("cursorTime").exists)
        removePanel(back: 1)
    }

    func testOtherGroupWarningKeepsSelectedServersInPlace() {
        launchUnconfigured()
        enter("change.test", into: "address")
        waitFor("connect").tap()
        waitFor("scope").tap()
        waitFor("存储").tap()
        XCTAssertEqual(waitFor("allNodes").label, "2 台全部在线")
        let first = waitFor("server-node-4")
        let second = waitFor("server-node-5")
        let alert = element("outsideIssues")
        XCTAssertTrue(alert.waitForNonExistence(timeout: 12))
        let frames = [first.frame, second.frame]
        XCTAssertTrue(alert.waitForExistence(timeout: 12))
        XCTAssertTrue(alert.label.contains("1 台"))
        XCTAssertEqual([first.frame, second.frame], frames)
        XCTAssertTrue(alert.waitForNonExistence(timeout: 12))
        XCTAssertEqual([first.frame, second.frame], frames)
        removePanel()
    }

    func testNoHistoryDoesNotInventAPlanOrProbe() {
        launchUnconfigured()
        enter("quiet.test", into: "address")
        waitFor("connect").tap()
        XCTAssertFalse(element("homePlans").exists)
        waitFor("server-node-3").tap()
        waitFor("该时段没有采样数据")
        XCTAssertFalse(element("planShortcut").exists)
        XCTAssertFalse(element("route-ct").exists)
        XCTAssertTrue(waitFor("metric-CPU").exists)
        waitFor("BackButton").tap()
        tab("线路")
        waitFor("暂无线路读数")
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
