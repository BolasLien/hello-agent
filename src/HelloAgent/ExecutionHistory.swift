import Foundation

enum ExecutionSource: String, Codable, Equatable, Hashable {
    case immediate
    case scheduled

    var displayName: String {
        switch self {
        case .immediate:
            return "立即執行"
        case .scheduled:
            return "喚醒排程"
        }
    }
}

enum ExecutionResult: Codable, Equatable {
    case succeeded
    case failed(WakeInteractionFailure)
    case cancelled
    case interrupted
    case missedSchedule

    private enum Kind: String, Codable {
        case succeeded
        case failed
        case cancelled
        case interrupted
        case missedSchedule
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case failure
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .succeeded:
            self = .succeeded
        case .failed:
            self = .failed(try container.decode(WakeInteractionFailure.self, forKey: .failure))
        case .cancelled:
            self = .cancelled
        case .interrupted:
            self = .interrupted
        case .missedSchedule:
            self = .missedSchedule
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .succeeded:
            try container.encode(Kind.succeeded, forKey: .kind)
        case .failed(let failure):
            try container.encode(Kind.failed, forKey: .kind)
            try container.encode(failure, forKey: .failure)
        case .cancelled:
            try container.encode(Kind.cancelled, forKey: .kind)
        case .interrupted:
            try container.encode(Kind.interrupted, forKey: .kind)
        case .missedSchedule:
            try container.encode(Kind.missedSchedule, forKey: .kind)
        }
    }

    var displayText: String {
        switch self {
        case .succeeded:
            return "喚醒互動成功"
        case .failed(let failure):
            return failure.summary
        case .cancelled:
            return "互動已取消"
        case .interrupted:
            return "互動中斷"
        case .missedSchedule:
            return "錯過排程"
        }
    }
}

struct ExecutionRecord: Codable, Equatable, Identifiable {
    let id: UUID
    let timestamp: Date
    let source: ExecutionSource
    let result: ExecutionResult
    let attemptCount: Int
    let errorSummary: String?

    init(
        id: UUID = UUID(),
        timestamp: Date,
        source: ExecutionSource,
        result: ExecutionResult,
        attemptCount: Int,
        errorSummary: String?
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.result = result
        self.attemptCount = attemptCount
        self.errorSummary = errorSummary
    }
}

struct PendingExecutionInteraction: Codable, Equatable {
    let id: UUID
    let startedAt: Date
    let source: ExecutionSource
    var attemptCount: Int

    init(
        id: UUID,
        startedAt: Date,
        source: ExecutionSource,
        attemptCount: Int = 0
    ) {
        self.id = id
        self.startedAt = startedAt
        self.source = source
        self.attemptCount = attemptCount
    }
}

struct ExecutionHistoryState: Codable, Equatable {
    var records: [ExecutionRecord]
    var pendingInteractions: [PendingExecutionInteraction]
}

@MainActor
protocol ExecutionHistoryStoring: AnyObject {
    func loadExecutionHistory() -> ExecutionHistoryState?
    func saveExecutionHistory(_ state: ExecutionHistoryState)
}

@MainActor
final class UserDefaultsExecutionHistoryStore: ExecutionHistoryStoring {
    private let defaults: UserDefaults
    private let key: String

    init(
        defaults: UserDefaults = .standard,
        key: String = "dev.bolas.hello-agent.execution-history"
    ) {
        self.defaults = defaults
        self.key = key
    }

    func loadExecutionHistory() -> ExecutionHistoryState? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }
        return try? JSONDecoder().decode(ExecutionHistoryState.self, from: data)
    }

    func saveExecutionHistory(_ state: ExecutionHistoryState) {
        guard let data = try? JSONEncoder().encode(state) else {
            return
        }
        defaults.set(data, forKey: key)
    }
}

@MainActor
final class ExecutionHistory {
    typealias Clock = () -> Date

    private static let retentionDays = -30

