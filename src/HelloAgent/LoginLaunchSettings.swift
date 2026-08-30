import Foundation
import ServiceManagement

enum LoginLaunchRegistrationError: LocalizedError {
    case requiresApproval
    case registrationUnavailable

    var errorDescription: String? {
        switch self {
        case .requiresApproval:
            return "登入時啟動需要在系統設定中核准。"
        case .registrationUnavailable:
            return "無法確認登入時啟動，請在系統設定檢查 Hello Agent。"
        }
    }
}

@MainActor
protocol LoginLaunchStoring: AnyObject {
    func loadLoginLaunchEnabled() -> Bool?
    func saveLoginLaunchEnabled(_ isEnabled: Bool)
}

@MainActor
protocol LoginLaunchRegistering: AnyObject {
    func setEnabled(_ isEnabled: Bool) throws
}

@MainActor
final class UserDefaultsLoginLaunchStore: LoginLaunchStoring {
    private let defaults: UserDefaults
    private let key: String

    init(
        defaults: UserDefaults = .standard,
        key: String = "dev.bolas.hello-agent.login-launch-enabled"
    ) {
        self.defaults = defaults
        self.key = key
    }

    func loadLoginLaunchEnabled() -> Bool? {
        guard defaults.object(forKey: key) != nil else {
            return nil
        }
        return defaults.bool(forKey: key)
    }

    func saveLoginLaunchEnabled(_ isEnabled: Bool) {
        defaults.set(isEnabled, forKey: key)
    }
}

@MainActor
final class SystemLoginLaunchRegistrar: LoginLaunchRegistering {
    func setEnabled(_ isEnabled: Bool) throws {
        let service = SMAppService.mainApp
        if isEnabled {
            if service.status == .enabled {
                return
            }
            if service.status == .requiresApproval {
                throw LoginLaunchRegistrationError.requiresApproval
            }
            try service.register()
            switch service.status {
            case .enabled:
                return
            case .requiresApproval:
                throw LoginLaunchRegistrationError.requiresApproval
            case .notRegistered, .notFound:
                throw LoginLaunchRegistrationError.registrationUnavailable
            @unknown default:
                throw LoginLaunchRegistrationError.registrationUnavailable
            }
        } else {
            guard service.status == .enabled || service.status == .requiresApproval else {
                return
            }
            try service.unregister()
        }
    }
}

@MainActor
final class LoginLaunchSettings {
    private let storage: LoginLaunchStoring
    private let registrar: LoginLaunchRegistering

    private(set) var isEnabled: Bool
    private(set) var warning: String?

    init(
        storage: LoginLaunchStoring? = nil,
        registrar: LoginLaunchRegistering
    ) {
        let storage = storage ?? UserDefaultsLoginLaunchStore()
        self.storage = storage
        self.registrar = registrar
        isEnabled = false
        apply(storage.loadLoginLaunchEnabled() ?? true)
    }

    func setEnabled(_ isEnabled: Bool) {
        guard self.isEnabled != isEnabled else {
            return
        }
        apply(isEnabled)
    }

    private func apply(_ isEnabled: Bool) {
        do {
            try registrar.setEnabled(isEnabled)
            self.isEnabled = isEnabled
            warning = nil
            storage.saveLoginLaunchEnabled(isEnabled)
        } catch {
            warning = (error as? LocalizedError)?.errorDescription
                ?? "無法更新登入時啟動，請在系統設定檢查 Hello Agent。"
        }
    }
}
