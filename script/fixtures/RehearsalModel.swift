import Foundation
import Observation

@MainActor
@Observable
final class RehearsalModel {
    var draft = UserDefaults.standard.string(forKey: "fixture.savedNote") ?? "Fictional packing list"
    var savedNote = UserDefaults.standard.string(forKey: "fixture.savedNote") ?? "Fictional packing list"
    var preference = UserDefaults.standard.bool(forKey: "fixture.preference") {
        didSet { UserDefaults.standard.set(preference, forKey: "fixture.preference") }
    }
    var hasUnsavedChanges: Bool { draft != savedNote }
    func save() {
        savedNote = draft
        UserDefaults.standard.set(savedNote, forKey: "fixture.savedNote")
    }
    func discard() { draft = savedNote }
}
