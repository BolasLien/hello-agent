import Foundation

enum WakeInteractionFailure: CaseIterable, Codable, Equatable {
    case cliNotFound
    case authenticationFailed
    case approvalRequired
    case timedOut
    case cliExecutionFailed
    case emptyResponse

    var summary: String {
        switch self {
        case .cliNotFound:
            return "找不到 Codex CLI"
        case .authenticationFailed:
            return "Codex 未登入或認證失敗"
        case .approvalRequired:
            return "Codex 需要核准"
        case .timedOut:
            return "互動逾時"
        case .cliExecutionFailed:
            return "Codex 執行失敗"
        case .emptyResponse:
            return "Codex 回覆為空"
        }
    }
}

enum WakeInteractionOutcome: Equatable {
    case succeeded
    case failed(WakeInteractionFailure)
    case cancelled
}

enum ImmediateRunState: Equatable {
    case idle
    case inProgress
    case succeeded
    case failed(WakeInteractionFailure)
    case cancelled

    var visibleText: String {
        switch self {
        case .idle:
            return "尚未執行"
        case .inProgress:
            return "互動進行中"
        case .succeeded:
            return "喚醒互動成功"
        case .failed(let failure):
            return failure.summary
        case .cancelled:
            return "互動已取消"
        }
    }
}

@MainActor
final class HelloAgentController {
    typealias InteractionRunner = (WakeMessage) async -> WakeInteractionOutcome
    typealias RetryDelay = @Sendable (Duration) async throws -> Void

    private static let retryInterval: Duration = .seconds(5 * 60)
    private static let maximumScheduledAttempts = 3

    let settings: WakeMessageSettings
    private let runInteraction: InteractionRunner
    private let retryDelay: RetryDelay
    private let executionHistory: ExecutionHistory?
    private var interactionTask: Task<WakeInteractionOutcome, Never>?
    private var interactionID: UUID?
    private var scheduledTask: Task<Void, Never>?
    private var scheduledTaskID: UUID?

    private(set) var state: ImmediateRunState = .idle
    var onStateChange: ((ImmediateRunState) -> Void)?
    var onScheduledInteractionCompletion: ((WakeInteractionOutcome) -> Void)?

    init(
        settings: WakeMessageSettings,
        retryDelay: @escaping RetryDelay = { duration in try await Task.sleep(for: duration) },
        executionHistory: ExecutionHistory? = nil,
        runInteraction: @escaping InteractionRunner
    ) {
        self.settings = settings
        self.retryDelay = retryDelay
        self.executionHistory = executionHistory
        self.runInteraction = runInteraction
    }

    func runNow() {
        guard interactionTask == nil else {
            return
        }

        let historyID = executionHistory?.beginInteraction(
            source: .immediate,
            initialAttemptCount: 1
        )
        startInteraction(with: settings.wakeMessage) { [weak self] outcome in
            guard let historyID else {
                return
            }
            self?.executionHistory?.completeInteraction(
                id: historyID,
                source: .immediate,
                outcome: outcome,
                attemptCount: 1
            )
        }
    }

    func runScheduledInteraction() {
        guard scheduledTask == nil else {
            return
        }

        transition(to: .inProgress)
        let wakeMessageSnapshot = settings.wakeMessage
        let historyID = executionHistory?.beginInteraction(source: .scheduled)
        let taskID = UUID()
        scheduledTaskID = taskID
        scheduledTask = Task { [weak self] in
            guard let self else {
                return
            }
            let result = await self.runScheduledAttempts(
                using: wakeMessageSnapshot,
                historyID: historyID
            )
            if let historyID {
                self.executionHistory?.completeInteraction(
                    id: historyID,
                    source: .scheduled,
                    outcome: result.outcome,
                    attemptCount: result.attemptCount
                )
            }
            self.onScheduledInteractionCompletion?(result.outcome)
            self.finishScheduledInteraction(result.outcome, taskID: taskID)
        }
    }

    @discardableResult
    private func startInteraction(
        with wakeMessage: WakeMessage,
        onCompletion: ((WakeInteractionOutcome) -> Void)? = nil
    ) -> Task<WakeInteractionOutcome, Never> {
        transition(to: .inProgress)
        let taskID = UUID()
        interactionID = taskID
        let task = Task { [runInteraction] in
            let outcome = await runInteraction(wakeMessage)
            return Task.isCancelled ? .cancelled : outcome
        }
        interactionTask = task
        Task { [weak self] in
            let outcome = await task.value
            onCompletion?(outcome)
            self?.finishInteraction(outcome, taskID: taskID)
        }
        return task
    }

    func cancelInteraction() {
        interactionTask?.cancel()
        scheduledTask?.cancel()
    }

    private func runScheduledAttempts(
        using wakeMessage: WakeMessage,
        historyID: UUID?
    ) async -> ScheduledInteractionResult {
        for attempt in 0 ..< Self.maximumScheduledAttempts {
            guard !Task.isCancelled else {
                return ScheduledInteractionResult(outcome: .cancelled, attemptCount: attempt + 1)
            }

            if let historyID {
                executionHistory?.recordAttempt(for: historyID)
            }
            let outcome = await runOrShareInteraction(using: wakeMessage)
            guard !Task.isCancelled else {
                return ScheduledInteractionResult(outcome: .cancelled, attemptCount: attempt + 1)
            }

            switch outcome {
            case .succeeded, .cancelled:
                return ScheduledInteractionResult(outcome: outcome, attemptCount: attempt + 1)
            case .failed:
                guard attempt < Self.maximumScheduledAttempts - 1 else {
                    return ScheduledInteractionResult(outcome: outcome, attemptCount: attempt + 1)
                }
                do {
                    try await retryDelay(Self.retryInterval)
                } catch {
                    return ScheduledInteractionResult(outcome: .cancelled, attemptCount: attempt + 1)
                }
            }
        }

        return ScheduledInteractionResult(outcome: .cancelled, attemptCount: Self.maximumScheduledAttempts)
    }

    private func runOrShareInteraction(using wakeMessage: WakeMessage) async -> WakeInteractionOutcome {
        if let interactionTask {
            return await interactionTask.value
        }

        return await startInteraction(with: wakeMessage).value
    }

    private func finishInteraction(_ outcome: WakeInteractionOutcome, taskID: UUID) {
        guard interactionID == taskID else {
            return
        }

        interactionTask = nil
        interactionID = nil
        guard scheduledTask == nil else {
            return
        }
        transition(to: state(for: outcome))
    }

    private func finishScheduledInteraction(_ outcome: WakeInteractionOutcome, taskID: UUID) {
        guard scheduledTaskID == taskID else {
            return
        }

        scheduledTask = nil
        scheduledTaskID = nil
        transition(to: state(for: outcome))
    }

    private func state(for outcome: WakeInteractionOutcome) -> ImmediateRunState {
        switch outcome {
        case .succeeded:
            return .succeeded
        case .failed(let failure):
            return .failed(failure)
        case .cancelled:
            return .cancelled
        }
    }

    private func transition(to newState: ImmediateRunState) {
        state = newState
        onStateChange?(newState)
    }
}

private struct ScheduledInteractionResult {
    let outcome: WakeInteractionOutcome
    let attemptCount: Int
}
