import Foundation
import XCTest
@testable import HelloAgent

final class WakeMessageSettingsTests: XCTestCase {
    func test預設喚醒訊息且拒絕空白編輯() {
        let settings = WakeMessageSettings()

        XCTAssertEqual(settings.wakeMessage.value, "只需回覆 OK，不要執行任何操作")
        XCTAssertFalse(settings.updateWakeMessage("  \n "))
        XCTAssertEqual(
            settings.wakeMessage.value,
            "只需回覆 OK，不要執行任何操作",
            "拒絕空白喚醒訊息後應保留原值"
        )
    }
}

@MainActor
final class ExecutionHistoryTests: XCTestCase {
    func test立即執行與排程保存必要且安全的metadata() async throws {
        let suiteName = "ExecutionHistoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: .gmt)
        let storage = UserDefaultsExecutionHistoryStore(defaults: defaults, key: "history")
        let history = ExecutionHistory(storage: storage, clock: { now })
        let controller = HelloAgentController(
            settings: WakeMessageSettings(wakeMessage: "不可保存的喚醒訊息"),
            executionHistory: history,
            runInteraction: { _ in .failed(.authenticationFailed) }
        )

        controller.runNow()
        await eventually { history.records.count == 1 }

        let immediateRecord = try XCTUnwrap(history.records.first)
        XCTAssertEqual(immediateRecord.timestamp, now)
        XCTAssertEqual(immediateRecord.source, .immediate)
        XCTAssertEqual(immediateRecord.result, .failed(.authenticationFailed))
        XCTAssertEqual(immediateRecord.attemptCount, 1)
        XCTAssertEqual(immediateRecord.errorSummary, "Codex 未登入或認證失敗")

        let scheduledController = HelloAgentController(
            settings: WakeMessageSettings(),
            executionHistory: history,
            runInteraction: { _ in .succeeded }
        )
        scheduledController.runScheduledInteraction()
        await eventually { history.records.count == 2 }

        let scheduledRecord = try XCTUnwrap(history.records.first { $0.source == .scheduled })
        XCTAssertEqual(scheduledRecord.result, .succeeded)
        XCTAssertEqual(scheduledRecord.attemptCount, 1)
        XCTAssertNil(scheduledRecord.errorSummary)

        let persistedData = try XCTUnwrap(defaults.data(forKey: "history"))
        let persistedText = String(decoding: persistedData, as: UTF8.self)
        XCTAssertFalse(persistedText.contains("不可保存的喚醒訊息"))
        XCTAssertFalse(persistedText.contains("raw-codex-response"))
        XCTAssertFalse(persistedText.contains("private-raw-error"))
    }

    func test排程最終失敗保存三次嘗試與簡短錯誤() async throws {
        let retryDelay = ManualSleeper()
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore())
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            executionHistory: history,
            runInteraction: { _ in .failed(.cliExecutionFailed) }
        )

        controller.runScheduledInteraction()
        await retryDelay.waitUntilSleeping()
        await retryDelay.triggerTimeout()
        await retryDelay.waitUntilSleeping()
        await retryDelay.triggerTimeout()
        await eventually { history.records.count == 1 }

        let record = try XCTUnwrap(history.records.first)
        XCTAssertEqual(record.source, .scheduled)
        XCTAssertEqual(record.result, .failed(.cliExecutionFailed))
        XCTAssertEqual(record.attemptCount, 3)
        XCTAssertEqual(record.errorSummary, "Codex 執行失敗")
    }

    func test取消的立即執行保存取消結果() async throws {
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore())
        let started = expectation(description: "cancellable interaction started")
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            executionHistory: history,
            runInteraction: { _ in
                started.fulfill()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return .cancelled
            }
        )

        controller.runNow()
        await fulfillment(of: [started], timeout: 1)
        controller.cancelInteraction()
        await eventually { history.records.count == 1 }

        let record = try XCTUnwrap(history.records.first)
        XCTAssertEqual(record.source, .immediate)
        XCTAssertEqual(record.result, .cancelled)
        XCTAssertEqual(record.attemptCount, 1)
        XCTAssertNil(record.errorSummary)
    }

    func test超過30天淘汰且邊界當日保留() {
        let now = makeDate(year: 2026, month: 7, day: 1, hour: 12, minute: 0, timeZone: .gmt)
        let calendar = Calendar(identifier: .gregorian)
        let storage = FakeExecutionHistoryStore(
            state: ExecutionHistoryState(
                records: [
                    ExecutionRecord(
                        timestamp: calendar.date(byAdding: .day, value: -30, to: now)!,
                        source: .immediate,
                        result: .succeeded,
                        attemptCount: 1,
                        errorSummary: nil
                    ),
                    ExecutionRecord(
                        timestamp: calendar.date(byAdding: .day, value: -31, to: now)!,
                        source: .scheduled,
                        result: .cancelled,
                        attemptCount: 1,
                        errorSummary: nil
                    ),
                ],
                pendingInteractions: []
            )
        )

        let history = ExecutionHistory(storage: storage, clock: { now })

        XCTAssertEqual(history.records.count, 1)
        XCTAssertEqual(history.records.first?.timestamp, calendar.date(byAdding: .day, value: -30, to: now))
    }

    func test持續運行時讀取紀錄也會淘汰超過30天資料() {
        var now = makeDate(year: 2026, month: 7, day: 1, hour: 12, minute: 0, timeZone: .gmt)
        let calendar = Calendar(identifier: .gregorian)
        let storage = FakeExecutionHistoryStore(
            state: ExecutionHistoryState(
                records: [
                    ExecutionRecord(
                        timestamp: calendar.date(byAdding: .day, value: -29, to: now)!,
                        source: .immediate,
                        result: .succeeded,
                        attemptCount: 1,
                        errorSummary: nil
                    ),
                ],
                pendingInteractions: []
            )
        )
        let history = ExecutionHistory(storage: storage, clock: { now })
        now = calendar.date(byAdding: .day, value: 2, to: now)!

        XCTAssertTrue(history.records.isEmpty)
        XCTAssertTrue(storage.state?.records.isEmpty == true)
    }

    func test啟動時將未完成互動復原為中斷紀錄且不啟動Codex() {
        let startedAt = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: .gmt)
        let storage = FakeExecutionHistoryStore(
            state: ExecutionHistoryState(
                records: [],
                pendingInteractions: [
                    PendingExecutionInteraction(
                        id: UUID(),
                        startedAt: startedAt,
                        source: .scheduled,
                        attemptCount: 1
                    ),
                ]
            )
        )

        let history = ExecutionHistory(storage: storage, clock: { startedAt.addingTimeInterval(60) })

        XCTAssertEqual(history.records.count, 1)
        XCTAssertEqual(history.records.first?.source, .scheduled)
        XCTAssertEqual(history.records.first?.result, .interrupted)
        XCTAssertEqual(history.records.first?.attemptCount, 1)
        XCTAssertEqual(storage.state?.pendingInteractions, [])
    }

    func test啟動時保留重試中排程已執行的次數() {
        let startedAt = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: .gmt)
        let storage = FakeExecutionHistoryStore(
            state: ExecutionHistoryState(
                records: [],
                pendingInteractions: [
                    PendingExecutionInteraction(
                        id: UUID(),
                        startedAt: startedAt,
                        source: .scheduled,
                        attemptCount: 2
                    ),
                ]
            )
        )

        let history = ExecutionHistory(storage: storage, clock: { startedAt.addingTimeInterval(60) })

        XCTAssertEqual(history.records.first?.result, .interrupted)
        XCTAssertEqual(history.records.first?.attemptCount, 2)
    }

    func test排程重試時更新尚未完成紀錄的嘗試次數() async throws {
        let retryDelay = ManualSleeper()
        let storage = FakeExecutionHistoryStore()
        let history = ExecutionHistory(storage: storage)
        var outcomes: [WakeInteractionOutcome] = [.failed(.cliExecutionFailed), .succeeded]
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            executionHistory: history,
            runInteraction: { _ in outcomes.removeFirst() }
        )

        controller.runScheduledInteraction()
        await retryDelay.waitUntilSleeping()

        let pendingInteraction = try XCTUnwrap(storage.state?.pendingInteractions.first)
        XCTAssertEqual(pendingInteraction.source, .scheduled)
        XCTAssertEqual(pendingInteraction.attemptCount, 1)
        await retryDelay.triggerTimeout()
        await eventually { history.records.count == 1 }
    }

    func test共用互動時立即執行與排程各自保存紀錄() async {
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore())
        let started = expectation(description: "immediate interaction started")
        let release = expectation(description: "shared interaction released")
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            executionHistory: history,
            runInteraction: { _ in
                started.fulfill()
                await self.fulfillment(of: [release], timeout: 1)
                return .succeeded
            }
        )

        controller.runNow()
        await fulfillment(of: [started], timeout: 1)
        controller.runScheduledInteraction()
        release.fulfill()
        await eventually { history.records.count == 2 }

        XCTAssertEqual(Set(history.records.map(\.source)), [.immediate, .scheduled])
        XCTAssertTrue(history.records.allSatisfy { $0.result == .succeeded })
    }
}

