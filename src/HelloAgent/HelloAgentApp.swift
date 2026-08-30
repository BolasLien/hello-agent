import AppKit
import SwiftUI

@main
struct HelloAgentApp: App {
    @StateObject private var viewModel = HelloAgentViewModel()

    var body: some Scene {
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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                settingsHeader
                statusMetrics
                nextAction
                dailySchedule
                wakeMessage
                generalSettings
                executionHistory
            }
            .padding(28)
        }
        .frame(width: 720, height: 760)
    }

    private var settingsHeader: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("今天的 Hello Agent")
                    .font(.system(size: 28, weight: .bold))
                Text(viewModel.scheduleIsEnabled ? "你的喚醒排程已準備好。" : "開啟排程後，Hello Agent 會依你的作息喚醒 Codex。")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            SettingsStatusBadge(
                title: viewModel.scheduleIsEnabled ? "準備就緒" : "排程已停用",
                systemImage: viewModel.scheduleIsEnabled ? "checkmark.circle.fill" : "pause.circle.fill",
                tint: viewModel.scheduleIsEnabled ? .green : .orange
            )
        }
    }

    private var statusMetrics: some View {
        HStack(spacing: 12) {
            SettingsMetric(
                title: "下一次喚醒",
                value: viewModel.scheduleIsEnabled ? viewModel.nextRunDescription : "—",
                detail: viewModel.scheduleIsEnabled ? "依 Mac 目前時區" : "啟用排程後顯示",
                systemImage: "calendar"
            )
            SettingsMetric(
                title: "最近結果",
                value: viewModel.latestResultDescription,
                detail: viewModel.immediateRunState.visibleText,
                systemImage: "checkmark.seal.fill"
            )
        }
    }

    private var nextAction: some View {
        GroupBox("下一步") {
            HStack(spacing: 16) {
                Image(systemName: "sunrise.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.yellow)
                    .frame(width: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.immediateRunState == .inProgress ? "Codex 正在進行喚醒互動" : "想現在確認一次嗎？")
                        .font(.headline)
                    Text(viewModel.immediateRunState == .inProgress ? "你可以隨時取消這次互動。" : "立即執行會使用目前的喚醒訊息，可能消耗額度。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(viewModel.immediateRunState == .inProgress ? "取消執行" : "立即執行") {
                    if viewModel.immediateRunState == .inProgress {
                        viewModel.cancelInteraction()
                    } else {
                        viewModel.runNow()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(8)
        }
    }

    private var dailySchedule: some View {
        GroupBox("日常設定") {
            VStack(alignment: .leading, spacing: 14) {
                Toggle(
                    "啟用喚醒排程",
                    isOn: Binding(
                        get: { viewModel.scheduleIsEnabled },
                        set: viewModel.setScheduleEnabled
                    )
                )
                .font(.headline)

                Divider()

                HStack {
                    DatePicker(
                        "執行時間",
                        selection: Binding(
                            get: { viewModel.scheduleTime },
                            set: viewModel.setScheduleTime
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    Spacer()
                    Text("每個選定的本地日期最多一次")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    ForEach(ScheduledWeekday.allCases, id: \.self) { weekday in
                        Toggle(
                            weekday.displayName,
                            isOn: Binding(
                                get: { viewModel.isWeekdaySelected(weekday) },
                                set: { viewModel.setWeekday(weekday, isSelected: $0) }
                            )
                        )
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .padding(8)
        }
    }

    private var wakeMessage: some View {
        GroupBox("喚醒訊息") {
            VStack(alignment: .leading, spacing: 10) {
                Text("這段訊息會在立即執行與喚醒排程時送給 Codex。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextEditor(text: $viewModel.wakeMessageDraft)
                    .font(.body)
                    .frame(minHeight: 110)
                    .padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                    .accessibilityLabel("喚醒訊息")

                if let validationMessage = viewModel.settingsValidationMessage {
                    Text(validationMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                HStack {
                    Text("執行紀錄不會保存完整訊息或 Codex 回覆。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("儲存喚醒訊息") {
                        viewModel.saveWakeMessage()
                    }
                }
            }
            .padding(8)
        }
    }

    private var generalSettings: some View {
        GroupBox("保持準備就緒") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    "登入 Mac 時自動啟動 Hello Agent",
                    isOn: Binding(
                        get: { viewModel.loginAtLaunchEnabled },
                        set: viewModel.setLoginAtLaunchEnabled
                    )
                )

                if !viewModel.loginAtLaunchEnabled {
                    Text("關閉登入時啟動時，Hello Agent 必須保持執行，喚醒排程才能觸發。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                if let loginAtLaunchWarning = viewModel.loginAtLaunchWarning {
                    Text(loginAtLaunchWarning)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                if let notificationWarning = viewModel.notificationWarning {
                    Divider()
                    Text(notificationWarning)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Button("允許通知") {
                        viewModel.requestNotificationAuthorization()
                    }
                }
            }
            .padding(8)
        }
    }

    private var executionHistory: some View {
        GroupBox("執行紀錄（最近 30 天）") {
            VStack(alignment: .leading, spacing: 10) {
                if viewModel.executionRecords.isEmpty {
                    Text("尚無執行紀錄")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.executionRecords) { record in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(record.source.displayName)：\(record.result.displayText)（嘗試 \(record.attemptCount) 次）")
                                .font(.subheadline.weight(.medium))
                            Text(record.timestamp, format: .dateTime.year().month().day().hour().minute())
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if let errorSummary = record.errorSummary {
                                Text(errorSummary)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(8)
        }
    }
}

private struct SettingsMetric: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.indigo)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct SettingsStatusBadge: View {
    let title: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.12), in: Capsule())
    }
}
