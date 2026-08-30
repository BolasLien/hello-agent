import SwiftUI

// PROTOTYPE — Three settings-window directions for the question:
// "How should Hello Agent make its daily automation understandable at a glance?"
// Run the Debug app with `--hello-agent-settings-prototype`; use the bottom switcher.

#if DEBUG && PROTOTYPE
@main
struct HelloAgentSettingsPrototypeApp: App {
    var body: some Scene {
        WindowGroup("Hello Agent 設計原型") {
            SettingsDesignPrototypeHost()
        }
    }
}

private enum SettingsPrototypeVariant: String, CaseIterable {
    case overview
    case sidebar
    case routine

    var title: String {
        switch self {
        case .overview: "A · 今日總覽"
        case .sidebar: "B · 偏好設定"
        case .routine: "C · 日常流程"
        }
    }
}

private enum SettingsPrototypeSection: String, CaseIterable, Identifiable {
    case overview
    case schedule
    case message
    case history
    case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "總覽"
        case .schedule: "喚醒排程"
        case .message: "喚醒訊息"
        case .history: "執行紀錄"
        case .general: "一般"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "rectangle.3.group"
        case .schedule: "calendar"
        case .message: "text.bubble"
        case .history: "clock.arrow.circlepath"
        case .general: "gearshape"
        }
    }
}

struct SettingsDesignPrototypeHost: View {
    @State private var variant: SettingsPrototypeVariant = .overview
    @State private var selectedSection: SettingsPrototypeSection = .overview
    @State private var scheduleEnabled = true
    @State private var loginEnabled = true
    @State private var wakeMessage = "只需回覆 OK，不要執行任何操作。"
    @State private var scheduleTime = Calendar.current.date(from: DateComponents(hour: 6, minute: 30)) ?? Date()
    @State private var weekdays: Set<Int> = [2, 3, 4, 5, 6]

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch variant {
                case .overview:
                    SettingsOverviewPrototype(
                        scheduleEnabled: $scheduleEnabled,
                        scheduleTime: $scheduleTime,
                        wakeMessage: $wakeMessage
                    )
                case .sidebar:
                    SettingsSidebarPrototype(
                        selectedSection: $selectedSection,
                        scheduleEnabled: $scheduleEnabled,
                        loginEnabled: $loginEnabled,
                        scheduleTime: $scheduleTime,
                        wakeMessage: $wakeMessage,
                        weekdays: $weekdays
                    )
                case .routine:
                    SettingsRoutinePrototype(
                        scheduleEnabled: $scheduleEnabled,
                        scheduleTime: $scheduleTime,
                        wakeMessage: $wakeMessage,
                        weekdays: $weekdays
                    )
                }
            }

            PrototypeVariantSwitcher(variant: $variant)
                .padding(.bottom, 16)
        }
        .frame(minWidth: 760, minHeight: 620)
    }
}

private struct SettingsOverviewPrototype: View {
    @Binding var scheduleEnabled: Bool
    @Binding var scheduleTime: Date
    @Binding var wakeMessage: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("今天的 Hello Agent")
                            .font(.system(size: 28, weight: .bold))
                        Text(scheduleEnabled ? "下一次喚醒會在週一 06:30 執行。" : "喚醒排程目前已停用。")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    PrototypeStatusPill(
                        title: scheduleEnabled ? "準備就緒" : "需要注意",
                        systemImage: scheduleEnabled ? "checkmark.circle.fill" : "pause.circle.fill",
                        tint: scheduleEnabled ? .green : .orange
                    )
                }

                HStack(spacing: 12) {
                    PrototypeMetric(
                        title: "下一次喚醒",
                        value: scheduleEnabled ? "週一 06:30" : "—",
                        detail: "目前時區 · 台北",
                        systemImage: "calendar"
                    )
                    PrototypeMetric(
                        title: "最近結果",
                        value: "喚醒互動成功",
                        detail: "今天 06:31 · 1 次嘗試",
                        systemImage: "checkmark.seal.fill"
                    )
                }

                GroupBox {
                    HStack(spacing: 20) {
                        Image(systemName: "sunrise.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(.yellow)
                            .frame(width: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("讓 Codex 配合你的作息")
                                .font(.headline)
                            Text("工作日早上以目前的喚醒訊息進行一次安全互動。")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("立即執行") {}
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(8)
                } label: {
                    Text("下一步")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 16) {
                        Toggle("啟用喚醒排程", isOn: $scheduleEnabled)
                            .font(.headline)
                        HStack {
                            DatePicker("執行時間", selection: $scheduleTime, displayedComponents: .hourAndMinute)
                            Spacer()
                            Text("週一至週五")
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        Text("喚醒訊息")
                            .font(.subheadline.weight(.semibold))
                        Text(wakeMessage)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Button("編輯喚醒訊息") {}
                            .buttonStyle(.link)
                    }
                    .padding(8)
                } label: {
                    Text("日常設定")
                }
            }
            .padding(32)
            .padding(.bottom, 60)
        }
    }
}

private struct SettingsSidebarPrototype: View {
    @Binding var selectedSection: SettingsPrototypeSection
    @Binding var scheduleEnabled: Bool
    @Binding var loginEnabled: Bool
    @Binding var scheduleTime: Date
    @Binding var wakeMessage: String
    @Binding var weekdays: Set<Int>

