import EventKit
import Foundation

enum ReminderRecurrenceSpawning {
    static func copyFields(from reminder: EKReminder, to next: EKReminder, calendar: Calendar) {
        next.calendar = reminder.calendar
        next.title = reminder.title
        next.notes = reminder.notes
        next.priority = reminder.priority
        next.url = reminder.url
        next.recurrenceRules = reminder.recurrenceRules
        next.dueDateComponents = nextDueDateComponents(
            from: reminder.dueDateComponents,
            rule: reminder.recurrenceRules?.first,
            calendar: calendar
        )
        reminder.alarms?.forEach(next.addAlarm)
    }

    static func shouldSpawn(afterSaving reminder: EKReminder, among reminders: [EKReminder]) -> Bool {
        reminder.isCompleted
            && !(reminder.recurrenceRules ?? []).isEmpty
            && !hasOpenOccurrence(of: reminder, in: reminders)
    }

    static func hasOpenOccurrence(
        of reminder: EKReminder,
        in reminders: [EKReminder]
    ) -> Bool {
        reminders.contains { candidate in
            candidate !== reminder
                && !candidate.isCompleted
                && candidate.calendar?.calendarIdentifier == reminder.calendar?.calendarIdentifier
                && candidate.title == reminder.title
                && !(candidate.recurrenceRules ?? []).isEmpty
        }
    }

    static func isSpawnedOccurrence(_ candidate: EKReminder, of reminder: EKReminder) -> Bool {
        candidate !== reminder
            && !candidate.isCompleted
            && candidate.calendar?.calendarIdentifier == reminder.calendar?.calendarIdentifier
            && candidate.title == reminder.title
            && !(candidate.recurrenceRules ?? []).isEmpty
    }

    private static func nextDueDateComponents(
        from components: DateComponents?,
        rule: EKRecurrenceRule?,
        calendar: Calendar
    ) -> DateComponents? {
        guard let components else { return nil }
        var resolver = components.calendar ?? calendar
        resolver.timeZone = components.timeZone ?? calendar.timeZone
        guard let dueDate = resolver.date(from: components) else { return components }

        let interval = max(rule?.interval ?? 1, 1)
        let nextDate: Date?
        switch rule?.frequency {
        case .weekly:
            nextDate = resolver.date(byAdding: .weekOfYear, value: interval, to: dueDate)
        case .monthly:
            nextDate = resolver.date(byAdding: .month, value: interval, to: dueDate)
        case .yearly:
            nextDate = resolver.date(byAdding: .year, value: interval, to: dueDate)
        default:
            nextDate = resolver.date(byAdding: .day, value: interval, to: dueDate)
        }
        guard let nextDate else { return components }

        var requested: Set<Calendar.Component> = [.year, .month, .day]
        if components.hour != nil || components.minute != nil {
            requested.formUnion([.hour, .minute])
        }
        var nextComponents = resolver.dateComponents(requested, from: nextDate)
        nextComponents.calendar = resolver
        nextComponents.timeZone = components.timeZone
        return nextComponents
    }
}
