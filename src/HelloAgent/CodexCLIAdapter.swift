import Darwin
import Foundation

final class CodexCLIAdapter {
    typealias Sleeper = @Sendable (Duration) async throws -> Void
    private static let interactionTimeout: Duration = .seconds(5 * 60)

    private let executableURL: URL
    private let workingDirectoryURL: URL
    private let environment: [String: String]
    private let fileManager: FileManager
    private let sleep: Sleeper

    init(
        executableURL: URL,
        workingDirectoryURL: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        sleep: @escaping Sleeper = { duration in try await Task.sleep(for: duration) }
    ) {
        self.executableURL = executableURL
        self.workingDirectoryURL = workingDirectoryURL
        self.environment = environment
        self.fileManager = fileManager
        self.sleep = sleep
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
        let termination = ProcessTermination()
        process.terminationHandler = { terminatedProcess in
            termination.finish(with: terminatedProcess.terminationStatus)
        }
        let standardError = Pipe()
        let errorClassifier = StandardErrorClassifier()
        standardError.fileHandleForReading.readabilityHandler = { handle in
            guard let data = try? handle.read(upToCount: 1), let byte = data.first else {
                handle.readabilityHandler = nil
                return
            }
            errorClassifier.consume(byte)
        }
        process.standardError = standardError
        defer { standardError.fileHandleForReading.readabilityHandler = nil }

        do {
            try process.run()
            let event = try await waitForTermination(of: process, observing: termination)
            if event == .cancelled {
                return .cancelled
            }
            if event == .timedOut {
                return .failed(.timedOut)
            }
            guard case let .finished(terminationStatus) = event else {
                return .failed(.cliExecutionFailed)
            }
            guard terminationStatus == 0 else {
                standardError.fileHandleForReading.readabilityHandler = nil
                while let data = try? standardError.fileHandleForReading.read(upToCount: 1),
                    let byte = data.first {
                    errorClassifier.consume(byte)
                }
                return .failed(errorClassifier.failure ?? .cliExecutionFailed)
            }
            return try hasNonWhitespaceFinalMessage(at: outputURL)
                ? .succeeded
                : .failed(.emptyResponse)
        } catch {
            return .failed(classifyLaunchFailure(error))
        }
    }

    private func waitForTermination(
        of process: Process,
        observing termination: ProcessTermination
    ) async throws -> TerminationEvent {
        do {
            return try await withTaskCancellationHandler {
                try await withThrowingTaskGroup(of: TerminationEvent.self) { group in
                    group.addTask {
                        guard let terminationStatus = await termination.waitForStatus() else {
                            return .cancelled
                        }
                        return .finished(terminationStatus)
                    }
                    group.addTask {
                        try await self.sleep(Self.interactionTimeout)
                        return .timedOut
                    }

                    let event = try await group.next() ?? .cancelled
                    group.cancelAll()
                    if event == .timedOut {
                        forceStop(process)
                    }
                    return event
                }
            } onCancel: {
                forceStop(process)
            }
        } catch is CancellationError {
            return .cancelled
        }
    }

    private func forceStop(_ process: Process) {
        guard process.isRunning else {
            return
        }
        Darwin.kill(process.processIdentifier, SIGKILL)
    }

    private func hasNonWhitespaceFinalMessage(at url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        while let data = try handle.read(upToCount: 1), let byte = data.first {
            switch byte {
            case 9, 10, 11, 12, 13, 32:
                continue
            default:
                return true
            }
        }
        return false
    }

    private enum TerminationEvent: Equatable {
        case finished(Int32)
        case timedOut
        case cancelled
    }

    private func classifyLaunchFailure(_ error: Error) -> WakeInteractionFailure {
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileNoSuchFileError
            ? .cliNotFound
            : .cliExecutionFailed
    }

}

private final class StandardErrorClassifier: @unchecked Sendable {
    private let lock = NSLock()
    private var approvalStates: [Int]
    private var authenticationStates: [Int]
    private var sawApprovalRequirement = false
    private var sawAuthenticationFailure = false

    private static let approvalPatterns: [[UInt8]] = [
        Array("approval".utf8),
        Array("approve".utf8),
        Array("confirmation".utf8),
    ]
    private static let authenticationPatterns: [[UInt8]] = [
        Array("not logged in".utf8),
        Array("not authenticated".utf8),
        Array("authentication".utf8),
        Array("unauthorized".utf8),
        Array("api key".utf8),
    ]

    init() {
        approvalStates = [Int](repeating: 0, count: Self.approvalPatterns.count)
        authenticationStates = [Int](repeating: 0, count: Self.authenticationPatterns.count)
    }

    func consume(_ byte: UInt8) {
        lock.lock()
        defer { lock.unlock() }

        let normalizedByte = byte >= 65 && byte <= 90 ? byte + 32 : byte
        Self.advance(
            states: &approvalStates,
            patterns: Self.approvalPatterns,
            byte: normalizedByte,
            matched: &sawApprovalRequirement
        )
        Self.advance(
            states: &authenticationStates,
            patterns: Self.authenticationPatterns,
            byte: normalizedByte,
            matched: &sawAuthenticationFailure
        )
    }

    var failure: WakeInteractionFailure? {
        lock.lock()
        defer { lock.unlock() }

        if sawApprovalRequirement {
            return .approvalRequired
        }
        return sawAuthenticationFailure ? .authenticationFailed : nil
    }

    private static func advance(
        states: inout [Int],
        patterns: [[UInt8]],
        byte: UInt8,
        matched: inout Bool
    ) {
        for index in patterns.indices {
            let pattern = patterns[index]
            let state = states[index]
            if byte == pattern[state] {
                let nextState = state + 1
                if nextState == pattern.count {
                    matched = true
                    states[index] = 0
                } else {
                    states[index] = nextState
                }
            } else {
                states[index] = byte == pattern[0] ? 1 : 0
            }
        }
    }
}

final class ProcessTermination: @unchecked Sendable {
    private let lock = NSLock()
    private var status: Int32?
    private var continuation: CheckedContinuation<Int32?, Never>?

    func finish(with terminationStatus: Int32) {
        lock.lock()
        defer { lock.unlock() }

        if let continuation {
            self.continuation = nil
            continuation.resume(returning: terminationStatus)
        } else {
            status = terminationStatus
        }
    }

    func waitForStatus() async -> Int32? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.lock()
                defer { lock.unlock() }

                if let status {
                    continuation.resume(returning: status)
                } else if Task.isCancelled {
                    continuation.resume(returning: nil)
                } else {
                    self.continuation = continuation
                }
            }
        } onCancel: {
            cancelWait()
        }
    }

    private func cancelWait() {
        lock.lock()
        defer { lock.unlock() }

        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(returning: nil)
    }
}