@MainActor
final class MissedScheduleNotificationTests: XCTestCase {
    func test啟動時記錄多日錯過排程但不補送且只通知一次() {
        let now = makeDate(year: 2026, month: 6, day: 3, hour: 8, minute: 0, timeZone: .gmt)
        let scheduleSettings = WakeScheduleSettings(
            storage: FakeWakeScheduleStore(schedule: WakeSchedule(
                isEnabled: true,
                hour: 6,
                minute: 30,
                weekdays: [.monday, .tuesday],
                claimedLocalDates: [],
                monitoringStartedAt: makeDate(
                    year: 2026,
                    month: 5,
                    day: 31,
                    hour: 0,
                    minute: 0,
                    timeZone: .gmt
                )
            ))
        )
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore(), clock: { now })
        let notifications = FakeUserNotificationService(isAvailable: true)
        var invocationCount = 0

        let viewModel = HelloAgentViewModel(
            settings: WakeMessageSettings(),
            scheduleSettings: scheduleSettings,
            executionHistory: history,
            notificationService: notifications,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { _ in
                invocationCount += 1
                return .succeeded
            }
        )

        XCTAssertEqual(invocationCount, 0, "錯過排程不得補送互動")
        XCTAssertEqual(viewModel.executionRecords.count, 2)
        XCTAssertTrue(viewModel.executionRecords.allSatisfy { $0.result == .missedSchedule })
        XCTAssertTrue(viewModel.executionRecords.allSatisfy { $0.attemptCount == 0 })
        XCTAssertEqual(notifications.messages.count, 1, "同批缺口只發一則彙總通知")

