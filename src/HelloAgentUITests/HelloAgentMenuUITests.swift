import XCTest

final class HelloAgentMenuUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testMenuBar可開啟設定並觸發立即執行() {
        let app = XCUIApplication()
        app.launchArguments.append("--hello-agent-ui-testing")
        app.launch()

        let statusItem = app.descendants(matching: .statusItem)["Hello Agent"]
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5), "Menu Bar 應顯示 Hello Agent")

        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let settingsAction = app.menuItems["設定…"]
        XCTAssertTrue(settingsAction.waitForExistence(timeout: 2), "Menu Bar 應提供設定動作")
        settingsAction.click()

        let wakeMessageEditor = app.textViews["喚醒訊息"]
        XCTAssertTrue(wakeMessageEditor.waitForExistence(timeout: 3), "設定視窗應提供喚醒訊息欄位")
        app.typeKey("w", modifierFlags: .command)

        let scheduleToggle = app.checkBoxes["啟用喚醒排程"]
        XCTAssertTrue(scheduleToggle.waitForExistence(timeout: 3), "設定視窗應提供喚醒排程啟用開關")

        for weekday in ["週一", "週二", "週三", "週四", "週五"] {
            XCTAssertTrue(app.checkBoxes[weekday].exists, "預設應選定\(weekday)")
        }

        let loginAtLaunchToggle = app.checkBoxes["登入 Mac 時自動啟動 Hello Agent"]
        XCTAssertTrue(loginAtLaunchToggle.waitForExistence(timeout: 3), "設定視窗應提供登入時啟動開關")
        loginAtLaunchToggle.click()
        XCTAssertTrue(
            app.staticTexts["關閉登入時啟動時，Hello Agent 必須保持執行，喚醒排程才能觸發。"].waitForExistence(timeout: 3),
            "關閉登入時啟動時應提示排程需由持續執行的 app 觸發"
        )

        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(app.menuItems["喚醒排程：已停用"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.menuItems.matching(identifier: "下次執行：—").firstMatch.exists)
        let immediateRunAction = app.menuItems["立即執行（真實互動，可能消耗額度）"]
        XCTAssertTrue(immediateRunAction.waitForExistence(timeout: 2), "Menu Bar 應清楚提供真實立即執行動作")
        immediateRunAction.click()

        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(
            app.descendants(matching: .any)["喚醒互動成功"].waitForExistence(timeout: 3),
            "立即執行完成後應顯示喚醒互動成功"
        )
        XCTAssertTrue(
            app.menuItems["最近結果：喚醒互動成功"].exists,
            "Menu Bar 應顯示最近一次執行結果"
        )

        settingsAction.click()
        XCTAssertTrue(
            app.staticTexts["執行紀錄（最近 30 天）"].waitForExistence(timeout: 3),
            "設定視窗應顯示最近 30 天的執行紀錄"
        )
        XCTAssertTrue(
            app.staticTexts["立即執行：喚醒互動成功（嘗試 1 次）"].exists,
            "設定視窗應顯示立即執行的紀錄與嘗試次數"
        )
    }

    func testMenuBar進行中提供取消執行() {
        let app = XCUIApplication()
        app.launchArguments.append("--hello-agent-ui-testing-hanging")
        app.launch()

        let statusItem = app.descendants(matching: .statusItem)["Hello Agent"]
        XCTAssertTrue(statusItem.waitForExistence(timeout: 5))
        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()

        let immediateRunAction = app.menuItems["立即執行（真實互動，可能消耗額度）"]
        XCTAssertTrue(immediateRunAction.waitForExistence(timeout: 2))
        immediateRunAction.click()

        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let cancelAction = app.menuItems["取消執行"]
        XCTAssertTrue(cancelAction.waitForExistence(timeout: 2), "互動進行中應可取消")
        cancelAction.click()

        statusItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(app.descendants(matching: .any)["互動已取消"].waitForExistence(timeout: 3))
    }
}
