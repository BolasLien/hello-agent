import Foundation

struct WakeMessage: Equatable {
    static let `default` = WakeMessage(validatedValue: "只需回覆 OK，不要執行任何操作")

    let value: String

    init?(_ candidate: String) {
        let normalizedValue = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedValue.isEmpty else {
            return nil
        }
        value = normalizedValue
    }

    private init(validatedValue: String) {
        value = validatedValue
    }
}

final class WakeMessageSettings {
    static let defaultMessage = WakeMessage.default.value

    private(set) var wakeMessage: WakeMessage

    init(wakeMessage: String = WakeMessageSettings.defaultMessage) {
        self.wakeMessage = WakeMessage(wakeMessage) ?? .default
    }

    @discardableResult
    func updateWakeMessage(_ candidate: String) -> Bool {
        guard let wakeMessage = WakeMessage(candidate) else {
            return false
        }

        self.wakeMessage = wakeMessage
        return true
    }
}

enum ScheduledWeekday: Int, CaseIterable, Codable, Hashable {
    case sunday = 1
    case monday
    case tuesday
    case wednesday
    case thursday
    case friday
    case saturday

    var displayName: String {
        switch self {
        case .sunday:
            return "週日"
        case .monday:
            return "週一"
        case .tuesday:
            return "週二"
        case .wednesday:
            return "週三"
        case .thursday:
            return "週四"
        case .friday:
            return "週五"
        case .saturday:
            return "週六"
        }
    }

    static let weekdays: Set<ScheduledWeekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
}

struct WakeSchedule: Codable, Equatable {
    static let `default` = WakeSchedule(
        isEnabled: false,
        hour: 6,
        minute: 30,
        weekdays: ScheduledWeekday.weekdays,
        claimedLocalDates: []
    )

    var isEnabled: Bool
    var hour: Int
    var minute: Int
    var weekdays: Set<ScheduledWeekday>

    // This is the minimum durable state needed to enforce the once-per-local-date
    // scheduling guarantee. It deliberately contains no wake message, response, or CLI output.
    var claimedLocalDates: Set<String>
}

@MainActor
protocol WakeScheduleStoring: AnyObject {
    func loadWakeSchedule() -> WakeSchedule?
    func saveWakeSchedule(_ schedule: WakeSchedule)
}

final class UserDefaultsWakeScheduleStore: WakeScheduleStoring {
    private let defaults: UserDefaults
    private let key: String

    init(
        defaults: UserDefaults = .standard,
        key: String = "dev.bolas.hello-agent.wake-schedule"
    ) {
        self.defaults = defaults
        self.key = key
    }

    func loadWakeSchedule() -> WakeSchedule? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(WakeSchedule.self, from: data)
    }

    func saveWakeSchedule(_ schedule: WakeSchedule) {
        guard let data = try? JSONEncoder().encode(schedule) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}

@MainActor
final class WakeScheduleSettings {
    private let storage: WakeScheduleStoring
    private(set) var schedule: WakeSchedule

    init(storage: WakeScheduleStoring? = nil) {
        let storage = storage ?? UserDefaultsWakeScheduleStore()
        self.storage = storage
        schedule = storage.loadWakeSchedule() ?? .default
    }

    func setEnabled(_ isEnabled: Bool) {
        schedule.isEnabled = isEnabled
        persist()
    }

    func setTime(hour: Int, minute: Int) {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            return
        }
        schedule.hour = hour
        schedule.minute = minute
        persist()
    }

    func setWeekday(_ weekday: ScheduledWeekday, isSelected: Bool) {
        if isSelected {
            schedule.weekdays.insert(weekday)
        } else {
            schedule.weekdays.remove(weekday)
        }
        persist()
    }

    func claim(localDate: String) {
        schedule.claimedLocalDates.insert(localDate)
        persist()
    }

    private func persist() {
        storage.saveWakeSchedule(schedule)
    }
}

@MainActor
final class WakeScheduleCoordinator {
    typealias Clock = () -> Date
    typealias CalendarProvider = () -> Calendar
    typealias InteractionRunner = () -> Void

    private let settings: WakeScheduleSettings
    private let clock: Clock
    private let calendarProvider: CalendarProvider
    private let runInteraction: InteractionRunner

    init(
        settings: WakeScheduleSettings,
        clock: @escaping Clock = Date.init,
        calendarProvider: @escaping CalendarProvider = { .autoupdatingCurrent },
        runInteraction: @escaping InteractionRunner
    ) {
        self.settings = settings
        self.clock = clock
        self.calendarProvider = calendarProvider
        self.runInteraction = runInteraction
    }

    func evaluateDueSchedule() {
        let schedule = settings.schedule
        guard schedule.isEnabled else {
            return
        }

        let now = clock()
        let calendar = calendarProvider()
        guard let weekday = ScheduledWeekday(rawValue: calendar.component(.weekday, from: now)),
              schedule.weekdays.contains(weekday),
              calendar.component(.hour, from: now) == schedule.hour,
              calendar.component(.minute, from: now) == schedule.minute else {
            return
        }

        let localDate = Self.localDateKey(for: now, calendar: calendar)
        guard !schedule.claimedLocalDates.contains(localDate) else {
            return
        }

        // Persist the claim before starting the interaction so repeated timer ticks,
        // wall-clock rollback, and timezone rollback cannot invoke it twice.
        settings.claim(localDate: localDate)
        runInteraction()
    }

    func nextRun() -> Date? {
        let now = clock()
        let calendar = calendarProvider()
        let schedule = settings.schedule
        guard schedule.isEnabled, !schedule.weekdays.isEmpty else {
            return nil
        }

        let today = calendar.startOfDay(for: now)
        for dayOffset in 0...7 {
            guard let candidateDay = calendar.date(byAdding: .day, value: dayOffset, to: today),
                  let weekday = ScheduledWeekday(rawValue: calendar.component(.weekday, from: candidateDay)),
                  schedule.weekdays.contains(weekday),
                  let candidate = calendar.date(
                    bySettingHour: schedule.hour,
                    minute: schedule.minute,
                    second: 0,
                    of: candidateDay
                  ) else {
                continue
            }

            if candidate > now {
                return candidate
            }
        }
        return nil
    }

    private static func localDateKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }
}