    var body: some View {
        NavigationSplitView {
            List(SettingsPrototypeSection.allCases, selection: $selectedSection) { section in
                Label(section.title, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationTitle("Hello Agent")
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch selectedSection {
                    case .overview:
                        PrototypePreferenceHeader(
                            title: "總覽",
                            subtitle: "你今天的自動化狀態一目了然。"
                        )
                        PrototypeStatusPill(title: "準備就緒", systemImage: "checkmark.circle.fill", tint: .green)
                        GroupBox("下一次喚醒") {
                            LabeledContent("時間", value: scheduleEnabled ? "週一 06:30" : "排程已停用")
                            LabeledContent("最近結果", value: "喚醒互動成功")
                        }
                    case .schedule:
                        PrototypePreferenceHeader(
                            title: "喚醒排程",
                            subtitle: "設定 Hello Agent 何時代表你進行喚醒互動。"
                        )
                        GroupBox {
                            Toggle("啟用喚醒排程", isOn: $scheduleEnabled)
                            Divider()
                            DatePicker("時間", selection: $scheduleTime, displayedComponents: .hourAndMinute)
                            PrototypeWeekdayPicker(weekdays: $weekdays)
                        }
                    case .message:
                        PrototypePreferenceHeader(
                            title: "喚醒訊息",
                            subtitle: "這段非空訊息會在立即執行與喚醒排程時送給 Codex。"
                        )
                        TextEditor(text: $wakeMessage)
                            .font(.body)
                            .frame(minHeight: 170)
                            .padding(8)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                        Text("Hello Agent 不會保存 Codex 回覆或完整喚醒訊息到執行紀錄。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    case .history:
                        PrototypePreferenceHeader(
                            title: "執行紀錄",
                            subtitle: "僅保留最近 30 天的安全診斷 metadata。"
                        )
                        GroupBox {
                            LabeledContent("今天 06:31") { Text("喚醒互動成功").foregroundStyle(.green) }
                            LabeledContent("昨天 06:30") { Text("喚醒互動成功").foregroundStyle(.green) }
                            LabeledContent("8 月 27 日 06:35") { Text("逾時 · 3 次嘗試").foregroundStyle(.orange) }
                        }
                    case .general:
                        PrototypePreferenceHeader(
                            title: "一般",
                            subtitle: "管理常駐行為與系統整合。"
                        )
                        GroupBox {
                            Toggle("登入 Mac 時自動啟動 Hello Agent", isOn: $loginEnabled)
                            Text("關閉後，既有喚醒排程會保留；但 Hello Agent 必須保持執行才能觸發。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(32)
                .padding(.bottom, 60)
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}

private struct SettingsRoutinePrototype: View {
    @Binding var scheduleEnabled: Bool
    @Binding var scheduleTime: Date
    @Binding var wakeMessage: String
    @Binding var weekdays: Set<Int>

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("建立你的早晨喚醒流程")
                        .font(.system(size: 28, weight: .bold))
                    Text("Hello Agent 每次只做一件事：在你選定的時間，以安全方式喚醒 Codex。")
                        .foregroundStyle(.secondary)
                    ProgressView(value: scheduleEnabled ? 3 : 2, total: 3)
                        .tint(.indigo)
                        .padding(.top, 8)
                }
                .padding(.bottom, 28)

                PrototypeRoutineStep(number: 1, title: "決定要說什麼", detail: "喚醒訊息會在每一次互動前取得快照。") {
                    TextEditor(text: $wakeMessage)
                        .frame(minHeight: 100)
                        .padding(6)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                }

                PrototypeRoutineStep(number: 2, title: "選擇時間", detail: "依 Mac 目前時區，每個選定的本地日期最多執行一次。") {
                    HStack {
                        DatePicker("", selection: $scheduleTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                        Text("週一至週五")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("調整星期") {}
                    }
                }

                PrototypeRoutineStep(number: 3, title: "保持準備就緒", detail: "開啟後，下一次會在週一 06:30 執行。") {
                    Toggle("啟用喚醒排程", isOn: $scheduleEnabled)
                        .toggleStyle(.switch)
                }

                GroupBox {
                    HStack {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.indigo)
                        Text("Codex 會在隔離目錄以 read-only、ephemeral 模式執行。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(4)
                } label: {
                    Text("安全性")
                }
                .padding(.top, 10)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(36)
            .padding(.bottom, 60)
        }
    }
}

private struct PrototypeVariantSwitcher: View {
    @Binding var variant: SettingsPrototypeVariant

    var body: some View {
        HStack(spacing: 14) {
            Button {
                shift(by: -1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("上一個設計方向")

            Text(variant.title)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 130)

            Button {
                shift(by: 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("下一個設計方向")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
    }

    private func shift(by offset: Int) {
        let variants = SettingsPrototypeVariant.allCases
        guard let index = variants.firstIndex(of: variant) else { return }
        let nextIndex = (index + offset + variants.count) % variants.count
        variant = variants[nextIndex]
    }
}

private struct PrototypeMetric: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
        .padding(18)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct PrototypeStatusPill: View {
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

private struct PrototypePreferenceHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 26, weight: .bold))
            Text(subtitle)
                .foregroundStyle(.secondary)
        }
    }
}

private struct PrototypeWeekdayPicker: View {
    @Binding var weekdays: Set<Int>
    private let labels = [(2, "一"), (3, "二"), (4, "三"), (5, "四"), (6, "五"), (7, "六"), (1, "日")]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(labels, id: \.0) { day, label in
                Button(label) {
                    if weekdays.contains(day) {
                        weekdays.remove(day)
                    } else {
                        weekdays.insert(day)
                    }
                }
                .buttonStyle(.bordered)
                .tint(weekdays.contains(day) ? .indigo : .gray)
                .accessibilityLabel("星期\(label)")
            }
        }
    }
}

private struct PrototypeRoutineStep<Content: View>: View {
    let number: Int
    let title: String
    let detail: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text("\(number)")
                .font(.headline)
                .frame(width: 30, height: 30)
                .background(.indigo, in: Circle())
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                content
            }
        }
        .padding(.vertical, 18)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}
#endif