        viewModel.evaluateScheduledWake()
        XCTAssertEqual(viewModel.executionRecords.count, 2, "已記錄的缺口不得重複記錄")
        XCTAssertEqual(notifications.messages.count, 1)
    }

    func test通知權限拒絕不阻擋錯過排程紀錄或Menu狀態() {
        let now = makeDate(year: 2026, month: 6, day: 1, hour: 8, minute: 0, timeZone: .gmt)
        let scheduleSettings = WakeScheduleSettings(
            storage: FakeWakeScheduleStore(schedule: WakeSchedule(
                isEnabled: true,
                hour: 6,
                minute: 30,
                weekdays: [.monday],
                claimedLocalDates: [],
                monitoringStartedAt: makeDate(
                    year: 2026,
                    month: 5,
                    day: 31,
                    hour: 0,
                    minute: 0,
                    timeZone: .gmt
                )
            ))
        )
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore(), clock: { now })
        let notifications = FakeUserNotificationService(isAvailable: false)
        let viewModel = HelloAgentViewModel(
            settings: WakeMessageSettings(),
            scheduleSettings: scheduleSettings,
            executionHistory: history,
            notificationService: notifications,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { _ in .succeeded }
        )

        XCTAssertEqual(viewModel.executionRecords.first?.result, .missedSchedule)
        XCTAssertEqual(viewModel.latestResultDescription, "錯過排程")
        XCTAssertNotNil(viewModel.notificationWarning)
        XCTAssertTrue(notifications.messages.isEmpty)
    }

    func test既有啟用排程升級後仍掃描最近30天缺口() {
        let now = makeDate(year: 2026, month: 6, day: 3, hour: 8, minute: 0, timeZone: .gmt)
        let legacySchedule = WakeSchedule(
            isEnabled: true,
            hour: 6,
            minute: 30,
            weekdays: [.monday],
            claimedLocalDates: [],
            monitoringStartedAt: nil
        )
        let scheduleSettings = WakeScheduleSettings(
            storage: FakeWakeScheduleStore(schedule: legacySchedule),
            clock: { now }
        )
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore(), clock: { now })
        let notifications = FakeUserNotificationService(isAvailable: true)
        let viewModel = HelloAgentViewModel(
            settings: WakeMessageSettings(),
            scheduleSettings: scheduleSettings,
            executionHistory: history,
            notificationService: notifications,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { _ in .succeeded }
        )

        XCTAssertNotNil(scheduleSettings.schedule.monitoringStartedAt)
        XCTAssertFalse(viewModel.executionRecords.isEmpty)
        XCTAssertEqual(notifications.messages.count, 1)
    }

    func test排程最終失敗才通知而成功保持安靜() async {
        let retryDelay = ManualSleeper()
        let now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: .gmt)
        let scheduleSettings = WakeScheduleSettings(
            storage: FakeWakeScheduleStore(schedule: WakeSchedule(
                isEnabled: true,
                hour: 6,
                minute: 30,
                weekdays: [.monday],
                claimedLocalDates: [],
                monitoringStartedAt: now
            ))
        )
        let notifications = FakeUserNotificationService(isAvailable: true)
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore(), clock: { now })
        let viewModel = HelloAgentViewModel(
            settings: WakeMessageSettings(),
            scheduleSettings: scheduleSettings,
            executionHistory: history,
            notificationService: notifications,
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { _ in .failed(.cliExecutionFailed) }
        )

        viewModel.evaluateScheduledWake()
        await retryDelay.waitUntilSleeping()
        await retryDelay.triggerTimeout()
        await retryDelay.waitUntilSleeping()
        await retryDelay.triggerTimeout()
        await eventually { notifications.messages.count == 1 }

        XCTAssertEqual(viewModel.executionRecords.first?.result, .failed(.cliExecutionFailed))
        XCTAssertEqual(viewModel.executionRecords.first?.attemptCount, 3)
    }

    func test排程成功保持安靜() async {
        let now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: .gmt)
        let scheduleSettings = WakeScheduleSettings(
            storage: FakeWakeScheduleStore(schedule: WakeSchedule(
                isEnabled: true,
                hour: 6,
                minute: 30,
                weekdays: [.monday],
                claimedLocalDates: [],
                monitoringStartedAt: now
            ))
        )
        let notifications = FakeUserNotificationService(isAvailable: true)
        let history = ExecutionHistory(storage: FakeExecutionHistoryStore(), clock: { now })
        let viewModel = HelloAgentViewModel(
            settings: WakeMessageSettings(),
            scheduleSettings: scheduleSettings,
            executionHistory: history,
            notificationService: notifications,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { _ in .succeeded }
        )

        viewModel.evaluateScheduledWake()
        await eventually { viewModel.executionRecords.count == 1 }

        XCTAssertEqual(viewModel.executionRecords.first?.result, .succeeded)
        XCTAssertTrue(notifications.messages.isEmpty)
    }

    private static func calendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

@MainActor
final class LoginLaunchSettingsTests: XCTestCase {
    func test首次啟動預設開啟並註冊原生登入時啟動() {
        let storage = FakeLoginLaunchStore()
        let registrar = FakeLoginLaunchRegistrar()

        let settings = LoginLaunchSettings(storage: storage, registrar: registrar)

        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(registrar.requestedStates, [true])
        XCTAssertEqual(storage.isEnabled, true)
    }

    func test關閉登入時啟動不改變喚醒排程() {
        let now = makeDate(year: 2026, month: 6, day: 1, hour: 8, minute: 0, timeZone: .gmt)
        let schedule = WakeSchedule(
            isEnabled: true,
            hour: 8,
            minute: 45,
            weekdays: [.monday, .friday],
            claimedLocalDates: ["2026-06-01"],
            monitoringStartedAt: now
        )
        let scheduleSettings = WakeScheduleSettings(storage: FakeWakeScheduleStore(schedule: schedule))
        let loginSettings = LoginLaunchSettings(
            storage: FakeLoginLaunchStore(isEnabled: true),
            registrar: FakeLoginLaunchRegistrar()
        )
        let viewModel = HelloAgentViewModel(
            settings: WakeMessageSettings(),
            scheduleSettings: scheduleSettings,
            executionHistory: ExecutionHistory(storage: FakeExecutionHistoryStore(), clock: { now }),
            notificationService: FakeUserNotificationService(isAvailable: false),
            loginLaunchSettings: loginSettings,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { _ in .succeeded }
        )

        viewModel.setLoginAtLaunchEnabled(false)

        XCTAssertFalse(viewModel.loginAtLaunchEnabled)
        XCTAssertEqual(scheduleSettings.schedule, schedule)
    }

    func test原生登入註冊失敗時保留既有狀態並顯示警告() {
        let storage = FakeLoginLaunchStore(isEnabled: false)
        let registrar = FakeLoginLaunchRegistrar()
        let settings = LoginLaunchSettings(storage: storage, registrar: registrar)
        registrar.error = LoginLaunchRegistrationError.requiresApproval

        settings.setEnabled(true)

        XCTAssertFalse(settings.isEnabled)
        XCTAssertEqual(storage.isEnabled, false)
        XCTAssertEqual(settings.warning, "登入時啟動需要在系統設定中核准。")
    }

    func testApp維持MenuBarOnly不出現在Dock() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool, true)
    }

    private static func calendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

@MainActor
final class WakeScheduleTests: XCTestCase {
    func test首次啟動排程預設為停用平日0630() {
        let settings = WakeScheduleSettings(storage: FakeWakeScheduleStore())

        XCTAssertEqual(settings.schedule, .default)
        XCTAssertFalse(settings.schedule.isEnabled)
        XCTAssertEqual(settings.schedule.hour, 6)
        XCTAssertEqual(settings.schedule.minute, 30)
        XCTAssertEqual(settings.schedule.weekdays, [.monday, .tuesday, .wednesday, .thursday, .friday])
    }