    private let storage: ExecutionHistoryStoring
    private let clock: Clock
    private let calendar: Calendar
    private var pendingInteractions: [PendingExecutionInteraction]

    private var storedRecords: [ExecutionRecord]

    var records: [ExecutionRecord] {
        discardExpiredRecords()
        return storedRecords
    }

    init(
        storage: ExecutionHistoryStoring? = nil,
        clock: @escaping Clock = Date.init,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        let storage = storage ?? UserDefaultsExecutionHistoryStore()
        let state = storage.loadExecutionHistory() ?? ExecutionHistoryState(
            records: [],
            pendingInteractions: []
        )
        self.storage = storage
        self.clock = clock
        self.calendar = calendar
        storedRecords = state.records
        pendingInteractions = state.pendingInteractions
        discardExpiredRecords()
        recoverInterruptedInteraction()
        persist()
    }

    func beginInteraction(source: ExecutionSource, initialAttemptCount: Int = 0) -> UUID {
        let id = UUID()
        pendingInteractions.append(PendingExecutionInteraction(
            id: id,
            startedAt: clock(),
            source: source,
            attemptCount: initialAttemptCount
        ))
        persist()
        return id
    }

    func recordAttempt(for id: UUID) {
        guard let pendingIndex = pendingInteractions.firstIndex(where: { $0.id == id }) else {
            return
        }

        pendingInteractions[pendingIndex].attemptCount += 1
        persist()
    }

    func completeInteraction(
        id: UUID,
        source: ExecutionSource,
        outcome: WakeInteractionOutcome,
        attemptCount: Int
    ) {
        guard let pendingIndex = pendingInteractions.firstIndex(where: { $0.id == id }) else {
            return
        }

        pendingInteractions.remove(at: pendingIndex)
        appendRecord(
            ExecutionRecord(
                timestamp: clock(),
                source: source,
                result: ExecutionResult(outcome: outcome),
                attemptCount: attemptCount,
                errorSummary: outcome.errorSummary
            )
        )
    }

    func recordMissedSchedule(at timestamp: Date) {
        appendRecord(
            ExecutionRecord(
                timestamp: timestamp,
                source: .scheduled,
                result: .missedSchedule,
                attemptCount: 0,
                errorSummary: nil
            )
        )
    }

    private func recoverInterruptedInteraction() {
        guard !pendingInteractions.isEmpty else {
            return
        }

        let interruptedInteractions = pendingInteractions
        pendingInteractions.removeAll()
        for pendingInteraction in interruptedInteractions {
            appendRecord(
                ExecutionRecord(
                    timestamp: pendingInteraction.startedAt,
                    source: pendingInteraction.source,
                    result: .interrupted,
                    attemptCount: pendingInteraction.attemptCount,
                    errorSummary: nil
                )
            )
        }
    }

    private func appendRecord(_ record: ExecutionRecord) {
        storedRecords.append(record)
        discardExpiredRecords()
        storedRecords.sort { $0.timestamp > $1.timestamp }
        persist()
    }

    private func discardExpiredRecords() {
        guard let cutoff = calendar.date(byAdding: .day, value: Self.retentionDays, to: clock()) else {
            return
        }
        let recordCount = storedRecords.count
        storedRecords.removeAll { $0.timestamp < cutoff }
        if storedRecords.count != recordCount {
            persist()
        }
    }

    private func persist() {
        storage.saveExecutionHistory(ExecutionHistoryState(
            records: storedRecords,
            pendingInteractions: pendingInteractions
        ))
    }
}

private extension ExecutionResult {
    init(outcome: WakeInteractionOutcome) {
        switch outcome {
        case .succeeded:
            self = .succeeded
        case .failed(let failure):
            self = .failed(failure)
        case .cancelled:
            self = .cancelled
        }
    }
}

private extension WakeInteractionOutcome {
    var errorSummary: String? {
        guard case .failed(let failure) = self else {
            return nil
        }
        return failure.summary
    }
}
