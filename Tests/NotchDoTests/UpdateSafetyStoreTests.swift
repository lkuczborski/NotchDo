import Foundation
import Testing
@testable import NotchDo

@Suite("Update edit protection", .serialized)
@MainActor
struct UpdateSafetyStoreTests {
    @Test("Ending an older save cannot release a newer unsaved edit")
    func separateSaveAndDraftLifetimes() {
        let safety = UpdateSafetyStore()
        let draft = UUID()
        safety.setPending(true, for: draft, reason: "Reminder")
        let olderSave = safety.beginOperation(reason: "Saving")
        safety.setPending(false, for: draft, reason: "Reminder")
        #expect(safety.hasPendingEdits)

        safety.setPending(true, for: draft, reason: "Reminder")
        safety.endOperation(olderSave)
        #expect(safety.hasPendingEdits)
        #expect(safety.pendingReasons == ["Reminder"])
        safety.setPending(false, for: draft, reason: "Reminder")
        #expect(!safety.hasPendingEdits)
    }

    @Test("Dismissing one editor cannot release another editor or its save")
    func concurrentEditors() {
        let safety = UpdateSafetyStore()
        let first = UUID()
        let second = UUID()
        safety.setPending(true, for: first, reason: "Reminder")
        safety.setPending(true, for: second, reason: "Reminder")
        let operation = safety.beginOperation(reason: "Saving")

        safety.setPending(false, for: first, reason: "Reminder")
        #expect(safety.hasPendingEdits)
        safety.setPending(false, for: second, reason: "Reminder")
        #expect(safety.hasPendingEdits)
        safety.endOperation(operation)
        safety.endOperation(operation)
        #expect(!safety.hasPendingEdits)
    }
}