    func test排程設定會透過耐久儲存跨啟動保留() {
        let suiteName = "WakeScheduleTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstLaunch = WakeScheduleSettings(
            storage: UserDefaultsWakeScheduleStore(defaults: defaults, key: "schedule")
        )
        firstLaunch.setEnabled(true)
        firstLaunch.setTime(hour: 8, minute: 45)
        firstLaunch.setWeekday(.monday, isSelected: false)
        firstLaunch.setWeekday(.saturday, isSelected: true)

        let relaunched = WakeScheduleSettings(
            storage: UserDefaultsWakeScheduleStore(defaults: defaults, key: "schedule")
        )
        XCTAssertTrue(relaunched.schedule.isEnabled)
        XCTAssertEqual(relaunched.schedule.hour, 8)
        XCTAssertEqual(relaunched.schedule.minute, 45)
        XCTAssertFalse(relaunched.schedule.weekdays.contains(.monday))
        XCTAssertTrue(relaunched.schedule.weekdays.contains(.saturday))
    }

    func test停用或不符合選定星期與時間時不會喚醒() {
        let storage = FakeWakeScheduleStore()
        let settings = WakeScheduleSettings(storage: storage)
        var now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: .gmt)
        var invocationCount = 0
        let coordinator = WakeScheduleCoordinator(
            settings: settings,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { invocationCount += 1 }
        )

        coordinator.evaluateDueSchedule()
        XCTAssertEqual(invocationCount, 0, "未明確啟用不得觸發喚醒互動")

        settings.setEnabled(true)
        settings.setWeekday(.monday, isSelected: false)
        coordinator.evaluateDueSchedule()
        XCTAssertEqual(invocationCount, 0, "未選定星期不得觸發")

        settings.setWeekday(.monday, isSelected: true)
        now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 29, timeZone: .gmt)
        coordinator.evaluateDueSchedule()
        XCTAssertEqual(invocationCount, 0, "未到選定時間不得觸發")
    }

    func test到期的選定本地時間只會觸發一次真實互動路徑() {
        let storage = FakeWakeScheduleStore()
        let settings = WakeScheduleSettings(storage: storage)
        settings.setEnabled(true)
        let now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: .gmt)
        var invocationCount = 0
        let coordinator = WakeScheduleCoordinator(
            settings: settings,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: .gmt) },
            runInteraction: { invocationCount += 1 }
        )

        coordinator.evaluateDueSchedule()
        coordinator.evaluateDueSchedule()

        XCTAssertEqual(invocationCount, 1)
        XCTAssertEqual(settings.schedule.claimedLocalDates, ["2026-06-01"])
    }

    func test時區變更後下次執行依Mac目前時區重新計算() {
        let settings = WakeScheduleSettings(storage: FakeWakeScheduleStore())
        settings.setEnabled(true)
        let now = makeDate(year: 2026, month: 1, day: 5, hour: 22, minute: 0, timeZone: .gmt)
        var timeZone = TimeZone(identifier: "Asia/Taipei")!
        let coordinator = WakeScheduleCoordinator(
            settings: settings,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: timeZone) },
            runInteraction: {}
        )

        let taipeiNext = try! XCTUnwrap(coordinator.nextRun())
        timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let losAngelesNext = try! XCTUnwrap(coordinator.nextRun())

        let taipeiComponents = Self.calendar(timeZone: TimeZone(identifier: "Asia/Taipei")!)
            .dateComponents([.year, .month, .day, .hour, .minute], from: taipeiNext)
        let losAngelesComponents = Self.calendar(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
            .dateComponents([.year, .month, .day, .hour, .minute], from: losAngelesNext)
        XCTAssertEqual(taipeiComponents.year, 2026)
        XCTAssertEqual(taipeiComponents.month, 1)
        XCTAssertEqual(taipeiComponents.day, 6)
        XCTAssertEqual(taipeiComponents.hour, 6)
        XCTAssertEqual(taipeiComponents.minute, 30)
        XCTAssertEqual(losAngelesComponents.year, 2026)
        XCTAssertEqual(losAngelesComponents.month, 1)
        XCTAssertEqual(losAngelesComponents.day, 6)
        XCTAssertEqual(losAngelesComponents.hour, 6)
        XCTAssertEqual(losAngelesComponents.minute, 30)
    }

    func test本地日期已觸發後即使時鐘或時區回撥仍不會再次觸發() {
        let settings = WakeScheduleSettings(storage: FakeWakeScheduleStore())
        settings.setEnabled(true)
        var timeZone = TimeZone(identifier: "Asia/Taipei")!
        var now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: timeZone)
        var invocationCount = 0
        let coordinator = WakeScheduleCoordinator(
            settings: settings,
            clock: { now },
            calendarProvider: { Self.calendar(timeZone: timeZone) },
            runInteraction: { invocationCount += 1 }
        )

        coordinator.evaluateDueSchedule()
        now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: timeZone)
        coordinator.evaluateDueSchedule()

        timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        now = makeDate(year: 2026, month: 6, day: 1, hour: 6, minute: 30, timeZone: timeZone)
        coordinator.evaluateDueSchedule()

        XCTAssertEqual(invocationCount, 1)
        XCTAssertEqual(settings.schedule.claimedLocalDates, ["2026-06-01"])
    }

    private static func calendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

@MainActor
private final class FakeWakeScheduleStore: WakeScheduleStoring {
    private var schedule: WakeSchedule?

    init(schedule: WakeSchedule? = nil) {
        self.schedule = schedule
    }

    func loadWakeSchedule() -> WakeSchedule? {
        schedule
    }

    func saveWakeSchedule(_ schedule: WakeSchedule) {
        self.schedule = schedule
    }
}

@MainActor
private final class FakeUserNotificationService: UserNotificationServing {
    var isAvailable: Bool
    var onAvailabilityChange: ((Bool) -> Void)?
    private(set) var messages: [(title: String, body: String)] = []

    init(isAvailable: Bool) {
        self.isAvailable = isAvailable
    }

    func refreshAvailability() {
        onAvailabilityChange?(isAvailable)
    }

    func requestAuthorization() {}

    func send(title: String, body: String) {
        guard isAvailable else {
            return
        }
        messages.append((title, body))
    }
}

@MainActor
private final class FakeLoginLaunchStore: LoginLaunchStoring {
    var isEnabled: Bool?

    init(isEnabled: Bool? = nil) {
        self.isEnabled = isEnabled
    }

    func loadLoginLaunchEnabled() -> Bool? {
        isEnabled
    }

