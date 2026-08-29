import Foundation
import XCTest
@testable import HelloAgent

final class WakeMessageSettingsTests: XCTestCase {
    func test預設喚醒訊息且拒絕空白編輯() {
        let settings = WakeMessageSettings()

        XCTAssertEqual(settings.wakeMessage.value, "只需回覆 OK，不要執行任何操作")
        XCTAssertFalse(settings.updateWakeMessage("  \n "))
        XCTAssertEqual(
            settings.wakeMessage.value,
            "只需回覆 OK，不要執行任何操作",
            "拒絕空白喚醒訊息後應保留原值"
        )
    }
}

final class HelloAgentControllerTests: XCTestCase {
    @MainActor
    func test立即執行會使用目前喚醒訊息並顯示結果() async {
        let settings = WakeMessageSettings()
        XCTAssertTrue(settings.updateWakeMessage("請喚醒目標 Agent"))

        var receivedMessage: String?
        let controller = HelloAgentController(
            settings: settings,
            runInteraction: { message in
                receivedMessage = message.value
                return .success
            }
        )
        var observedStates: [ImmediateRunState] = []
        controller.onStateChange = { observedStates.append($0) }

        await controller.runNow()

        XCTAssertEqual(receivedMessage, "請喚醒目標 Agent", "立即執行應使用目前喚醒訊息")
        XCTAssertEqual(observedStates, [.inProgress, .succeeded])
        XCTAssertEqual(controller.state, .succeeded)
    }
}

final class CodexCLIAdapterTests: XCTestCase {
    func testGUI啟動時仍能找到使用者本機Codex() throws {
        let fileManager = FileManager.default
        let fakeHome = fileManager.temporaryDirectory
            .appendingPathComponent("hello-agent-locator-test-\(UUID().uuidString)", isDirectory: true)
        let userLocalBin = fakeHome.appendingPathComponent(".local/bin", isDirectory: true)
        let fakeCodex = userLocalBin.appendingPathComponent("codex")
        try fileManager.createDirectory(at: userLocalBin, withIntermediateDirectories: true)
        fileManager.createFile(atPath: fakeCodex.path, contents: Data())
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCodex.path)
        addTeardownBlock { try? fileManager.removeItem(at: fakeHome) }

        let located = CodexCLIAdapter.locateExistingCodexCLI(
            environment: ["PATH": "/usr/bin:/bin"],
            homeDirectoryURL: fakeHome,
            fileManager: fileManager
        )

        XCTAssertEqual(located, fakeCodex)
    }

    func test結束碼零且非空最終訊息才是喚醒互動成功() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-success")
        addTeardownBlock { fixture.remove() }
        let adapter = fixture.makeAdapter(exitStatus: 0, finalMessage: "OK")

        let outcome = await adapter.run(wakeMessage: .default)

        XCTAssertEqual(outcome, .success)
        let arguments = try fixture.capturedArguments()
        XCTAssertEqual(arguments.first, "exec")
        XCTAssertTrue(arguments.contains("--ephemeral"))
        XCTAssertTrue(arguments.contains("--sandbox"))
        XCTAssertTrue(arguments.contains("read-only"))
        XCTAssertTrue(arguments.contains("--skip-git-repo-check"))
        XCTAssertEqual(argumentValue(after: "-C", in: arguments), fixture.workingDirectory.path)
        XCTAssertEqual(arguments.last, WakeMessage.default.value)
        XCTAssertFalse(arguments.contains("--full-auto"))
        XCTAssertFalse(arguments.contains("--approve-for-me"))
        XCTAssertFalse(arguments.contains("--dangerously-bypass-approvals-and-sandbox"))
        XCTAssertFalse(arguments.contains("--ask-for-approval"))
        XCTAssertFalse(arguments.contains("--model"))
        XCTAssertFalse(arguments.contains("--ignore-user-config"))
        XCTAssertFalse(arguments.contains("--profile"))
        XCTAssertFalse(arguments.contains("--config"))

        let capturedEnvironment = try fixture.capturedEnvironment()
        XCTAssertEqual(capturedEnvironment[0], "/tmp/existing-codex-home")
        XCTAssertEqual(capturedEnvironment[1], "preserved")

        guard let outputPath = argumentValue(after: "--output-last-message", in: arguments) else {
            return XCTFail("Codex adapter 必須提供暫存最終訊息路徑")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: outputPath),
            "讀取後必須刪除暫存最終訊息"
        )
    }

    func test不符合成功契約的結果都是喚醒互動失敗() async throws {
        let fixture = try FakeCodexFixture(name: "adapter-failure")
        addTeardownBlock { fixture.remove() }

        let nonzeroWithMessage = await fixture
            .makeAdapter(exitStatus: 9, finalMessage: "OK")
            .run(wakeMessage: .default)
        XCTAssertEqual(nonzeroWithMessage, .failure)

        let nonzeroWithoutMessage = await fixture
            .makeAdapter(exitStatus: 9, finalMessage: nil)
            .run(wakeMessage: .default)
        XCTAssertEqual(nonzeroWithoutMessage, .failure)

        let zeroWithBlankMessage = await fixture
            .makeAdapter(exitStatus: 0, finalMessage: "  \n")
            .run(wakeMessage: .default)
        XCTAssertEqual(zeroWithBlankMessage, .failure)
    }
}

