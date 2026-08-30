import Foundation
import SwiftUI

@MainActor
final class HelloAgentViewModel: ObservableObject {
    @Published private(set) var immediateRunState: ImmediateRunState = .idle
    @Published var wakeMessageDraft: String
    @Published private(set) var settingsValidationMessage: String?
    @Published private(set) var scheduleIsEnabled: Bool
    @Published private(set) var scheduleTime: Date
    @Published private(set) var scheduledWeekdays: Set<ScheduledWeekday>
    @Published private(set) var nextRunDescription: String
    @Published private(set) var executionRecords: [ExecutionRecord]
    @Published private(set) var latestResultDescription: String

    private let controller: HelloAgentController
    private let scheduleSettings: WakeScheduleSettings
    private let scheduleCoordinator: WakeScheduleCoordinator
    private let executionHistory: ExecutionHistory
    private let calendarProvider: WakeScheduleCoordinator.CalendarProvider
    private var schedulerTimer: Timer?

    convenience init() {
        let settings = WakeMessageSettings()
        let isUITesting = ProcessInfo.processInfo.arguments.contains("--hello-agent-ui-testing")
            || ProcessInfo.processInfo.arguments.contains("--hello-agent-ui-testing-hanging")
        let scheduleSettings = WakeScheduleSettings(
            storage: isUITesting ? InMemoryWakeScheduleStore() : UserDefaultsWakeScheduleStore()
        )
        let executionHistory = ExecutionHistory(
            storage: isUITesting ? InMemoryExecutionHistoryStore() : UserDefaultsExecutionHistoryStore()
        )

        let interactionRunner: HelloAgentController.InteractionRunner
        if ProcessInfo.processInfo.arguments.contains("--hello-agent-ui-testing-hanging") {
            interactionRunner = { _ in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return .cancelled
            }
        } else if ProcessInfo.processInfo.arguments.contains("--hello-agent-ui-testing") {
            interactionRunner = { _ in .succeeded }
        } else if let codexExecutableURL = CodexCLIAdapter.locateExistingCodexCLI() {
            let workspaceURL = Self.makeIsolatedWorkspace()
            let adapter = CodexCLIAdapter(
                executableURL: codexExecutableURL,
                workingDirectoryURL: workspaceURL
            )
            interactionRunner = { message in
                await adapter.run(wakeMessage: message)
            }
        } else {
            interactionRunner = { _ in .failed(.cliNotFound) }
        }

        self.init(
            settings: settings,
            scheduleSettings: scheduleSettings,
            executionHistory: executionHistory,
            runInteraction: interactionRunner
        )
    }

    init(
        settings: WakeMessageSettings,
        scheduleSettings: WakeScheduleSettings? = nil,
        executionHistory: ExecutionHistory? = nil,
        clock: @escaping WakeScheduleCoordinator.Clock = Date.init,
        calendarProvider: @escaping WakeScheduleCoordinator.CalendarProvider = { .autoupdatingCurrent },
        runInteraction: @escaping HelloAgentController.InteractionRunner
    ) {
        let scheduleSettings = scheduleSettings ?? WakeScheduleSettings()
        let executionHistory = executionHistory ?? ExecutionHistory()
        let schedule = scheduleSettings.schedule
        wakeMessageDraft = settings.wakeMessage.value
        scheduleIsEnabled = schedule.isEnabled
        scheduleTime = Self.date(hour: schedule.hour, minute: schedule.minute, calendar: calendarProvider())
        scheduledWeekdays = schedule.weekdays
        nextRunDescription = "—"
        executionRecords = executionHistory.records
        latestResultDescription = executionHistory.records.first?.result.displayText ?? "尚無紀錄"
        controller = HelloAgentController(
            settings: settings,
            executionHistory: executionHistory,
            runInteraction: runInteraction
        )
        self.scheduleSettings = scheduleSettings
        self.executionHistory = executionHistory
        self.calendarProvider = calendarProvider
        scheduleCoordinator = WakeScheduleCoordinator(
            settings: scheduleSettings,
            clock: clock,
            calendarProvider: calendarProvider,
            runInteraction: { [controller] in
                controller.runScheduledInteraction()
            }
        )
        controller.onStateChange = { [weak self] state in
            self?.immediateRunState = state
            self?.refreshExecutionHistory()
        }
        refreshSchedulePresentation()
        startSchedulerTimer()
    }

