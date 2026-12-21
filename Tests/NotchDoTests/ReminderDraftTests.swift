import EventKit
import Testing
@testable import NotchDo

@Suite("Reminder draft")
struct ReminderDraftTests {
    @Test("Draft captures every editable reminder field")
    func capturesReminder() {
        let events = FakeReminderEventStore()
        let calendar = events.makeCalendar(title: "Inbox")
        let reminder = events.makeReminder(
            title: "  Keep spacing  ",
            calendar: calendar,
            dueDateComponents: dueComponents(2026, 8, 3, hour: 14, minute: 25)
        )
        reminder.notes = "Notes"
        reminder.priority = 5
        reminder.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
        ]

        let draft = ReminderDraft(reminder: reminder)

        #expect(draft.title == "  Keep spacing  ")
        #expect(draft.notes == "Notes")
        #expect(draft.hasDueDate)
        #expect(draft.hasDueTime)
        #expect(draft.dueDate == fixedDate(2026, 8, 3, hour: 14, minute: 25))
        #expect(draft.priority == .medium)
        #expect(draft.recurrence == .weekly)
    }

    @Test("All-day and absent optional fields use safe defaults")
    func defaults() {
        let events = FakeReminderEventStore()
        let calendar = events.makeCalendar(title: "Inbox")
        let allDay = events.makeReminder(
            title: "",
            calendar: calendar,
            dueDateComponents: dueComponents(2026, 8, 4)
        )
        allDay.title = nil
        allDay.notes = nil

        let allDayDraft = ReminderDraft(reminder: allDay)
        #expect(allDayDraft.title.isEmpty)
        #expect(allDayDraft.notes.isEmpty)
        #expect(allDayDraft.hasDueDate)
        #expect(!allDayDraft.hasDueTime)
        #expect(allDayDraft.dueDate == fixedDate(2026, 8, 4))
        #expect(allDayDraft.priority == .none)
        #expect(allDayDraft.recurrence == .never)

        let undated = events.makeReminder(title: "Later", calendar: calendar)
        let before = Date()
        let undatedDraft = ReminderDraft(reminder: undated)
        let after = Date()
        #expect(!undatedDraft.hasDueDate)
        #expect(!undatedDraft.hasDueTime)
        #expect(undatedDraft.dueDate >= before.addingTimeInterval(3599))
        #expect(undatedDraft.dueDate <= after.addingTimeInterval(3601))
    }

    @Test("Time requires Date and disabling Date also disables Time")
    func dueToggleInvariants() {
        let events = FakeReminderEventStore()
        let reminder = events.makeReminder(
            title: "Call",
            calendar: events.makeCalendar(title: "Inbox")
        )
        var draft = ReminderDraft(reminder: reminder)

        draft.setDueTimeEnabled(true)
        #expect(draft.hasDueDate)
        #expect(draft.hasDueTime)
        #expect(draft.dueMode == .dateAndTime)

        draft.setDueDateEnabled(false)
        #expect(!draft.hasDueDate)
        #expect(!draft.hasDueTime)
        #expect(draft.dueMode == .none)

        draft.setDueDateEnabled(true)
        #expect(draft.hasDueDate)
        #expect(!draft.hasDueTime)
        #expect(draft.dueMode == .dateOnly)
    }

    @Test("External reminder edits refresh clean fields and keep pending local edits")
    func reconcileExternalEdits() {
        let events = FakeReminderEventStore()
        let reminder = events.makeReminder(
            title: "Original",
            calendar: events.makeCalendar(title: "Inbox")
        )
        reminder.notes = "Old notes"
        reminder.priority = 9
        var draft = ReminderDraft(reminder: reminder)
        draft.title = "Local title"
        draft.notes = "Local notes"

        reminder.title = "External title"
        reminder.notes = "External notes"
        reminder.priority = 1
        draft.reconcile(
            from: reminder,
            dueMode: .none,
            preserving: [.title]
        )

        #expect(draft.title == "Local title")
        #expect(draft.notes == "External notes")
        #expect(draft.priority == .high)
        #expect(
            ReminderRowSnapshot.displayTitle(
                reminderTitle: reminder.title,
                draftTitle: draft.title,
                titleIsPending: true
            ) == "Local title"
        )
        #expect(
            ReminderRowSnapshot.displayTitle(
                reminderTitle: reminder.title,
                draftTitle: "Stale draft",
                titleIsPending: false
            ) == "External title"
        )
    }

    @Test("Autosave trimming keeps the space being typed")
    func reconcileKeepsTrailingSpace() {
        let events = FakeReminderEventStore()
        let reminder = events.makeReminder(
            title: "Buy",
            calendar: events.makeCalendar(title: "Inbox")
        )
        var draft = ReminderDraft(reminder: reminder)
        draft.title = "Buy "

        draft.reconcile(from: reminder, dueMode: .none, preserving: [])
        #expect(draft.title == "Buy ")

        reminder.title = "Buy bread"
        draft.reconcile(from: reminder, dueMode: .none, preserving: [])
        #expect(draft.title == "Buy bread")
    }

    @Test("Turning on Time for an all-day date suggests the next hour")
    func timeForAllDayDate() {
        let events = FakeReminderEventStore()
        let calendar = fixedCalendar()
        let reminder = events.makeReminder(
            title: "Call",
            calendar: events.makeCalendar(title: "Inbox"),
            dueDateComponents: dueComponents(2026, 8, 3)
        )

        var draft = ReminderDraft(reminder: reminder)
        draft.setDueTimeEnabled(
            true, now: fixedDate(2026, 8, 3, hour: 14, minute: 20), calendar: calendar
        )
        #expect(draft.dueDate == fixedDate(2026, 8, 3, hour: 15, minute: 20))

        var lateDraft = ReminderDraft(reminder: reminder)
        lateDraft.setDueTimeEnabled(
            true, now: fixedDate(2026, 8, 3, hour: 23, minute: 30), calendar: calendar
        )
        #expect(lateDraft.dueDate == fixedDate(2026, 8, 3, hour: 23, minute: 59))
    }

    @Test("A chosen time survives saving the reminder as all-day")
    func timeSurvivesToggle() throws {
        let events = FakeReminderEventStore()
        let calendar = Calendar.autoupdatingCurrent
        let day = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 3))
        )
        let chosen = try #require(
            calendar.date(bySettingHour: 16, minute: 45, second: 0, of: day)
        )
        let reminder = events.makeReminder(
            title: "Call",
            calendar: events.makeCalendar(title: "Inbox"),
            dueDateComponents: calendar.dateComponents(
                [.year, .month, .day, .hour, .minute], from: chosen
            )
        )
        var draft = ReminderDraft(reminder: reminder)

        draft.setDueTimeEnabled(false)
        reminder.dueDateComponents = calendar.dateComponents([.year, .month, .day], from: day)
        draft.reconcile(from: reminder, dueMode: .dateOnly, preserving: [])
        #expect(!draft.hasDueTime)

        draft.setDueTimeEnabled(true)
        #expect(draft.dueDate == chosen)
    }
}