private final class FakeCodexFixture {
    let workingDirectory: URL

    private let rootDirectory: URL
    private let executableURL: URL
    private let argumentsCaptureURL: URL
    private let environmentCaptureURL: URL

    init(name: String) throws {
        let fileManager = FileManager.default
        rootDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("hello-agent-\(name)-\(UUID().uuidString)", isDirectory: true)
        workingDirectory = rootDirectory.appendingPathComponent("isolated-workspace", isDirectory: true)
        executableURL = rootDirectory.appendingPathComponent("fake-codex")
        argumentsCaptureURL = rootDirectory.appendingPathComponent("arguments.txt")
        environmentCaptureURL = rootDirectory.appendingPathComponent("environment.txt")

        try fileManager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        : > "$HELLO_AGENT_FAKE_ARGUMENTS_CAPTURE"
        output_path=""
        previous=""
        for argument in "$@"; do
          printf '%s\\n' "$argument" >> "$HELLO_AGENT_FAKE_ARGUMENTS_CAPTURE"
          if [ "$previous" = "--output-last-message" ]; then
            output_path="$argument"
          fi
          previous="$argument"
        done
        printf '%s\\n%s\\n' "$CODEX_HOME" "$HELLO_AGENT_AUTH_SENTINEL" > "$HELLO_AGENT_FAKE_ENVIRONMENT_CAPTURE"
        if [ "${HELLO_AGENT_FAKE_HAS_FINAL_MESSAGE:-0}" = "1" ]; then
          printf '%s' "$HELLO_AGENT_FAKE_FINAL_MESSAGE" > "$output_path"
        fi
        exit "${HELLO_AGENT_FAKE_EXIT_STATUS:-98}"
        """
        try Data(script.utf8).write(to: executableURL)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)
    }

    func makeAdapter(exitStatus: Int, finalMessage: String?) -> CodexCLIAdapter {
        var environment = ProcessInfo.processInfo.environment
        environment["HELLO_AGENT_FAKE_ARGUMENTS_CAPTURE"] = argumentsCaptureURL.path
        environment["HELLO_AGENT_FAKE_ENVIRONMENT_CAPTURE"] = environmentCaptureURL.path
        environment["HELLO_AGENT_FAKE_EXIT_STATUS"] = String(exitStatus)
        environment["HELLO_AGENT_FAKE_HAS_FINAL_MESSAGE"] = finalMessage == nil ? "0" : "1"
        environment["HELLO_AGENT_FAKE_FINAL_MESSAGE"] = finalMessage
        environment["CODEX_HOME"] = "/tmp/existing-codex-home"
        environment["HELLO_AGENT_AUTH_SENTINEL"] = "preserved"

        return CodexCLIAdapter(
            executableURL: executableURL,
            workingDirectoryURL: workingDirectory,
            environment: environment
        )
    }

    func capturedArguments() throws -> [String] {
        try String(contentsOf: argumentsCaptureURL, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
    }

    func capturedEnvironment() throws -> [String] {
        try String(contentsOf: environmentCaptureURL, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
    }

    func remove() {
        try? FileManager.default.removeItem(at: rootDirectory)
    }
}

private func argumentValue(after flag: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
        return nil
    }
    return arguments[index + 1]
}
