import Foundation

struct WakeMessage: Equatable {
    static let `default` = WakeMessage(validatedValue: "只需回覆 OK，不要執行任何操作")

    let value: String

    init?(_ candidate: String) {
        let normalizedValue = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedValue.isEmpty else {
            return nil
        }
        value = normalizedValue
    }

    private init(validatedValue: String) {
        value = validatedValue
    }
}

final class WakeMessageSettings {
    static let defaultMessage = WakeMessage.default.value

    private(set) var wakeMessage: WakeMessage

    init(wakeMessage: String = WakeMessageSettings.defaultMessage) {
        self.wakeMessage = WakeMessage(wakeMessage) ?? .default
    }

    @discardableResult
    func updateWakeMessage(_ candidate: String) -> Bool {
        guard let wakeMessage = WakeMessage(candidate) else {
            return false
        }

        self.wakeMessage = wakeMessage
        return true
    }
}
