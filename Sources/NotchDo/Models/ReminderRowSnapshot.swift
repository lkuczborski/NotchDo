import EventKit
import Foundation

struct ReminderRowSnapshot: Equatable {
    var title: String
    var notes: String
    var dueDateComponents: DateComponents?
    var priority: Int
    var recurrence: ReminderRecurrenceOption
    var dueMode: ReminderDueMode

    init(reminder: EKReminder, dueMode: ReminderDueMode) {
        title = reminder.title ?? ""
        notes = reminder.notes ?? ""
        dueDateComponents = reminder.dueDateComponents
        priority = reminder.priority
        recurrence = ReminderRecurrenceOption(rules: reminder.recurrenceRules)
        self.dueMode = dueMode
    }

    static func displayTitle(
        reminderTitle: String?,
        draftTitle: String,
        titleIsPending: Bool
    ) -> String {
        let raw = titleIsPending ? draftTitle : (reminderTitle ?? "")
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Untitled reminder" : title
    }
}
