import EventKit
import Foundation

struct ReminderDraft: Equatable {
    var title: String
    var notes: String
    var hasDueDate: Bool
    var hasDueTime: Bool
    var dueDate: Date
    var priority: ReminderPriorityOption
    var recurrence: ReminderRecurrenceOption

    init(
        title: String = "",
        notes: String = "",
        dueDate: Date? = nil,
        priority: ReminderPriorityOption = .none,
        recurrence: ReminderRecurrenceOption = .never
    ) {
        self.title = title
        self.notes = notes
        hasDueDate = dueDate != nil
        hasDueTime = dueDate != nil
        self.dueDate = dueDate
            ?? Calendar.autoupdatingCurrent.date(byAdding: .hour, value: 1, to: Date())
            ?? Date()
        self.priority = priority
        self.recurrence = recurrence
    }

    init(reminder: EKReminder, dueMode: ReminderDueMode? = nil) {
        title = reminder.title ?? ""
        notes = reminder.notes ?? ""
        let components = reminder.dueDateComponents
        let resolvedDueMode = dueMode ?? ReminderDueMode(components: components)
        hasDueDate = resolvedDueMode.hasDate
        hasDueTime = resolvedDueMode.hasTime
        dueDate = reminder.notchDueDate
            ?? Calendar.autoupdatingCurrent.date(byAdding: .hour, value: 1, to: Date())
            ?? Date()
        priority = ReminderPriorityOption(priority: reminder.priority)
        recurrence = ReminderRecurrenceOption(rules: reminder.recurrenceRules)
    }

    var dueMode: ReminderDueMode {
        switch (hasDueDate, hasDueTime) {
        case (true, true): .dateAndTime
        case (true, false): .dateOnly
        case (false, true): .dateAndTime
        case (false, false): .none
        }
    }

    mutating func setDueDateEnabled(_ enabled: Bool) {
        hasDueDate = enabled
        if !enabled {
            hasDueTime = false
        }
    }

    mutating func setDueTimeEnabled(_ enabled: Bool) {
        hasDueTime = enabled
        if enabled {
            hasDueDate = true
        }
    }

    mutating func reconcileDueFields(
        from reminder: EKReminder,
        preservingLocalEdits: Bool
    ) {
        guard !preservingLocalEdits else { return }
        let canonical = ReminderDraft(reminder: reminder)
        hasDueDate = canonical.hasDueDate
        hasDueTime = canonical.hasDueTime
        dueDate = canonical.dueDate
    }

    mutating func reconcile(
        from reminder: EKReminder,
        dueMode: ReminderDueMode,
        preserving pendingFields: Set<ReminderEditField>
    ) {
        let canonical = ReminderDraft(reminder: reminder, dueMode: dueMode)
        if !pendingFields.contains(.title) {
            title = canonical.title
        }
        if !pendingFields.contains(.notes) {
            notes = canonical.notes
        }
        if !pendingFields.contains(.dueDate) {
            hasDueDate = canonical.hasDueDate
            hasDueTime = canonical.hasDueTime
            dueDate = canonical.dueDate
        }
        if !pendingFields.contains(.priority) {
            priority = canonical.priority
        }
        if !pendingFields.contains(.recurrence) {
            recurrence = canonical.recurrence
        }
    }
}
