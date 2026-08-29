import Foundation

final class CodexCLIAdapter {
    private let executableURL: URL
    private let workingDirectoryURL: URL
    private let environment: [String: String]
    private let fileManager: FileManager

    init(
        executableURL: URL,
        workingDirectoryURL: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) {
        self.executableURL = executableURL
        self.workingDirectoryURL = workingDirectoryURL
        self.environment = environment
        self.fileManager = fileManager
    }

    static func locateExistingCodexCLI(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> URL? {
        let pathCandidates = environment["PATH", default: ""]
            .split(separator: ":", omittingEmptySubsequences: true)
            .map {
                URL(fileURLWithPath: String($0), isDirectory: true)
                    .appendingPathComponent("codex")
            }
        let candidates = pathCandidates + [
            homeDirectoryURL.appendingPathComponent(".local/bin/codex"),
        ]

        for candidate in candidates {
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    func run(wakeMessage: WakeMessage) async -> WakeInteractionOutcome {
        let outputURL = fileManager.temporaryDirectory
            .appendingPathComponent("hello-agent-final-message-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: outputURL) }

        let process = Process()
        process.executableURL = executableURL
        process.currentDirectoryURL = workingDirectoryURL
        process.environment = environment
        process.arguments = [
            "exec",
            "--ephemeral",
            "--sandbox", "read-only",
            "--skip-git-repo-check",
            "-C", workingDirectoryURL.path,
            "--output-last-message", outputURL.path,
            wakeMessage.value,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            let terminationStatus = try await runToTermination(process)
            let finalMessage = try String(contentsOf: outputURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return terminationStatus == 0 && !finalMessage.isEmpty ? .success : .failure
        } catch {
            return .failure
        }
    }

    private func runToTermination(_ process: Process) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { terminatedProcess in
                continuation.resume(returning: terminatedProcess.terminationStatus)
            }

            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
