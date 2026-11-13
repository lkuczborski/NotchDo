import Foundation
import Observation

/// Tracks only unsaved work, never reminder contents. Independent operation
/// tokens keep an older save from clearing protection for a newer edit.
@MainActor
@Observable
final class UpdateSafetyStore {
    private var pending: [UUID: String] = [:]

    var hasPendingEdits: Bool { !pending.isEmpty }
    var pendingReasons: [String] { Array(Set(pending.values)).sorted() }

    func setPending(_ isPending: Bool, for token: UUID, reason: String) {
        if isPending {
            pending[token] = reason
        } else {
            pending.removeValue(forKey: token)
        }
    }

    func beginOperation(reason: String) -> UUID {
        let token = UUID()
        pending[token] = reason
        return token
    }

    func endOperation(_ token: UUID) {
        pending.removeValue(forKey: token)
    }
}
