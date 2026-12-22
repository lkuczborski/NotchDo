import Foundation
import Observation

@MainActor
@Observable
final class GlobalShortcutStore {
    static let defaultsKey = "notchdo.globalQuickCaptureShortcut"
    static let disabledDefaultsKey = "notchdo.globalQuickCaptureShortcutDisabled"

    private(set) var shortcut: GlobalShortcut
    private(set) var isEnabled: Bool
    private(set) var registrationError: String?
    var onPerformShortcut: (@MainActor () -> Void)?

    private let registration: any GlobalShortcutRegistration
    private let userDefaults: UserDefaults?

    init() {
        registration = CarbonGlobalShortcutRegistration()
        userDefaults = .standard
        shortcut = Self.loadShortcut(from: .standard)
        isEnabled = Self.loadIsEnabled(from: .standard)
        restoreRegistration()
    }

    init(
        registration: any GlobalShortcutRegistration,
        userDefaults: UserDefaults?
    ) {
        self.registration = registration
        self.userDefaults = userDefaults
        shortcut = Self.loadShortcut(from: userDefaults)
        isEnabled = Self.loadIsEnabled(from: userDefaults)
        restoreRegistration()
    }

    var displayName: String {
        isEnabled ? shortcut.displayName : "Off"
    }

    @discardableResult
    func setShortcut(_ candidate: GlobalShortcut) -> Bool {
        guard candidate.isValid else {
            registrationError = "Include Command, Control, or Option with a letter, number, Space, or function key."
            return false
        }

        let previous = shortcut
        let wasEnabled = isEnabled
        shortcut = candidate
        isEnabled = true
        guard registerCurrentShortcut() else {
            shortcut = previous
            isEnabled = wasEnabled
            restoreRegistration()
            registrationError = "That shortcut is already used by another app."
            return false
        }

        persistShortcut()
        persistEnabled()
        return true
    }

    @discardableResult
    func resetToDefault() -> Bool {
        setShortcut(.default)
    }

    func clearShortcut() {
        registration.unregister()
        isEnabled = false
        registrationError = nil
        persistEnabled()
    }

    func beginRecording() {
        registration.unregister()
    }

    func endRecording() {
        restoreRegistration()
    }

    private func restoreRegistration() {
        if isEnabled {
            _ = registerCurrentShortcut()
        } else {
            registration.unregister()
            registrationError = nil
        }
    }

    private func registerCurrentShortcut() -> Bool {
        let didRegister = registration.register(shortcut) { [weak self] in
            self?.onPerformShortcut?()
        }
        registrationError = didRegister ? nil : "That shortcut is already used by another app."
        return didRegister
    }

    private func persistShortcut() {
        if let data = try? JSONEncoder().encode(shortcut) {
            userDefaults?.set(data, forKey: Self.defaultsKey)
        }
    }

    private func persistEnabled() {
        userDefaults?.set(!isEnabled, forKey: Self.disabledDefaultsKey)
    }

    private static func loadShortcut(from userDefaults: UserDefaults?) -> GlobalShortcut {
        guard let data = userDefaults?.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
              decoded.isValid else { return .default }
        return decoded
    }

    private static func loadIsEnabled(from userDefaults: UserDefaults?) -> Bool {
        !(userDefaults?.bool(forKey: disabledDefaultsKey) ?? false)
    }
}
