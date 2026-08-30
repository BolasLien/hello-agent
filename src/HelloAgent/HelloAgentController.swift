import Foundation

enum WakeInteractionFailure: CaseIterable, Equatable {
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
    private var interactionTask: Task<WakeInteractionOutcome, Never>?
    private var interactionID: UUID?
    private var scheduledTask: Task<Void, Never>?
    private var scheduledTaskID: UUID?

    private(set) var state: ImmediateRunState = .idle
    var onStateChange: ((ImmediateRunState) -> Void)?

    init(
        settings: WakeMessageSettings,
        retryDelay: @escaping RetryDelay = { duration in try await Task.sleep(for: duration) },
        runInteraction: @escaping InteractionRunner
    ) {
        self.settings = settings
        self.retryDelay = retryDelay
        self.runInteraction = runInteraction
    }

    func runNow() {
        guard interactionTask == nil else {
            return
        }

        startInteraction(with: settings.wakeMessage)
    }

    func runScheduledInteraction() {
        guard scheduledTask == nil else {
            return
        }

        transition(to: .inProgress)
        let wakeMessageSnapshot = settings.wakeMessage
        let taskID = UUID()
        scheduledTaskID = taskID
        scheduledTask = Task { [weak self] in
            guard let self else {
                return
            }
            let outcome = await self.runScheduledAttempts(using: wakeMessageSnapshot)
            self.finishScheduledInteraction(outcome, taskID: taskID)
        }
    }

    @discardableResult
    private func startInteraction(with wakeMessage: WakeMessage) -> Task<WakeInteractionOutcome, Never> {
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
            self?.finishInteraction(outcome, taskID: taskID)
        }
        return task
    }

    func cancelInteraction() {
        interactionTask?.cancel()
        scheduledTask?.cancel()
    }

    private func runScheduledAttempts(using wakeMessage: WakeMessage) async -> WakeInteractionOutcome {
        for attempt in 0 ..< Self.maximumScheduledAttempts {
            guard !Task.isCancelled else {
                return .cancelled
            }

            let outcome = await runOrShareInteraction(using: wakeMessage)
            guard !Task.isCancelled else {
                return .cancelled
            }

            switch outcome {
            case .succeeded, .cancelled:
                return outcome
            case .failed:
                guard attempt < Self.maximumScheduledAttempts - 1 else {
                    return outcome
                }
                do {
                    try await retryDelay(Self.retryInterval)
                } catch {
                    return .cancelled
                }
            }
        }

        return .cancelled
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
