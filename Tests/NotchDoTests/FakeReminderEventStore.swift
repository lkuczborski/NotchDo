import EventKit
import Foundation
@testable import NotchDo

final class FakeReminderEventStore: ReminderEventStore {
    let backingStore = EKEventStore()

    var authorizationStatusStub: EKAuthorizationStatus = .fullAccess
    var accessGranted = true
    var accessError: Error?
    var calendarsStub: [EKCalendar] = []
    var readOnlyCalendarIdentifiers: Set<String> = []
    var defaultCalendarStub: EKCalendar?
    var fetchedReminders: [EKReminder]? = []
    var saveError: Error?
    var removeError: Error?
    var savedReminders: [EKReminder] = []
    var createdCalendars: [EKCalendar] = []
    var removedReminders: [EKReminder] = []
    var accessRequestCount = 0
    var fetchCount = 0
    var predicateCalendarIdentifiers: [[String]] = []
    var incompletePredicateCalendarIdentifiers: [[String]] = []
    var incompletePredicateCount = 0
    var allRemindersPredicateCount = 0
    var completesFetchImmediately = true
    var pendingFetchCompletions: [([EKReminder]?) -> Void] = []

    var notificationObject: AnyObject? { self }

    func authorizationStatus() -> EKAuthorizationStatus {
        authorizationStatusStub
    }

    func requestFullAccessToReminders() async throws -> Bool {
        accessRequestCount += 1
        if let accessError {
            throw accessError
        }
        return accessGranted
    }

    func calendars(for entityType: EKEntityType) -> [EKCalendar] {
        calendarsStub
    }

    func allowsContentModifications(in calendar: EKCalendar) -> Bool {
        !readOnlyCalendarIdentifiers.contains(calendar.calendarIdentifier)
    }

    func defaultCalendarForNewReminders() -> EKCalendar? {
        defaultCalendarStub
    }

    func predicateForReminders(in calendars: [EKCalendar]?) -> NSPredicate {
        allRemindersPredicateCount += 1
        predicateCalendarIdentifiers.append(calendars?.map(\.calendarIdentifier) ?? [])
        return NSPredicate(value: true)
    }

    func predicateForIncompleteReminders(
        withDueDateStarting startDate: Date?,
        ending endDate: Date?,
        calendars: [EKCalendar]?
    ) -> NSPredicate {
        incompletePredicateCount += 1
        let identifiers = calendars?.map(\.calendarIdentifier) ?? []
        incompletePredicateCalendarIdentifiers.append(identifiers)
        predicateCalendarIdentifiers.append(identifiers)
        return NSPredicate(value: true)
    }

    func fetchReminders(
        matching predicate: NSPredicate,
        completion: @escaping ([EKReminder]?) -> Void
    ) -> Any {
        fetchCount += 1
        if completesFetchImmediately {
            completion(fetchedReminders)
        } else {
            pendingFetchCompletions.append(completion)
        }
        return NSObject()
    }

    func makeReminder() -> EKReminder {
        EKReminder(eventStore: backingStore)
    }

    func createReminderCalendar(title: String) throws -> EKCalendar {
        if let saveError {
            throw saveError
        }
        let calendar = makeCalendar(title: title)
        createdCalendars.append(calendar)
        calendarsStub.append(calendar)
        return calendar
    }

    func save(_ reminder: EKReminder, commit: Bool) throws {
        if let saveError {
            throw saveError
        }
        savedReminders.append(reminder)
        if fetchedReminders?.contains(where: {
            $0.calendarItemIdentifier == reminder.calendarItemIdentifier
        }) == false {
            fetchedReminders?.append(reminder)
        }
        spawnNextOccurrenceIfNeeded(afterSaving: reminder)
    }

    private func spawnNextOccurrenceIfNeeded(afterSaving reminder: EKReminder) {
        guard ReminderRecurrenceSpawning.shouldSpawn(
            afterSaving: reminder,
            among: fetchedReminders ?? []
        ) else { return }
        let next = makeReminder()
        ReminderRecurrenceSpawning.copyFields(
            from: reminder,
            to: next,
            calendar: Calendar(identifier: .gregorian)
        )
        fetchedReminders?.append(next)
    }

    func remove(_ reminder: EKReminder, commit: Bool) throws {
        if let removeError {
            throw removeError
        }
        removedReminders.append(reminder)
        fetchedReminders?.removeAll {
            $0.calendarItemIdentifier == reminder.calendarItemIdentifier
        }
    }

    func makeCalendar(title: String) -> EKCalendar {
        let calendar = EKCalendar(for: .reminder, eventStore: backingStore)
        calendar.title = title
        return calendar
    }

    func makeReminder(
        title: String,
        calendar: EKCalendar,
        dueDateComponents: DateComponents? = nil,
        isCompleted: Bool = false
    ) -> EKReminder {
        let reminder = makeReminder()
        reminder.calendar = calendar
        reminder.title = title
        reminder.dueDateComponents = dueDateComponents
        reminder.isCompleted = isCompleted
        return reminder
    }
}
