import Foundation

enum WakeInteractionOutcome: Equatable {
    case success
    case failure
}

enum ImmediateRunState: Equatable {
    case idle
    case inProgress
    case succeeded
    case failed

    var visibleText: String {
        switch self {
        case .idle:
            return "尚未執行"
        case .inProgress:
            return "互動進行中"
        case .succeeded:
            return "喚醒互動成功"
        case .failed:
            return "喚醒互動失敗"
        }
    }
}

@MainActor
final class HelloAgentController {
    typealias InteractionRunner = (WakeMessage) async -> WakeInteractionOutcome

    let settings: WakeMessageSettings
    private let runInteraction: InteractionRunner

    private(set) var state: ImmediateRunState = .idle
    var onStateChange: ((ImmediateRunState) -> Void)?

    init(
        settings: WakeMessageSettings,
        runInteraction: @escaping InteractionRunner
    ) {
        self.settings = settings
        self.runInteraction = runInteraction
    }

    func runNow() async {
        transition(to: .inProgress)
        let outcome = await runInteraction(settings.wakeMessage)
        transition(to: outcome == .success ? .succeeded : .failed)
    }

    private func transition(to newState: ImmediateRunState) {
        state = newState
        onStateChange?(newState)
    }
}
