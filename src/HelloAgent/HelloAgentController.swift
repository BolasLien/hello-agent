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

    let settings: WakeMessageSettings
    private let runInteraction: InteractionRunner
    private var interactionTask: Task<Void, Never>?

    private(set) var state: ImmediateRunState = .idle
    var onStateChange: ((ImmediateRunState) -> Void)?

    init(
        settings: WakeMessageSettings,
        runInteraction: @escaping InteractionRunner
    ) {
        self.settings = settings
        self.runInteraction = runInteraction
    }

    func runNow() {
        startInteraction()
    }

    func runScheduledInteraction() {
        startInteraction()
    }

    private func startInteraction() {
        guard interactionTask == nil else {
            return
        }

        transition(to: .inProgress)
        let wakeMessage = settings.wakeMessage
        interactionTask = Task { [weak self, runInteraction] in
            let outcome = await runInteraction(wakeMessage)
            self?.finish(outcome)
        }
    }

    func cancelInteraction() {
        interactionTask?.cancel()
    }

    private func finish(_ outcome: WakeInteractionOutcome) {
        interactionTask = nil
        switch outcome {
        case .succeeded:
            transition(to: .succeeded)
        case .failed(let failure):
            transition(to: .failed(failure))
        case .cancelled:
            transition(to: .cancelled)
        }
    }

    private func transition(to newState: ImmediateRunState) {
        state = newState
        onStateChange?(newState)
    }
}