    func saveLoginLaunchEnabled(_ isEnabled: Bool) {
        self.isEnabled = isEnabled
    }
}

@MainActor
private final class FakeLoginLaunchRegistrar: LoginLaunchRegistering {
    private(set) var requestedStates: [Bool] = []
    var error: Error?

    func setEnabled(_ isEnabled: Bool) throws {
        requestedStates.append(isEnabled)
        if let error {
            throw error
        }
    }
}

@MainActor
private final class FakeExecutionHistoryStore: ExecutionHistoryStoring {
    var state: ExecutionHistoryState?

    init(state: ExecutionHistoryState? = nil) {
        self.state = state
    }

    func loadExecutionHistory() -> ExecutionHistoryState? {
        state
    }

    func saveExecutionHistory(_ state: ExecutionHistoryState) {
        self.state = state
    }
}

private func makeDate(
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    timeZone: TimeZone
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar.date(from: DateComponents(
        timeZone: timeZone,
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute
    ))!
}

final class HelloAgentControllerTests: XCTestCase {
    @MainActor
    func test立即執行會使用目前喚醒訊息並顯示結果() async {
        let settings = WakeMessageSettings()
        XCTAssertTrue(settings.updateWakeMessage("請喚醒目標 Agent"))

        var receivedMessage: String?
        let controller = HelloAgentController(
            settings: settings,
            runInteraction: { message in
                receivedMessage = message.value
                return .succeeded
            }
        )
        var observedStates: [ImmediateRunState] = []
        controller.onStateChange = { observedStates.append($0) }

        controller.runNow()
        await eventually { controller.state == .succeeded }

        XCTAssertEqual(receivedMessage, "請喚醒目標 Agent", "立即執行應使用目前喚醒訊息")
        XCTAssertEqual(observedStates, [.inProgress, .succeeded])
        XCTAssertEqual(controller.state, .succeeded)
    }

    @MainActor
    func test進行中取消會停止互動並顯示已取消() async {
        let settings = WakeMessageSettings()
        let started = expectation(description: "interaction started")
        let cancelled = expectation(description: "interaction cancelled")
        let controller = HelloAgentController(
            settings: settings,
            runInteraction: { _ in
                started.fulfill()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                cancelled.fulfill()
                return .cancelled
            }
        )

        controller.runNow()
        await fulfillment(of: [started], timeout: 1)
        controller.cancelInteraction()
        await fulfillment(of: [cancelled], timeout: 1)
        await eventually { controller.state == .cancelled }

        XCTAssertEqual(controller.state, .cancelled)
    }

    @MainActor
    func test進行中的後續立即執行不排隊也不啟動第二個互動() async {
        let settings = WakeMessageSettings()
        let started = expectation(description: "one interaction started")
        let release = expectation(description: "release interaction")
        var invocationCount = 0
        let controller = HelloAgentController(
            settings: settings,
            runInteraction: { _ in
                invocationCount += 1
                started.fulfill()
                await self.fulfillment(of: [release], timeout: 1)
                return .succeeded
            }
        )

        controller.runNow()
        await fulfillment(of: [started], timeout: 1)
        controller.runNow()
        XCTAssertEqual(invocationCount, 1)

        release.fulfill()
        await eventually { controller.state == .succeeded }
        XCTAssertEqual(invocationCount, 1)
    }

    @MainActor
    func test每個失敗分類都有穩定的簡短摘要() async {
        for failure in WakeInteractionFailure.allCases {
            let controller = HelloAgentController(
                settings: WakeMessageSettings(),
                runInteraction: { _ in .failed(failure) }
            )

            controller.runNow()
            await eventually { controller.state == .failed(failure) }

            XCTAssertEqual(controller.state.visibleText, failure.summary)
            XCTAssertLessThanOrEqual(failure.summary.count, 24)
        }
    }

    @MainActor
    func test立即執行失敗或取消後不會自動重試() async {
        var failedInvocationCount = 0
        let failedController = HelloAgentController(
            settings: WakeMessageSettings(),
            runInteraction: { _ in
                failedInvocationCount += 1
                return .failed(.cliExecutionFailed)
            }
        )

        failedController.runNow()
        await eventually { failedController.state == .failed(.cliExecutionFailed) }
        await Task.yield()
        XCTAssertEqual(failedInvocationCount, 1)

        let started = expectation(description: "cancellable interaction started")
        var cancelledInvocationCount = 0
        let cancelledController = HelloAgentController(
            settings: WakeMessageSettings(),
            runInteraction: { _ in
                cancelledInvocationCount += 1
                started.fulfill()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return .cancelled
            }
        )

        cancelledController.runNow()
        await fulfillment(of: [started], timeout: 1)
        cancelledController.cancelInteraction()
        await eventually { cancelledController.state == .cancelled }
        await Task.yield()
        XCTAssertEqual(cancelledInvocationCount, 1)
    }

    @MainActor
    func test排程失敗時以開始時訊息每五分鐘最多重試兩次() async {
        let retryDelay = ManualSleeper()
        let settings = WakeMessageSettings(wakeMessage: "第一次訊息")
        var receivedMessages: [String] = []
        var outcomes: [WakeInteractionOutcome] = [
            .failed(.cliExecutionFailed),
            .failed(.cliExecutionFailed),
            .succeeded,
        ]
        let controller = HelloAgentController(
            settings: settings,
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            runInteraction: { message in
                receivedMessages.append(message.value)
                return outcomes.removeFirst()
            }
        )

        controller.runScheduledInteraction()
        await eventually { receivedMessages.count == 1 }
        XCTAssertTrue(settings.updateWakeMessage("下一次互動才用這則訊息"))

        await retryDelay.waitUntilSleeping()
        let firstRequestedDurations = await retryDelay.requestedDurations
        XCTAssertEqual(firstRequestedDurations, [.seconds(5 * 60)])
        await retryDelay.triggerTimeout()
        await eventually { receivedMessages.count == 2 }

        await retryDelay.waitUntilSleeping()
        let secondRequestedDurations = await retryDelay.requestedDurations
        XCTAssertEqual(secondRequestedDurations, [.seconds(5 * 60), .seconds(5 * 60)])
        await retryDelay.triggerTimeout()
        await eventually { controller.state == .succeeded }

        XCTAssertEqual(receivedMessages, ["第一次訊息", "第一次訊息", "第一次訊息"])
    }

