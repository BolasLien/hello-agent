import AppKit
import SwiftUI

#if !PROTOTYPE
@main
struct HelloAgentApp: App {
    @StateObject private var viewModel = HelloAgentViewModel()

    var body: some Scene {
        applicationScenes
    }

    @SceneBuilder
    private var applicationScenes: some Scene {
        MenuBarExtra {
            HelloAgentMenu(viewModel: viewModel)
        } label: {
            Image(systemName: "sparkles")
                .accessibilityLabel("Hello Agent")
        }

        Settings {
            HelloAgentSettingsView(viewModel: viewModel)
        }
    }
}

private struct HelloAgentMenu: View {
    @ObservedObject var viewModel: HelloAgentViewModel

    var body: some View {
        Text("目標 Agent：Codex")
        Text(viewModel.immediateRunState.visibleText)
        Text("最近結果：\(viewModel.latestResultDescription)")
        Text(viewModel.scheduleIsEnabled ? "喚醒排程：已啟用" : "喚醒排程：已停用")
        Text("下次執行：\(viewModel.nextRunDescription)")

        Divider()

        if viewModel.immediateRunState == .inProgress {
            Button("取消執行") {
                viewModel.cancelInteraction()
            }
        } else {
            Button("立即執行（真實互動，可能消耗額度）") {
                viewModel.runNow()
            }
        }

        SettingsLink {
            Text("設定…")
        }

        Divider()

        Button("結束 Hello Agent") {
            NSApplication.shared.terminate(nil)
        }
    }
}

private struct HelloAgentSettingsView: View {
    @ObservedObject var viewModel: HelloAgentViewModel

    var body: some View {
        Form {
            Text("目標 Agent：Codex")

            TextEditor(text: $viewModel.wakeMessageDraft)
                .frame(minHeight: 100)
                .accessibilityLabel("喚醒訊息")

            if let validationMessage = viewModel.settingsValidationMessage {
                Text(validationMessage)
                    .foregroundStyle(.red)
            }

            Button("儲存喚醒訊息") {
                viewModel.saveWakeMessage()
            }

            Section("喚醒排程") {
                Toggle(
                    "啟用喚醒排程",
                    isOn: Binding(
                        get: { viewModel.scheduleIsEnabled },
                        set: viewModel.setScheduleEnabled
                    )
                )

                DatePicker(
                    "時間",
                    selection: Binding(
                        get: { viewModel.scheduleTime },
                        set: viewModel.setScheduleTime
                    ),
                    displayedComponents: .hourAndMinute
                )

                ForEach(ScheduledWeekday.allCases, id: \.self) { weekday in
                    Toggle(
                        weekday.displayName,
                        isOn: Binding(
                            get: { viewModel.isWeekdaySelected(weekday) },
                            set: { viewModel.setWeekday(weekday, isSelected: $0) }
                        )
                    )
                }
            }

            Section("登入時啟動") {
                Toggle(
                    "登入 Mac 時自動啟動 Hello Agent",
                    isOn: Binding(
                        get: { viewModel.loginAtLaunchEnabled },
                        set: viewModel.setLoginAtLaunchEnabled
                    )
                )

                if !viewModel.loginAtLaunchEnabled {
                    Text("關閉登入時啟動時，Hello Agent 必須保持執行，喚醒排程才能觸發。")
                        .foregroundStyle(.orange)
                }

                if let loginAtLaunchWarning = viewModel.loginAtLaunchWarning {
                    Text(loginAtLaunchWarning)
                        .foregroundStyle(.red)
                }
            }

            if let notificationWarning = viewModel.notificationWarning {
                Section("通知") {
                    Text(notificationWarning)
                        .foregroundStyle(.orange)
                    Button("允許通知") {
                        viewModel.requestNotificationAuthorization()
                    }
                }
            }

            Section("執行紀錄（最近 30 天）") {
                if viewModel.executionRecords.isEmpty {
                    Text("尚無執行紀錄")
                } else {
                    ForEach(viewModel.executionRecords) { record in
                        VStack(alignment: .leading) {
                            Text("\(record.source.displayName)：\(record.result.displayText)（嘗試 \(record.attemptCount) 次）")
                            Text(record.timestamp, format: .dateTime.year().month().day().hour().minute())
                                .foregroundStyle(.secondary)
                            if let errorSummary = record.errorSummary {
                                Text(errorSummary)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding()
        .frame(width: 460, height: 700)
    }
}
#endif
