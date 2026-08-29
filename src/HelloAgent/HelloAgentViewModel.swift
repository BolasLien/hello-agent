import Foundation
import SwiftUI

@MainActor
final class HelloAgentViewModel: ObservableObject {
    @Published private(set) var immediateRunState: ImmediateRunState = .idle
    @Published var wakeMessageDraft: String
    @Published private(set) var settingsValidationMessage: String?

    private let controller: HelloAgentController

    convenience init() {
        let settings = WakeMessageSettings()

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
            runInteraction: interactionRunner
        )
    }

    init(
        settings: WakeMessageSettings,
        runInteraction: @escaping HelloAgentController.InteractionRunner
    ) {
        wakeMessageDraft = settings.wakeMessage.value
        controller = HelloAgentController(
            settings: settings,
            runInteraction: runInteraction
        )
        controller.onStateChange = { [weak self] state in
            self?.immediateRunState = state
        }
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