    @MainActor
    func test排程第三次失敗後停止且不再排定重試() async {
        let retryDelay = ManualSleeper()
        var invocationCount = 0
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            runInteraction: { _ in
                invocationCount += 1
                return .failed(.cliExecutionFailed)
            }
        )

        controller.runScheduledInteraction()
        await retryDelay.waitUntilSleeping()
        await retryDelay.triggerTimeout()
        await retryDelay.waitUntilSleeping()
        await retryDelay.triggerTimeout()
        await eventually { controller.state == .failed(.cliExecutionFailed) }
        await Task.yield()

        XCTAssertEqual(invocationCount, 3)
        let requestedDurations = await retryDelay.requestedDurations
        XCTAssertEqual(requestedDurations, [.seconds(5 * 60), .seconds(5 * 60)])
    }

    @MainActor
    func test排程與立即執行碰撞時共用成功結果且不啟動第二個程序() async {
        let started = expectation(description: "manual interaction started")
        let release = expectation(description: "manual interaction released")
        var invocationCount = 0
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            runInteraction: { _ in
                invocationCount += 1
                started.fulfill()
                await self.fulfillment(of: [release], timeout: 1)
                return .succeeded
            }
        )

        controller.runNow()
        await fulfillment(of: [started], timeout: 1)
        controller.runScheduledInteraction()
        release.fulfill()
        await eventually { controller.state == .succeeded }

        XCTAssertEqual(invocationCount, 1)
    }

    @MainActor
    func test共用的立即執行失敗後排程以自身快照重試() async {
        let retryDelay = ManualSleeper()
        let started = expectation(description: "manual interaction started")
        let release = expectation(description: "manual interaction released")
        let settings = WakeMessageSettings(wakeMessage: "排程訊息快照")
        var receivedMessages: [String] = []
        var invocationCount = 0
        let controller = HelloAgentController(
            settings: settings,
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            runInteraction: { message in
                invocationCount += 1
                receivedMessages.append(message.value)
                if invocationCount == 1 {
                    started.fulfill()
                    await self.fulfillment(of: [release], timeout: 1)
                    return .failed(.cliExecutionFailed)
                }
                return .succeeded
            }
        )

        controller.runNow()
        await fulfillment(of: [started], timeout: 1)
        controller.runScheduledInteraction()
        XCTAssertTrue(settings.updateWakeMessage("下一次互動訊息"))
        release.fulfill()

        await retryDelay.waitUntilSleeping()
        let requestedDurations = await retryDelay.requestedDurations
        XCTAssertEqual(requestedDurations, [.seconds(5 * 60)])
        await retryDelay.triggerTimeout()
        await eventually { controller.state == .succeeded }

        XCTAssertEqual(invocationCount, 2)
        XCTAssertEqual(receivedMessages, ["排程訊息快照", "排程訊息快照"])
    }

    @MainActor
    func test取消共用中的排程會停止互動且不重試() async {
        let retryDelay = ManualSleeper()
        let started = expectation(description: "manual interaction started")
        var invocationCount = 0
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            runInteraction: { _ in
                invocationCount += 1
                started.fulfill()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return .cancelled
            }
        )

        controller.runNow()
        await fulfillment(of: [started], timeout: 1)
        controller.runScheduledInteraction()
        controller.cancelInteraction()
        await eventually { controller.state == .cancelled }
        await Task.yield()

        XCTAssertEqual(invocationCount, 1)
        let requestedDurations = await retryDelay.requestedDurations
        XCTAssertEqual(requestedDurations, [])
    }

    @MainActor
    func test取消由排程啟動的互動會停止且不重試() async {
        let retryDelay = ManualSleeper()
        let started = expectation(description: "scheduled interaction started")
        var invocationCount = 0
        let controller = HelloAgentController(
            settings: WakeMessageSettings(),
            retryDelay: { duration in try await retryDelay.sleep(for: duration) },
            runInteraction: { _ in
                invocationCount += 1
                started.fulfill()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return .cancelled
            }
        )

        controller.runScheduledInteraction()
        await fulfillment(of: [started], timeout: 1)
        controller.cancelInteraction()
        await eventually { controller.state == .cancelled }
        await Task.yield()

        XCTAssertEqual(invocationCount, 1)
        let requestedDurations = await retryDelay.requestedDurations
        XCTAssertEqual(requestedDurations, [])
    }
}

final class CodexCLIAdapterTests: XCTestCase {
    func test已取消工作在註冊終止等待前會立即完成() async {
        let termination = ProcessTermination()
        let gate = CancellationGate()
        let waitTask = Task {
            await gate.wait()
            return await termination.waitForStatus()
        }
        waitTask.cancel()
        await gate.waitUntilWaiting()
        await gate.open()

        let completed = expectation(description: "cancelled wait completed")
        Task {
            _ = await waitTask.value
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 1)

        let status = await waitTask.value
        XCTAssertNil(status)
    }

    func testGUI啟動時仍能找到使用者本機Codex() throws {
        let fileManager = FileManager.default
        let fakeHome = fileManager.temporaryDirectory
            .appendingPathComponent("hello-agent-locator-test-\(UUID().uuidString)", isDirectory: true)
        let userLocalBin = fakeHome.appendingPathComponent(".local/bin", isDirectory: true)
        let fakeCodex = userLocalBin.appendingPathComponent("codex")
        try fileManager.createDirectory(at: userLocalBin, withIntermediateDirectories: true)
        fileManager.createFile(atPath: fakeCodex.path, contents: Data())
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCodex.path)
        addTeardownBlock { try? fileManager.removeItem(at: fakeHome) }

        let located = CodexCLIAdapter.locateExistingCodexCLI(
            environment: ["PATH": "/usr/bin:/bin"],
            homeDirectoryURL: fakeHome,
            fileManager: fileManager
        )

