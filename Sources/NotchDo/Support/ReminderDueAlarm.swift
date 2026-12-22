import EventKit
import Foundation

enum ReminderDueAlarm {
    static func sync(
        on reminder: EKReminder,
        previousDueDate: Date?,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        let alarms = reminder.alarms ?? []
        let dueMode = ReminderDueMode(components: reminder.dueDateComponents)
        let dueDate = dueMode.hasTime ? resolvedDueDate(for: reminder, calendar: calendar) : nil
        let managedAlarms = alarms.filter { isManagedDueAlarm($0, dueDate: previousDueDate) }
        let customAlarms = alarms.filter { alarm in
            !managedAlarms.contains { $0 === alarm }
        }

        managedAlarms.forEach(reminder.removeAlarm)
        // Move an existing due alarm with its date, but don't add one to a
        // reminder that relies only on its own location or early alarms.
        if let dueDate, customAlarms.isEmpty || !managedAlarms.isEmpty {
            reminder.addAlarm(EKAlarm(absoluteDate: dueDate))
        }
    }

    static func isManagedDueAlarm(_ alarm: EKAlarm, dueDate: Date?) -> Bool {
        if alarm.structuredLocation != nil {
            return false
        }
        if let dueDate, let absoluteDate = alarm.absoluteDate {
            return abs(absoluteDate.timeIntervalSince(dueDate)) < 60
        }
        return alarm.absoluteDate == nil && alarm.relativeOffset == 0
    }

    private static func resolvedDueDate(
        for reminder: EKReminder,
        calendar: Calendar
    ) -> Date? {
        guard let components = reminder.dueDateComponents else { return nil }
        var resolver = components.calendar ?? calendar
        resolver.timeZone = components.timeZone ?? calendar.timeZone
        return resolver.date(from: components)
    }
}
