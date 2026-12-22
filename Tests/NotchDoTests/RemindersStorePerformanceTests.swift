import EventKit
import Foundation
import Testing
@testable import NotchDo

@Suite("Reminders store performance", .serialized)
@MainActor
struct RemindersStorePerformanceTests {
    @Test("Hover-style authorization refresh skips EventKit when access is already granted")
    func grantedRefreshSkipsReload() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        events.fetchedReminders = [
            events.makeReminder(title: "Keep", calendar: inbox)
        ]
        let store = RemindersStore(eventStore: events)
        await store.start()
        let fetchesAfterStart = events.fetchCount
        #expect(fetchesAfterStart == 1)

        await store.refreshAuthorization()
        await store.refreshAuthorization()

        #expect(store.authorization == .fullAccess)
        #expect(events.fetchCount == fetchesAfterStart)
        #expect(store.reminders.map(\.title) == ["Keep"])
    }

    @Test("Reload asks EventKit only for incomplete reminders")
    func reloadUsesIncompletePredicate() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let work = events.makeCalendar(title: "Work")
        events.calendarsStub = [inbox, work]
        events.defaultCalendarStub = inbox
        events.fetchedReminders = [
            events.makeReminder(title: "Open", calendar: inbox),
            events.makeReminder(title: "Done", calendar: inbox, isCompleted: true)
        ]
        let store = RemindersStore(eventStore: events)
        await store.start()

        #expect(events.incompletePredicateCount == 1)
        #expect(events.allRemindersPredicateCount == 0)
        #expect(events.incompletePredicateCalendarIdentifiers.last == [inbox.calendarIdentifier])
        #expect(store.reminders.map(\.title) == ["Open"])

        store.selectSmartScope(.allOpen)
        for _ in 0..<20 where events.incompletePredicateCount < 2 {
            await Task.yield()
        }
        #expect(events.incompletePredicateCount == 2)
        #expect(Set(events.incompletePredicateCalendarIdentifiers.last ?? []) == Set([
            inbox.calendarIdentifier,
            work.calendarIdentifier
        ]))
    }

    @Test("EventKit change reloads wait for the debounce delay")
    func debouncedEventStoreChange() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        events.fetchedReminders = [
            events.makeReminder(title: "First", calendar: inbox)
        ]
        let sleeper = TestDelaySleeper()
        defer { sleeper.resumeAll() }
        let store = RemindersStore(
            eventStore: events,
            eventStoreChangeDebounce: .milliseconds(150),
            eventStoreChangeSleep: sleeper.sleep
        )
        await store.start()
        let fetchesAfterStart = events.fetchCount

        NotificationCenter.default.post(
            name: .EKEventStoreChanged,
            object: events.notificationObject
        )
        for _ in 0..<20 where sleeper.pendingCount == 0 {
            await Task.yield()
        }
        #expect(sleeper.pendingCount == 1)
        #expect(events.fetchCount == fetchesAfterStart)

        sleeper.resumeNext()
        for _ in 0..<20 where events.fetchCount == fetchesAfterStart {
            await Task.yield()
        }
        #expect(events.fetchCount == fetchesAfterStart + 1)
    }

    @Test("Burst EventKit notifications coalesce into a single reload")
    func coalescedEventStoreChanges() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        events.fetchedReminders = [
            events.makeReminder(title: "First", calendar: inbox)
        ]
        let store = RemindersStore(
            eventStore: events,
            eventStoreChangeDebounce: .milliseconds(150),
            eventStoreChangeSleep: { _ in }
        )
        await store.start()
        let fetchesAfterStart = events.fetchCount

        for _ in 0..<3 {
            NotificationCenter.default.post(
                name: .EKEventStoreChanged,
                object: events.notificationObject
            )
        }
        for _ in 0..<20 where events.fetchCount == fetchesAfterStart {
            await Task.yield()
        }
        #expect(events.fetchCount == fetchesAfterStart + 1)
    }

    @Test("An external EventKit change near a local save is applied by the trailing reload")
    func nearbyExternalChangeIsNotDropped() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let sleeper = TestDelaySleeper()
        defer { sleeper.resumeAll() }
        let store = RemindersStore(
            eventStore: events,
            eventStoreChangeDebounce: .milliseconds(150),
            eventStoreChangeSleep: sleeper.sleep
        )
        await store.start()

        #expect(await store.addReminder(title: "Local"))
        let local = try #require(store.reminders.last)
        let fetchesAfterSave = events.fetchCount
        #expect(fetchesAfterSave == 2)

        let external = events.makeReminder(title: "From iCloud", calendar: inbox)
        events.fetchedReminders = [local, external]
        NotificationCenter.default.post(
            name: .EKEventStoreChanged,
            object: events.notificationObject
        )
        for _ in 0..<20 where sleeper.pendingCount == 0 {
            await Task.yield()
        }
        #expect(sleeper.pendingCount == 1)
        #expect(events.fetchCount == fetchesAfterSave)
        #expect(store.reminders.map(\.title) == ["Local"])

        sleeper.resumeNext()
        for _ in 0..<20 where store.reminders.map(\.title) != ["Local", "From iCloud"] {
            await Task.yield()
        }

        #expect(events.fetchCount == fetchesAfterSave + 1)
        #expect(store.reminders.map(\.title) == ["Local", "From iCloud"])
    }
}