    deinit {
        schedulerTimer?.invalidate()
    }

    func saveWakeMessage() {
        guard controller.settings.updateWakeMessage(wakeMessageDraft) else {
            settingsValidationMessage = "喚醒訊息不可為空白"
            return
        }

        wakeMessageDraft = controller.settings.wakeMessage.value
        settingsValidationMessage = nil
    }

    func runNow() {
        controller.runNow()
    }

    func cancelInteraction() {
        controller.cancelInteraction()
    }

    func setScheduleEnabled(_ isEnabled: Bool) {
        scheduleSettings.setEnabled(isEnabled)
        scheduleIsEnabled = isEnabled
        refreshSchedulePresentation()
    }

    func setScheduleTime(_ date: Date) {
        let components = calendarProvider().dateComponents([.hour, .minute], from: date)
        guard let hour = components.hour, let minute = components.minute else {
            return
        }
        scheduleSettings.setTime(hour: hour, minute: minute)
        scheduleTime = Self.date(hour: hour, minute: minute, calendar: calendarProvider())
        refreshSchedulePresentation()
    }

    func isWeekdaySelected(_ weekday: ScheduledWeekday) -> Bool {
        scheduledWeekdays.contains(weekday)
    }

    func setWeekday(_ weekday: ScheduledWeekday, isSelected: Bool) {
        scheduleSettings.setWeekday(weekday, isSelected: isSelected)
        scheduledWeekdays = scheduleSettings.schedule.weekdays
        refreshSchedulePresentation()
    }

    func evaluateScheduledWake() {
        scheduleCoordinator.evaluateDueSchedule()
        refreshSchedulePresentation()
        refreshExecutionHistory()
    }

    private func startSchedulerTimer() {
        schedulerTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateScheduledWake()
            }
        }
    }

    private func refreshSchedulePresentation() {
        scheduleIsEnabled = scheduleSettings.schedule.isEnabled
        nextRunDescription = scheduleCoordinator.nextRun().map {
            Self.nextRunDescription(for: $0, calendar: calendarProvider())
        } ?? "—"
    }

    private func refreshExecutionHistory() {
        executionRecords = executionHistory.records
        latestResultDescription = executionRecords.first?.result.displayText ?? "尚無紀錄"
    }

    private static func date(hour: Int, minute: Int, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    private static func nextRunDescription(for date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "M月d日（EEE）HH:mm"
        return formatter.string(from: date)
    }

    private static func makeIsolatedWorkspace() -> URL {
        let fileManager = FileManager.default
        let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        let workspaceURL = applicationSupportURL
            .appendingPathComponent("Hello Agent", isDirectory: true)
            .appendingPathComponent("CodexWorkspace", isDirectory: true)
        try? fileManager.createDirectory(
            at: workspaceURL,
            withIntermediateDirectories: true
        )
        return workspaceURL
    }
}

@MainActor
private final class InMemoryWakeScheduleStore: WakeScheduleStoring {
    private var schedule: WakeSchedule?

    func loadWakeSchedule() -> WakeSchedule? {
        schedule
    }

    func saveWakeSchedule(_ schedule: WakeSchedule) {
        self.schedule = schedule
    }
}

@MainActor
private final class InMemoryExecutionHistoryStore: ExecutionHistoryStoring {
    private var state: ExecutionHistoryState?

    func loadExecutionHistory() -> ExecutionHistoryState? {
        state
    }

    func saveExecutionHistory(_ state: ExecutionHistoryState) {
        self.state = state
    }
}
