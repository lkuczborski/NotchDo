import EventKit
import Testing
@testable import NotchDo

@Suite("Reminder due alarms")
struct ReminderDueAlarmTests {
    @Test("Timed reminders receive a matching absolute alarm")
    func addsAlarmForDueTime() throws {
        let events = FakeReminderEventStore()
        let reminder = events.makeReminder(
            title: "Call",
            calendar: events.makeCalendar(title: "Inbox"),
            dueDateComponents: dueComponents(2026, 8, 3, hour: 9, minute: 30)
        )

        ReminderDueAlarm.sync(on: reminder, previousDueDate: nil)

        let alarm = try #require(reminder.alarms?.first)
        let dueDate = try #require(reminder.notchDueDate)
        #expect(reminder.alarms?.count == 1)
        #expect(alarm.absoluteDate == dueDate)
    }

    @Test("Clearing due time removes the managed alarm")
    func clearsAlarmWhenTimeTurnsOff() {
        let events = FakeReminderEventStore()
        let reminder = events.makeReminder(
            title: "Call",
            calendar: events.makeCalendar(title: "Inbox"),
            dueDateComponents: dueComponents(2026, 8, 3, hour: 9, minute: 30)
        )
        ReminderDueAlarm.sync(on: reminder, previousDueDate: nil)
        let previousDueDate = reminder.notchDueDate
        reminder.dueDateComponents = dueComponents(2026, 8, 3)

        ReminderDueAlarm.sync(on: reminder, previousDueDate: previousDueDate)

        #expect(reminder.alarms?.isEmpty != false)
    }

    @Test("Custom relative alarms are left intact")
    func preservesCustomAlarms() throws {
        let events = FakeReminderEventStore()
        let reminder = events.makeReminder(
            title: "Call",
            calendar: events.makeCalendar(title: "Inbox"),
            dueDateComponents: dueComponents(2026, 8, 3, hour: 9, minute: 30)
        )
        let customAlarm = EKAlarm(relativeOffset: -3600)
        reminder.addAlarm(customAlarm)

        ReminderDueAlarm.sync(on: reminder, previousDueDate: nil)

        let alarm = try #require(reminder.alarms?.first)
        #expect(reminder.alarms?.count == 1)
        #expect(alarm.relativeOffset == -3600)
        #expect(alarm.absoluteDate == nil)
    }

    @Test("Rescheduling moves the due alarm and keeps custom alarms")
    func movesDueAlarmBesideCustomAlarm() {
        let events = FakeReminderEventStore()
        let reminder = events.makeReminder(
            title: "Call",
            calendar: events.makeCalendar(title: "Inbox"),
            dueDateComponents: dueComponents(2026, 8, 3, hour: 9, minute: 30)
        )
        ReminderDueAlarm.sync(on: reminder, previousDueDate: nil)
        reminder.addAlarm(EKAlarm(relativeOffset: -3600))
        let previousDueDate = reminder.notchDueDate
        reminder.dueDateComponents = dueComponents(2026, 8, 4, hour: 11)

        ReminderDueAlarm.sync(on: reminder, previousDueDate: previousDueDate)

        let alarms = reminder.alarms ?? []
        #expect(alarms.count == 2)
        #expect(alarms.compactMap(\.absoluteDate) == [fixedDate(2026, 8, 4, hour: 11)])
        #expect(alarms.contains { $0.relativeOffset == -3600 })
    }
}
