import SwiftUI

struct UpdateSafetyEnvironmentKey: EnvironmentKey {
    static let defaultValue: UpdateSafetyStore? = nil
}

extension EnvironmentValues {
    var updateSafety: UpdateSafetyStore? {
        get { self[UpdateSafetyEnvironmentKey.self] }
        set { self[UpdateSafetyEnvironmentKey.self] = newValue }
    }
}