        XCTAssertEqual(located, fakeCodex)
    }

    func test結束碼零且非空最終訊息才是喚醒互動成功() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-success")
        removeOnTeardown(fixture.cleanupURL)
        let adapter = fixture.makeAdapter(exitStatus: 0, finalMessage: "OK")

        let outcome = await adapter.run(wakeMessage: .default)

        XCTAssertEqual(outcome, .succeeded)
        let arguments = try fixture.capturedArguments()
        XCTAssertEqual(arguments.first, "exec")
        XCTAssertTrue(arguments.contains("--ephemeral"))
        XCTAssertTrue(arguments.contains("--sandbox"))
        XCTAssertTrue(arguments.contains("read-only"))
        XCTAssertTrue(arguments.contains("--skip-git-repo-check"))
        XCTAssertEqual(argumentValue(after: "-C", in: arguments), fixture.workingDirectory.path)
        XCTAssertEqual(arguments.last, WakeMessage.default.value)
        XCTAssertFalse(arguments.contains("--full-auto"))
        XCTAssertFalse(arguments.contains("--approve-for-me"))
        XCTAssertFalse(arguments.contains("--dangerously-bypass-approvals-and-sandbox"))
        XCTAssertFalse(arguments.contains("--ask-for-approval"))
        XCTAssertFalse(arguments.contains("--model"))
        XCTAssertFalse(arguments.contains("--ignore-user-config"))
        XCTAssertFalse(arguments.contains("--profile"))
        XCTAssertFalse(arguments.contains("--config"))

        let capturedEnvironment = try fixture.capturedEnvironment()
        XCTAssertEqual(capturedEnvironment[0], "/tmp/existing-codex-home")
        XCTAssertEqual(capturedEnvironment[1], "preserved")

        guard let outputPath = argumentValue(after: "--output-last-message", in: arguments) else {
            return XCTFail("Codex adapter 必須提供暫存最終訊息路徑")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: outputPath),
            "讀取後必須刪除暫存最終訊息"
        )
    }

    func test不符合成功契約的結果依原因分類() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-failure")
        removeOnTeardown(fixture.cleanupURL)

        let nonzeroWithMessage = await fixture
            .makeAdapter(exitStatus: 9, finalMessage: "OK")
            .run(wakeMessage: .default)
        XCTAssertEqual(nonzeroWithMessage, .failed(.cliExecutionFailed))

        let nonzeroWithoutMessage = await fixture
            .makeAdapter(exitStatus: 9, finalMessage: nil)
            .run(wakeMessage: .default)
        XCTAssertEqual(nonzeroWithoutMessage, .failed(.cliExecutionFailed))

        let zeroWithBlankMessage = await fixture
            .makeAdapter(exitStatus: 0, finalMessage: "  \n")
            .run(wakeMessage: .default)
        XCTAssertEqual(zeroWithBlankMessage, .failed(.emptyResponse))
    }

    func test非零結束會分類認證失敗與需要核准() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-classification")
        removeOnTeardown(fixture.cleanupURL)

        let authenticationFailure = await fixture
            .makeAdapter(exitStatus: 1, standardError: "Not logged in")
            .run(wakeMessage: .default)
        XCTAssertEqual(authenticationFailure, .failed(.authenticationFailed))

        let approvalFailure = await fixture
            .makeAdapter(exitStatus: 1, standardError: "Approval is required")
            .run(wakeMessage: .default)
        XCTAssertEqual(approvalFailure, .failed(.approvalRequired))
    }

    func test分類結果不會包含原始標準錯誤內容() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-safe-summary")
        removeOnTeardown(fixture.cleanupURL)
        let rawStandardError = "approval required: private-token-should-never-be-shown"

        let outcome = await fixture
            .makeAdapter(exitStatus: 1, standardError: rawStandardError)
            .run(wakeMessage: .default)

        XCTAssertEqual(outcome, .failed(.approvalRequired))
        XCTAssertEqual(ImmediateRunState.failed(.approvalRequired).visibleText, "Codex 需要核准")
        XCTAssertFalse(ImmediateRunState.failed(.approvalRequired).visibleText.contains("private-token"))
    }

    func test不存在的CLI分類為找不到CLI() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-missing-cli")
        removeOnTeardown(fixture.cleanupURL)
        let adapter = CodexCLIAdapter(
            executableURL: fixture.workingDirectory.appendingPathComponent("missing-codex"),
            workingDirectoryURL: fixture.workingDirectory
        )

        let outcome = await adapter.run(wakeMessage: .default)

        XCTAssertEqual(outcome, .failed(.cliNotFound))
    }

    func test可控逾時會終止假CLI並分類為逾時() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-timeout")
        removeOnTeardown(fixture.cleanupURL)
        let sleeper = ManualSleeper()
        let adapter = fixture.makeAdapter(
            exitStatus: 0,
            runsUntilTerminated: true,
            ignoresTermination: true,
            sleep: { duration in try await sleeper.sleep(for: duration) }
        )

        let outcomeTask = Task { await adapter.run(wakeMessage: .default) }
        XCTAssertTrue(try fixture.waitForStartMarker())
        await sleeper.waitUntilSleeping()
        let requestedDurations = await sleeper.requestedDurations
        XCTAssertEqual(requestedDurations, [.seconds(5 * 60)])
        await sleeper.triggerTimeout()
        let outcome = await outcomeTask.value

        XCTAssertEqual(outcome, .failed(.timedOut))
        XCTAssertTrue(try fixture.waitForTerminationMarker())
    }

    func test取消會終止假CLI並回傳已取消() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-cancel")
        removeOnTeardown(fixture.cleanupURL)
        let adapter = fixture.makeAdapter(exitStatus: 0, runsUntilTerminated: true)

        let task = Task { await adapter.run(wakeMessage: .default) }
        XCTAssertTrue(try fixture.waitForStartMarker())
        task.cancel()
        let outcome = await task.value

        XCTAssertEqual(outcome, .cancelled)
        XCTAssertTrue(try fixture.waitForTerminationMarker())
    }
}

private final class FakeCodexFixture {
    let workingDirectory: URL
    var cleanupURL: URL { rootDirectory }

    private let rootDirectory: URL
    private let executableURL: URL
    private let argumentsCaptureURL: URL
    private let environmentCaptureURL: URL
    private let startMarkerURL: URL
    private let terminationMarkerURL: URL

