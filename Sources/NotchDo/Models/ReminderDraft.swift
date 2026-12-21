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
    /// False while `dueDate` carries no time the user or reminder actually set.
    private(set) var hasChosenTime: Bool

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
        hasChosenTime = dueDate != nil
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
        hasChosenTime = resolvedDueMode.hasTime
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

    mutating func setDueTimeEnabled(
        _ enabled: Bool,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        hasDueTime = enabled
        guard enabled else { return }
        hasDueDate = true
        if !hasChosenTime {
            // All-day dates resolve to midnight, which would be overdue today.
            dueDate = Self.suggestedTime(on: dueDate, now: now, calendar: calendar)
            hasChosenTime = true
        }
    }

    mutating func reconcileDueFields(
        from reminder: EKReminder,
        preservingLocalEdits: Bool
    ) {
        guard !preservingLocalEdits else { return }
        applyDueFields(from: ReminderDraft(reminder: reminder))
    }

    mutating func reconcile(
        from reminder: EKReminder,
        dueMode: ReminderDueMode,
        preserving pendingFields: Set<ReminderEditField>
    ) {
        let canonical = ReminderDraft(reminder: reminder, dueMode: dueMode)
        if !pendingFields.contains(.title) {
            // Saves trim the title. Keep the spaces the user is still typing after.
            if canonical.title != title.trimmingCharacters(in: .whitespacesAndNewlines) {
                title = canonical.title
            }
        }
        if !pendingFields.contains(.notes) {
            // Whitespace-only notes are saved as empty.
            let notesAreBlank = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !(canonical.notes.isEmpty && notesAreBlank) {
                notes = canonical.notes
            }
        }
        if !pendingFields.contains(.dueDate) {
            applyDueFields(from: canonical)
        }
        if !pendingFields.contains(.priority) {
            priority = canonical.priority
        }
        if !pendingFields.contains(.recurrence) {
            recurrence = canonical.recurrence
        }
    }

    /// Adopts the reminder's due fields while keeping a time the user already
    /// chose, because all-day reminders cannot store one.
    private mutating func applyDueFields(from canonical: ReminderDraft) {
        if canonical.hasDueTime {
            dueDate = canonical.dueDate
            hasChosenTime = true
        } else if canonical.hasDueDate {
            dueDate = hasChosenTime
                ? Self.date(canonical.dueDate, withTimeFrom: dueDate, calendar: .autoupdatingCurrent)
                : canonical.dueDate
        } else if hasDueDate {
            // The date was cleared elsewhere; a local clear keeps its old value.
            dueDate = canonical.dueDate
            hasChosenTime = false
        }
        hasDueDate = canonical.hasDueDate
        hasDueTime = canonical.hasDueTime
    }

    /// An hour from now on the given day, without rolling past its end.
    private static func suggestedTime(on day: Date, now: Date, calendar: Calendar) -> Date {
        let nextHour = calendar.date(byAdding: .hour, value: 1, to: now) ?? now
        if calendar.isDate(day, inSameDayAs: now), !calendar.isDate(nextHour, inSameDayAs: now) {
            return calendar.date(bySettingHour: 23, minute: 59, second: 0, of: day) ?? nextHour
        }
        return date(day, withTimeFrom: nextHour, calendar: calendar)
    }

    private static func date(
        _ day: Date,
        withTimeFrom time: Date,
        calendar: Calendar
    ) -> Date {
        let components = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(
            bySettingHour: components.hour ?? 0,
            minute: components.minute ?? 0,
            second: 0,
            of: day
        ) ?? day
    }
}