    init(name: String) throws {
        let fileManager = FileManager.default
        rootDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("hello-agent-\(name)-\(UUID().uuidString)", isDirectory: true)
        workingDirectory = rootDirectory.appendingPathComponent("isolated-workspace", isDirectory: true)
        executableURL = rootDirectory.appendingPathComponent("fake-codex")
        argumentsCaptureURL = rootDirectory.appendingPathComponent("arguments.txt")
        environmentCaptureURL = rootDirectory.appendingPathComponent("environment.txt")
        startMarkerURL = rootDirectory.appendingPathComponent("started")
        terminationMarkerURL = rootDirectory.appendingPathComponent("terminated")

        try fileManager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        : > "$HELLO_AGENT_FAKE_ARGUMENTS_CAPTURE"
        output_path=""
        previous=""
        for argument in "$@"; do
          printf '%s\\n' "$argument" >> "$HELLO_AGENT_FAKE_ARGUMENTS_CAPTURE"
          if [ "$previous" = "--output-last-message" ]; then
            output_path="$argument"
          fi
          previous="$argument"
        done
        printf '%s\\n%s\\n' "$CODEX_HOME" "$HELLO_AGENT_AUTH_SENTINEL" > "$HELLO_AGENT_FAKE_ENVIRONMENT_CAPTURE"
        if [ "${HELLO_AGENT_FAKE_RUN_UNTIL_TERMINATED:-0}" = "1" ]; then
          : > "$HELLO_AGENT_FAKE_START_MARKER"
          (
            parent_pid=$$
            while kill -0 "$parent_pid" 2>/dev/null; do sleep 0.01; done
            : > "$HELLO_AGENT_FAKE_TERMINATION_MARKER"
          ) &
          if [ "${HELLO_AGENT_FAKE_IGNORES_TERMINATION:-0}" = "1" ]; then
            trap '' TERM
          else
            trap 'exit 0' TERM
          fi
          while :; do :; done
        fi
        if [ -n "${HELLO_AGENT_FAKE_STANDARD_ERROR:-}" ]; then
          printf '%s' "$HELLO_AGENT_FAKE_STANDARD_ERROR" >&2
        fi
        if [ "${HELLO_AGENT_FAKE_HAS_FINAL_MESSAGE:-0}" = "1" ]; then
          printf '%s' "$HELLO_AGENT_FAKE_FINAL_MESSAGE" > "$output_path"
        fi
        exit "${HELLO_AGENT_FAKE_EXIT_STATUS:-98}"
        """
        try Data(script.utf8).write(to: executableURL)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)
    }

    func makeAdapter(
        exitStatus: Int,
        finalMessage: String? = nil,
        standardError: String? = nil,
        runsUntilTerminated: Bool = false,
        ignoresTermination: Bool = false,
        sleep: @escaping CodexCLIAdapter.Sleeper = { duration in try await Task.sleep(for: duration) }
    ) -> CodexCLIAdapter {
        var environment = ProcessInfo.processInfo.environment
        environment["HELLO_AGENT_FAKE_ARGUMENTS_CAPTURE"] = argumentsCaptureURL.path
        environment["HELLO_AGENT_FAKE_ENVIRONMENT_CAPTURE"] = environmentCaptureURL.path
        environment["HELLO_AGENT_FAKE_EXIT_STATUS"] = String(exitStatus)
        environment["HELLO_AGENT_FAKE_HAS_FINAL_MESSAGE"] = finalMessage == nil ? "0" : "1"
        environment["HELLO_AGENT_FAKE_FINAL_MESSAGE"] = finalMessage
        environment["HELLO_AGENT_FAKE_STANDARD_ERROR"] = standardError
        environment["HELLO_AGENT_FAKE_RUN_UNTIL_TERMINATED"] = runsUntilTerminated ? "1" : "0"
        environment["HELLO_AGENT_FAKE_IGNORES_TERMINATION"] = ignoresTermination ? "1" : "0"
        environment["HELLO_AGENT_FAKE_START_MARKER"] = startMarkerURL.path
        environment["HELLO_AGENT_FAKE_TERMINATION_MARKER"] = terminationMarkerURL.path
        environment["CODEX_HOME"] = "/tmp/existing-codex-home"
        environment["HELLO_AGENT_AUTH_SENTINEL"] = "preserved"

        return CodexCLIAdapter(
            executableURL: executableURL,
            workingDirectoryURL: workingDirectory,
            environment: environment,
            sleep: sleep
        )
    }

    func capturedArguments() throws -> [String] {
        try String(contentsOf: argumentsCaptureURL, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
    }

    func capturedEnvironment() throws -> [String] {
        try String(contentsOf: environmentCaptureURL, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
    }

    func remove() {
        try? FileManager.default.removeItem(at: rootDirectory)
    }

    func waitForStartMarker() throws -> Bool {
        try waitForFile(at: startMarkerURL)
    }

    func waitForTerminationMarker() throws -> Bool {
        try waitForFile(at: terminationMarkerURL)
    }

    private func waitForFile(at url: URL) throws -> Bool {
        for _ in 0 ..< 100 {
            if FileManager.default.fileExists(atPath: url.path) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return false
    }
}

private func argumentValue(after flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
        return nil
    }
    return arguments[index + 1]
}

private extension XCTestCase {
    func removeOnTeardown(_ directory: URL) {
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    }
}

private actor ManualSleeper {
    private var requestedDurationsStorage: [Duration] = []
    private var timeoutContinuations: [CheckedContinuation<Void, Error>] = []
    private var sleepWaiters: [CheckedContinuation<Void, Never>] = []

    var requestedDurations: [Duration] {
        requestedDurationsStorage
    }

    func sleep(for duration: Duration) async throws {
        requestedDurationsStorage.append(duration)
        let waiters = sleepWaiters
        sleepWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
        try await withCheckedThrowingContinuation { continuation in
            timeoutContinuations.append(continuation)
        }
    }

    func waitUntilSleeping() async {
        guard timeoutContinuations.isEmpty else {
            return
        }
        await withCheckedContinuation { continuation in
            sleepWaiters.append(continuation)
        }
    }

    func triggerTimeout() {
        guard !timeoutContinuations.isEmpty else {
            return
        }
        timeoutContinuations.removeFirst().resume()
    }
}

private actor CancellationGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var waitingContinuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            waitingContinuation?.resume()
            waitingContinuation = nil
        }
    }

    func waitUntilWaiting() async {
        guard continuation == nil else {
            return
        }
        await withCheckedContinuation { continuation in
            waitingContinuation = continuation
        }
    }

    func open() {
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume()
    }
}

@MainActor
private func eventually(
    timeout: Duration = .seconds(1),
    condition: @escaping () -> Bool
) async {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() && clock.now < deadline {
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertTrue(condition())
}
