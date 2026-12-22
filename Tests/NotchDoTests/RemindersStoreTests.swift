import EventKit
import Foundation
import Testing
@testable import NotchDo

@Suite("Reminders store", .serialized)
@MainActor
struct RemindersStoreTests {
    @Test("Reload before authorization is a no-op")
    func unauthorizedReload() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        events.fetchedReminders = [
            events.makeReminder(title: "Hidden", calendar: inbox)
        ]
        let store = RemindersStore(eventStore: events)

        await store.reload()

        #expect(store.authorization == .notDetermined)
        #expect(store.reminders.isEmpty)
        #expect(store.syncState == .idle)
        #expect(events.fetchCount == 0)
    }

    @Test("Full access loads sorted calendars, selects the default, and preserves reminder order")
    func startWithFullAccess() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let errands = events.makeCalendar(title: "Errands")
        events.calendarsStub = [inbox, errands]
        events.defaultCalendarStub = inbox

        let later = events.makeReminder(
            title: "Later",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 5)
        )
        let earlier = events.makeReminder(
            title: "Earlier",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 4)
        )
        let alpha = events.makeReminder(title: "Alpha", calendar: inbox)
        let beta = events.makeReminder(title: "Beta", calendar: inbox)
        let completed = events.makeReminder(
            title: "Completed",
            calendar: inbox,
            isCompleted: true
        )
        events.fetchedReminders = [beta, completed, later, alpha, earlier]
        let syncDate = fixedDate(2026, 8, 3, hour: 10)
        let store = RemindersStore(eventStore: events, now: { syncDate })

        await store.start()

        #expect(store.authorization == .fullAccess)
        #expect(store.calendars.map(\.title) == ["Errands", "Inbox"])
        #expect(store.selectedCalendar === inbox)
        #expect(store.selectedCalendarIdentifier == inbox.calendarIdentifier)
        #expect(store.selectedCalendarTitle == "Inbox")
        #expect(store.reminders.map(\.title) == ["Beta", "Later", "Alpha", "Earlier"])
        #expect(store.lastSyncedAt == syncDate)
        #expect(store.syncState == .synced)
        #expect(events.fetchCount == 1)
    }

    @Test("Missing calendars leave a safe empty store")
    func noCalendars() async {
        let events = FakeReminderEventStore()
        events.fetchedReminders = [
            events.makeReminder(
                title: "Unreachable",
                calendar: events.makeCalendar(title: "Detached")
            )
        ]
        let store = RemindersStore(eventStore: events)

        await store.start()

        #expect(store.authorization == .fullAccess)
        #expect(store.calendars.isEmpty)
        #expect(store.selectedCalendar == nil)
        #expect(store.selectedCalendarTitle == "Reminders")
        #expect(store.reminders.isEmpty)
        #expect(store.syncState == .idle)
        #expect(events.fetchCount == 0)
        #expect(await !store.addReminder(title: "No destination"))
    }

    @Test("Quick capture saves all details into the chosen writable list")
    func quickCaptureDetails() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let work = events.makeCalendar(title: "Work")
        events.calendarsStub = [inbox, work]
        events.defaultCalendarStub = inbox
        let store = RemindersStore(eventStore: events)
        await store.start()
        let dueDate = fixedDate(2026, 8, 25, hour: 9, minute: 30)
        let draft = ReminderDraft(
            title: "  Ship release  ",
            notes: "Attach release notes",
            dueDate: dueDate,
            priority: .high
        )

        let didSave = await store.addReminder(
            draft: draft,
            calendarIdentifier: work.calendarIdentifier
        )

        #expect(didSave)
        let reminder = try #require(events.savedReminders.last)
        #expect(reminder.title == "Ship release")
        #expect(reminder.notes == "Attach release notes")
        #expect(reminder.calendar === work)
        #expect(reminder.priority == ReminderPriorityOption.high.rawValue)
        let components = try #require(reminder.dueDateComponents)
        let savedDate = try #require(components.calendar?.date(from: components))
        #expect(abs(savedDate.timeIntervalSince(dueDate)) < 1)
        #expect(reminder.alarms?.first?.absoluteDate == reminder.notchDueDate)
    }

    @Test("Quick capture refuses read-only lists and preserves input data")
    func quickCaptureReadOnlyList() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let shared = events.makeCalendar(title: "Shared")
        events.calendarsStub = [inbox, shared]
        events.defaultCalendarStub = inbox
        events.readOnlyCalendarIdentifiers = [shared.calendarIdentifier]
        let store = RemindersStore(eventStore: events)
        await store.start()
        let session = QuickCaptureSession(store: store)
        session.prepare()
        session.title = "Keep this"
        session.calendarIdentifier = shared.calendarIdentifier

        #expect(!(await session.submit()))
        #expect(events.savedReminders.isEmpty)
        #expect(session.title == "Keep this")
        #expect(session.errorMessage != nil)
        #expect(store.writableCalendars.map(\.calendarIdentifier) == [inbox.calendarIdentifier])
    }

    @Test("Calendar selection validates identifiers and survives EventKit refresh")
    func calendarSelectionAndRefresh() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let work = events.makeCalendar(title: "Work")
        events.calendarsStub = [work, inbox]
        events.defaultCalendarStub = inbox
        let store = RemindersStore(eventStore: events)
        await store.start()
        let fetchesAfterStart = events.fetchCount

        store.selectCalendar("missing")
        #expect(store.selectedCalendar === inbox)
        #expect(events.fetchCount == fetchesAfterStart)

        store.selectCalendar(work.calendarIdentifier)
        #expect(store.selectedCalendar === work)
        for _ in 0..<10 where events.fetchCount == fetchesAfterStart {
            await Task.yield()
        }
        #expect(events.fetchCount == fetchesAfterStart + 1)

        let personal = events.makeCalendar(title: "Personal")
        events.calendarsStub = [work, personal]
        NotificationCenter.default.post(
            name: .EKEventStoreChanged,
            object: events.notificationObject
        )
        for _ in 0..<10 where events.fetchCount < fetchesAfterStart + 2 {
            await Task.yield()
        }
        #expect(store.calendars.map(\.title) == ["Personal", "Work"])
        #expect(store.selectedCalendar === work)
        #expect(events.fetchCount == fetchesAfterStart + 2)
    }

    @Test("The last selected calendar is restored by a new store")
    func calendarSelectionPersistence() async {
        let defaultsSuite = "NotchDoTests.calendarSelection.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }

        let firstEvents = FakeReminderEventStore()
        let firstInbox = firstEvents.makeCalendar(title: "Inbox")
        let firstWork = firstEvents.makeCalendar(title: "Work")
        firstEvents.calendarsStub = [firstInbox, firstWork]
        firstEvents.defaultCalendarStub = firstInbox

        let firstStore = RemindersStore(
            eventStore: firstEvents,
            userDefaults: defaults
        )
        await firstStore.start()
        firstStore.selectCalendar(firstWork.calendarIdentifier)

        #expect(
            defaults.string(
                forKey: RemindersStore.selectedCalendarIdentifierDefaultsKey
            ) == firstWork.calendarIdentifier
        )

        let relaunchedEvents = FakeReminderEventStore()
        relaunchedEvents.calendarsStub = [firstInbox, firstWork]
        relaunchedEvents.defaultCalendarStub = firstInbox
        let relaunchedStore = RemindersStore(
            eventStore: relaunchedEvents,
            userDefaults: defaults
        )

        await relaunchedStore.start()

        #expect(relaunchedStore.selectedCalendarIdentifier == firstWork.calendarIdentifier)
        #expect(relaunchedStore.selectedCalendarTitle == "Work")
    }

    @Test(
        "Existing authorization statuses map without requesting access",
        arguments: [
            (EKAuthorizationStatus.notDetermined, ReminderAuthorizationState.notDetermined),
            (.restricted, .restricted),
            (.denied, .denied),
            (.writeOnly, .denied)
        ]
    )
    func authorizationMapping(
        status: EKAuthorizationStatus,
        expected: ReminderAuthorizationState
    ) async {
        let events = FakeReminderEventStore()
        events.authorizationStatusStub = status
        let store = RemindersStore(eventStore: events)

        await store.start()

        #expect(store.authorization == expected)
        #expect(events.accessRequestCount == 0)
        #expect(events.fetchCount == 0)
    }

    @Test("Access request handles granted, declined, and thrown results")
    func accessRequests() async {
        let grantedEvents = FakeReminderEventStore()
        grantedEvents.authorizationStatusStub = .notDetermined
        grantedEvents.calendarsStub = [grantedEvents.makeCalendar(title: "Inbox")]
        let grantedStore = RemindersStore(eventStore: grantedEvents)
        await grantedStore.requestAccess()
        #expect(grantedStore.authorization == .fullAccess)
        #expect(grantedEvents.accessRequestCount == 1)
        #expect(grantedEvents.fetchCount == 1)

        let declinedEvents = FakeReminderEventStore()
        declinedEvents.authorizationStatusStub = .notDetermined
        declinedEvents.accessGranted = false
        let declinedStore = RemindersStore(eventStore: declinedEvents)
        await declinedStore.requestAccess()
        #expect(declinedStore.authorization == .denied)
        #expect(declinedEvents.accessRequestCount == 1)

        let failingEvents = FakeReminderEventStore()
        failingEvents.authorizationStatusStub = .notDetermined
        failingEvents.accessError = TestFailure.requested
        let failingStore = RemindersStore(eventStore: failingEvents)
        await failingStore.requestAccess()
        #expect(failingStore.authorization == .denied)
        guard case .failed = failingStore.syncState else {
            Issue.record("An access error should become a failed sync state")
            return
        }
    }

    @Test("Panel interaction recovers after Settings grants access")
    func panelInteractionAuthorizationRecovery() async {
        let events = FakeReminderEventStore()
        events.authorizationStatusStub = .denied
        let store = RemindersStore(eventStore: events)
        await store.start()

        let inbox = events.makeCalendar(title: "Inbox")
        let reminder = events.makeReminder(title: "Recovered", calendar: inbox)
        events.authorizationStatusStub = .fullAccess
        events.calendarsStub = [inbox]
        events.defaultCalendarStub = inbox
        events.fetchedReminders = [reminder]

        await store.refreshAuthorization()

        #expect(store.authorization == .fullAccess)
        #expect(store.selectedCalendar === inbox)
        #expect(store.reminders.first === reminder)
        #expect(events.accessRequestCount == 0)
    }

    @Test("Panel interaction clears revoked content and invalidates an in-flight reload")
    func panelInteractionAuthorizationRevocationDuringReload() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let visible = events.makeReminder(title: "Visible", calendar: inbox)
        events.calendarsStub = [inbox]
        events.fetchedReminders = [visible]
        let store = RemindersStore(eventStore: events)
        await store.start()

        events.completesFetchImmediately = false
        let reload = Task { await store.reload() }
        for _ in 0..<10 where events.pendingFetchCompletions.isEmpty {
            await Task.yield()
        }
        guard let pendingCompletion = events.pendingFetchCompletions.first else {
            Issue.record("Expected an in-flight EventKit fetch")
            return
        }

        events.authorizationStatusStub = .denied
        await store.refreshAuthorization()
        pendingCompletion([visible])
        await reload.value

        #expect(store.authorization == .denied)
        #expect(store.calendars.isEmpty)
        #expect(store.reminders.isEmpty)
        #expect(store.selectedCalendar == nil)
        #expect(store.lastSyncedAt == nil)
        #expect(store.syncState == .idle)
    }

    @Test("Reload treats a nil EventKit fetch result as an empty successful snapshot")
    func nilFetch() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        events.fetchedReminders = nil
        let store = RemindersStore(eventStore: events)

        await store.start()

        #expect(store.reminders.isEmpty)
        #expect(store.syncState == .synced)
        #expect(store.lastSyncedAt != nil)
    }

    @Test("A stale reload cannot replace reminders from a newly selected calendar")
    func staleReloadAfterCalendarSelection() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let work = events.makeCalendar(title: "Work")
        let inboxReminder = events.makeReminder(title: "Inbox task", calendar: inbox)
        let workReminder = events.makeReminder(title: "Work task", calendar: work)
        events.calendarsStub = [inbox, work]
        events.defaultCalendarStub = inbox
        events.fetchedReminders = [inboxReminder]

        let store = RemindersStore(eventStore: events)
        await store.start()

        events.completesFetchImmediately = false
        let staleReload = Task { await store.reload() }
        for _ in 0..<10 where events.pendingFetchCompletions.isEmpty {
            await Task.yield()
        }

        store.selectCalendar(work.calendarIdentifier)
        for _ in 0..<10 where events.pendingFetchCompletions.count < 2 {
            await Task.yield()
        }

        guard events.pendingFetchCompletions.count == 2 else {
            Issue.record("Expected one pending fetch for each calendar")
            events.pendingFetchCompletions.forEach { $0([]) }
            await staleReload.value
            return
        }

        let staleCompletion = events.pendingFetchCompletions[0]
        let selectedCompletion = events.pendingFetchCompletions[1]
        selectedCompletion([workReminder])
        for _ in 0..<10 where store.reminders.first !== workReminder {
            await Task.yield()
        }

        staleCompletion([inboxReminder])
        await staleReload.value

        #expect(store.selectedCalendar === work)
        #expect(store.reminders.count == 1)
        #expect(store.reminders.first === workReminder)
        #expect(store.syncState == .synced)
    }

    @Test("Each EventKit fetch order is preserved exactly")
    func fetchedOrder() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let alpha = events.makeReminder(title: "Alpha", calendar: inbox)
        let beta = events.makeReminder(title: "Beta", calendar: inbox)
        let gamma = events.makeReminder(title: "Gamma", calendar: inbox)
        events.fetchedReminders = [gamma, alpha, beta]
        let store = RemindersStore(eventStore: events)
        await store.start()
        #expect(store.reminders.map(\.title) == ["Gamma", "Alpha", "Beta"])

        let aardvark = events.makeReminder(title: "Aardvark", calendar: inbox)
        let zebra = events.makeReminder(title: "Zebra", calendar: inbox)
        events.fetchedReminders = [zebra, beta, aardvark, alpha, gamma]
        await store.reload()
        #expect(store.reminders.map(\.title) == ["Zebra", "Beta", "Aardvark", "Alpha", "Gamma"])
    }

    @Test("Creating a list trims its title, selects it, and rejects blank input")
    func createCalendar() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let store = RemindersStore(eventStore: events)
        await store.start()

        #expect(await !store.createCalendar(title: " \n "))
        #expect(events.createdCalendars.isEmpty)

        #expect(await store.createCalendar(title: "  Projects \n"))
        #expect(events.createdCalendars.map(\.title) == ["Projects"])
        #expect(store.selectedCalendarTitle == "Projects")
        #expect(store.calendars.map(\.title) == ["Inbox", "Projects"])
    }

    @Test("First-list creation reports failure and permits a subsequent successful attempt")
    func firstListCreationFailure() async {
        let events = FakeReminderEventStore()
        let store = RemindersStore(eventStore: events)
        await store.start()
        events.saveError = TestFailure.requested

        #expect(await !store.createCalendar(title: "Tasks"))
        #expect(store.calendars.isEmpty)
        #expect(store.selectedCalendar == nil)
        #expect(store.syncErrorMessage?.hasPrefix("Couldn’t create the list.") == true)

        store.clearSyncError()
        #expect(store.syncErrorMessage == nil)
        #expect(events.createdCalendars.isEmpty)
        events.saveError = nil
        #expect(await store.createCalendar(title: "Tasks"))
        #expect(store.selectedCalendarTitle == "Tasks")
        #expect(events.createdCalendars.count == 1)
    }

    @Test("Adding trims titles, rejects empty input, and appends the new reminder")
    func addReminder() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let existing = events.makeReminder(title: "Existing", calendar: inbox)
        events.fetchedReminders = [existing]
        let store = RemindersStore(eventStore: events)
        await store.start()

        #expect(await !store.addReminder(title: " \n "))
        #expect(events.savedReminders.isEmpty)

        #expect(await store.addReminder(title: "  New task \n"))
        let added = events.savedReminders.last
        #expect(added?.title == "New task")
        #expect(added?.calendar === inbox)
        #expect(store.lastAddedReminderIdentifier == added?.calendarItemIdentifier)
        #expect(store.reminders.last === added)
    }

    @Test("Add failure is reported and does not claim a newly added identifier")
    func addFailure() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let store = RemindersStore(eventStore: events)
        await store.start()
        events.saveError = TestFailure.requested

        #expect(await !store.addReminder(title: "Will fail"))
        #expect(store.lastAddedReminderIdentifier == nil)
        guard case .failed = store.syncState else {
            Issue.record("A save error should become a failed sync state")
            return
        }
        #expect(store.syncErrorMessage?.hasPrefix("Couldn’t add the reminder.") == true)
        store.clearSyncError()
        #expect(store.syncState == .idle)
        #expect(store.syncErrorMessage == nil)
    }

    @Test("Read-only calendars stay readable while every reminder mutation is rejected")
    func readOnlyMutationBoundaries() async {
        let events = FakeReminderEventStore()
        let shared = events.makeCalendar(title: "Shared")
        let reminder = events.makeReminder(title: "Original", calendar: shared)
        events.calendarsStub = [shared]
        events.defaultCalendarStub = shared
        events.fetchedReminders = [reminder]
        events.readOnlyCalendarIdentifiers = [shared.calendarIdentifier]
        let store = RemindersStore(eventStore: events)
        await store.start()

        #expect(store.reminders.first === reminder)
        #expect(!store.selectedCalendarIsWritable)
        #expect(!store.canModify(reminder))
        #expect(await !store.addReminder(title: "Blocked add"))
        #expect(await !store.setCompleted(reminder))

        var blockedTitle = ReminderDraft(reminder: reminder)
        blockedTitle.title = "Blocked rename"
        let blockedTitleResult = await store.update(
            reminder,
            with: blockedTitle,
            fields: [.title]
        )

        var draft = ReminderDraft(reminder: reminder)
        draft.notes = "Blocked notes"
        let updateResult = await store.update(reminder, with: draft, fields: [.notes])
        await store.delete(reminder)

        #expect(!blockedTitleResult.succeeded)
        #expect(!updateResult.succeeded)
        #expect(reminder.title == "Original")
        #expect(reminder.notes == nil)
        #expect(!reminder.isCompleted)
        #expect(events.savedReminders.isEmpty)
        #expect(events.removedReminders.isEmpty)
        #expect(store.reminders.first === reminder)
    }

    @Test("Authorization revocation dismisses a completion undo")
    func authorizationRevocationDismissesCompletionUndo() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let reminder = events.makeReminder(title: "Complete", calendar: inbox)
        events.calendarsStub = [inbox]
        events.defaultCalendarStub = inbox
        events.fetchedReminders = [reminder]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        #expect(await store.setCompleted(reminder))
        #expect(store.recentlyCompletedReminder === reminder)

        events.authorizationStatusStub = .denied
        await store.refreshAuthorization()

        #expect(store.authorization == .denied)
        #expect(store.selectedCalendar == nil)
        #expect(store.recentlyCompletedReminder == nil)
        #expect(!(await store.undoRecentCompletion()))
        sleeper.resumeAll()
    }

    @Test("Writability is evaluated per reminder calendar")
    func reminderCalendarWritability() async {
        let events = FakeReminderEventStore()
        let shared = events.makeCalendar(title: "Shared")
        let personal = events.makeCalendar(title: "Personal")
        let sharedReminder = events.makeReminder(title: "Shared task", calendar: shared)
        let personalReminder = events.makeReminder(title: "Personal task", calendar: personal)
        events.calendarsStub = [shared, personal]
        events.defaultCalendarStub = shared
        events.fetchedReminders = [sharedReminder]
        events.readOnlyCalendarIdentifiers = [shared.calendarIdentifier]
        let store = RemindersStore(eventStore: events)
        await store.start()

        #expect(!store.canModify(sharedReminder))
        #expect(store.canModify(personalReminder))
        #expect(await store.setCompleted(personalReminder))
        #expect(events.savedReminders.last === personalReminder)
    }

    @Test("Completing is optimistic on success and fully rolls back on save failure")
    func completion() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let first = events.makeReminder(title: "First", calendar: inbox)
        let second = events.makeReminder(title: "Second", calendar: inbox)
        events.fetchedReminders = [first, second]
        let store = RemindersStore(eventStore: events)
        await store.start()

        events.saveError = TestFailure.requested
        let failedCompletion = await store.setCompleted(first)
        #expect(!failedCompletion)
        #expect(!first.isCompleted)
        #expect(store.reminders.contains { $0 === first })
        guard case .failed = store.syncState else {
            Issue.record("A completion save error should be surfaced")
            return
        }

        events.saveError = nil
        let successfulCompletion = await store.setCompleted(first)
        #expect(successfulCompletion)
        #expect(first.isCompleted)
        #expect(!store.reminders.contains { $0 === first })
        #expect(events.savedReminders.last === first)
        #expect(store.recentlyCompletedReminder === first)
    }

    @Test("Undo restores the same reminder in EventKit order")
    func completionUndo() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let first = events.makeReminder(title: "First", calendar: inbox)
        let second = events.makeReminder(title: "Second", calendar: inbox)
        events.fetchedReminders = [first, second]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()

        #expect(await store.setCompleted(first))
        #expect(store.recentlyCompletedReminder === first)
        #expect(await store.undoRecentCompletion())

        #expect(!first.isCompleted)
        #expect(store.recentlyCompletedReminder == nil)
        #expect(store.reminders.count == 2)
        #expect(store.reminders[0] === first)
        #expect(store.reminders[1] === second)
        #expect(events.savedReminders.count == 2)
        #expect(events.savedReminders.allSatisfy { $0 === first })
        sleeper.resumeAll()
    }

    @Test("Completion undo expires when its injected delay elapses")
    func completionUndoExpiry() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(title: "Soon gone", calendar: inbox)
        events.fetchedReminders = [reminder]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoDuration: .seconds(5),
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        #expect(await store.setCompleted(reminder))
        for _ in 0..<10 where sleeper.pendingCount == 0 {
            await Task.yield()
        }

        #expect(sleeper.pendingCount == 1)
        sleeper.resumeNext()
        for _ in 0..<10 where store.recentlyCompletedReminder != nil {
            await Task.yield()
        }
        #expect(store.recentlyCompletedReminder == nil)
        #expect(!(await store.undoRecentCompletion()))
    }

    @Test("A failed undo rolls back to completed and surfaces the error")
    func completionUndoFailure() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(title: "Keep completed", calendar: inbox)
        events.fetchedReminders = [reminder]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        #expect(await store.setCompleted(reminder))

        events.saveError = TestFailure.requested
        #expect(!(await store.undoRecentCompletion()))

        #expect(reminder.isCompleted)
        #expect(store.reminders.isEmpty)
        #expect(store.recentlyCompletedReminder == nil)
        guard case .failed = store.syncState else {
            Issue.record("An undo save error should be surfaced")
            sleeper.resumeAll()
            return
        }
        sleeper.resumeAll()
    }

    @Test("Rapid completions keep only the newest undo and ignore the older timeout")
    func rapidCompletionUndoReplacement() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let first = events.makeReminder(title: "First", calendar: inbox)
        let second = events.makeReminder(title: "Second", calendar: inbox)
        events.fetchedReminders = [first, second]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()

        #expect(await store.setCompleted(first))
        for _ in 0..<10 where sleeper.pendingCount == 0 {
            await Task.yield()
        }
        #expect(await store.setCompleted(second))
        for _ in 0..<10 where sleeper.pendingCount < 2 {
            await Task.yield()
        }

        #expect(store.recentlyCompletedReminder === second)
        sleeper.resumeNext()
        await Task.yield()
        #expect(store.recentlyCompletedReminder === second)

        #expect(await store.undoRecentCompletion())
        #expect(first.isCompleted)
        #expect(!second.isCompleted)
        #expect(store.reminders.count == 1)
        #expect(store.reminders.first === second)
        sleeper.resumeAll()
    }

    @Test("Out-of-order completion reloads cannot replace the newest undo")
    func outOfOrderCompletionReloads() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let first = events.makeReminder(title: "First", calendar: inbox)
        let second = events.makeReminder(title: "Second", calendar: inbox)
        events.fetchedReminders = [first, second]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        events.completesFetchImmediately = false

        let firstCompletion = Task { await store.setCompleted(first) }
        for _ in 0..<10 where events.pendingFetchCompletions.count < 1 {
            await Task.yield()
        }
        let secondCompletion = Task { await store.setCompleted(second) }
        for _ in 0..<10 where events.pendingFetchCompletions.count < 2 {
            await Task.yield()
        }
        let firstReload = try #require(events.pendingFetchCompletions.first)
        let secondReload = try #require(events.pendingFetchCompletions.dropFirst().first)

        secondReload([first, second])
        #expect(await secondCompletion.value)
        #expect(store.recentlyCompletedReminder === second)

        firstReload([first, second])
        #expect(await firstCompletion.value)
        #expect(store.recentlyCompletedReminder === second)
        sleeper.resumeAll()
    }

    @Test("A pending completion cannot recreate undo after switching lists")
    func completionReloadAfterListSwitch() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let work = events.makeCalendar(title: "Work")
        let inboxReminder = events.makeReminder(title: "Inbox task", calendar: inbox)
        let workReminder = events.makeReminder(title: "Work task", calendar: work)
        events.calendarsStub = [inbox, work]
        events.defaultCalendarStub = inbox
        events.fetchedReminders = [inboxReminder]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        events.completesFetchImmediately = false

        let completion = Task { await store.setCompleted(inboxReminder) }
        for _ in 0..<10 where events.pendingFetchCompletions.count < 1 {
            await Task.yield()
        }
        store.selectCalendar(work.calendarIdentifier)
        for _ in 0..<10 where events.pendingFetchCompletions.count < 2 {
            await Task.yield()
        }

        let completionReload = try #require(events.pendingFetchCompletions.first)
        let selectedListReload = try #require(
            events.pendingFetchCompletions.dropFirst().first
        )
        completionReload([inboxReminder])
        #expect(await completion.value)
        #expect(store.selectedCalendar === work)
        #expect(store.recentlyCompletedReminder == nil)

        selectedListReload([workReminder])
        for _ in 0..<10 where store.reminders.first !== workReminder {
            await Task.yield()
        }
        #expect(store.reminders.first === workReminder)
        #expect(store.recentlyCompletedReminder == nil)
        sleeper.resumeAll()
    }

    @Test("Creating a list dismisses undo from the previously selected list")
    func newListDismissesCompletionUndo() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(title: "Completed", calendar: inbox)
        events.fetchedReminders = [reminder]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        #expect(await store.setCompleted(reminder))
        #expect(store.recentlyCompletedReminder === reminder)

        #expect(await store.createCalendar(title: "Projects"))

        #expect(store.selectedCalendarTitle == "Projects")
        #expect(store.recentlyCompletedReminder == nil)
        #expect(!(await store.undoRecentCompletion()))
        sleeper.resumeAll()
    }

    @Test("Fallback calendar selection dismisses undo from a removed list")
    func fallbackListDismissesCompletionUndo() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let work = events.makeCalendar(title: "Work")
        events.calendarsStub = [inbox, work]
        events.defaultCalendarStub = inbox
        let inboxReminder = events.makeReminder(title: "Inbox task", calendar: inbox)
        let workReminder = events.makeReminder(title: "Work task", calendar: work)
        events.fetchedReminders = [inboxReminder]
        let sleeper = CompletionUndoTestSleeper()
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        #expect(await store.setCompleted(inboxReminder))
        #expect(store.recentlyCompletedReminder === inboxReminder)

        events.calendarsStub = [work]
        events.defaultCalendarStub = work
        events.fetchedReminders = [workReminder]
        let fetchCount = events.fetchCount
        NotificationCenter.default.post(
            name: .EKEventStoreChanged,
            object: events.notificationObject
        )
        for _ in 0..<10 where events.fetchCount == fetchCount {
            await Task.yield()
        }

        #expect(store.selectedCalendar === work)
        #expect(store.recentlyCompletedReminder == nil)
        #expect(store.reminders.first === workReminder)
        sleeper.resumeAll()
    }

    @Test("Update applies selected fields, preserves custom recurrence, and stamps sync time")
    func updateSelectedFields() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(title: "Original", calendar: inbox)
        let customRule = EKRecurrenceRule(
            recurrenceWith: .weekly,
            interval: 2,
            end: nil
        )
        reminder.notes = "Old notes"
        reminder.priority = 9
        reminder.recurrenceRules = [customRule]
        events.fetchedReminders = [reminder]
        let syncDate = fixedDate(2026, 8, 9, hour: 11)
        let store = RemindersStore(eventStore: events, now: { syncDate })
        await store.start()

        var draft = ReminderDraft(reminder: reminder)
        draft.title = "  Updated  "
        draft.notes = " \n "
        draft.hasDueDate = true
        draft.hasDueTime = true
        draft.dueDate = fixedDate(2026, 9, 12, hour: 16, minute: 45)
        draft.priority = .high
        draft.recurrence = .custom

        await store.update(
            reminder,
            with: draft,
            fields: [.title, .notes, .dueDate, .priority, .recurrence]
        )

        #expect(reminder.title == "Updated")
        #expect(reminder.notes == nil)
        #expect(reminder.notchDueDate == draft.dueDate)
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = .autoupdatingCurrent
        let expectedTimedComponents = localCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: draft.dueDate
        )
        #expect(reminder.dueDateComponents?.hour == expectedTimedComponents.hour)
        #expect(reminder.dueDateComponents?.minute == expectedTimedComponents.minute)
        #expect(reminder.dueDateComponents?.timeZone != nil)
        #expect(reminder.priority == ReminderPriorityOption.high.rawValue)
        #expect(reminder.recurrenceRules?.first === customRule)
        #expect(store.lastSyncedAt == syncDate)
        #expect(store.syncState == .synced)
    }

    @Test("Date-only updates omit time; disabling due values and recurrence clears both")
    func dueDateAndRecurrenceClearing() async {
        let defaultsSuite = "NotchDoTests.dueMode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(
            title: "Original",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 3, hour: 9, minute: 30)
        )
        reminder.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        ]
        events.fetchedReminders = [reminder]
        let store = RemindersStore(eventStore: events, userDefaults: defaults)
        await store.start()

        var draft = ReminderDraft(reminder: reminder)
        draft.hasDueDate = true
        draft.hasDueTime = false
        draft.dueDate = fixedDate(2026, 10, 2, hour: 22, minute: 10)
        draft.recurrence = .monthly
        await store.update(reminder, with: draft, fields: [.dueDate, .recurrence])
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = .autoupdatingCurrent
        let expectedAllDayComponents = localCalendar.dateComponents(
            [.year, .month, .day],
            from: draft.dueDate
        )
        #expect(reminder.dueDateComponents?.year == expectedAllDayComponents.year)
        #expect(reminder.dueDateComponents?.month == expectedAllDayComponents.month)
        #expect(reminder.dueDateComponents?.day == expectedAllDayComponents.day)
        #expect(reminder.dueDateComponents?.hour == nil)
        #expect(reminder.dueDateComponents?.timeZone == nil)
        #expect(reminder.recurrenceRules?.first?.frequency == .monthly)

        draft.hasDueDate = false
        draft.hasDueTime = false
        draft.recurrence = .never
        await store.update(reminder, with: draft, fields: [.dueDate, .recurrence])
        #expect(reminder.dueDateComponents == nil)
        #expect(store.dueMode(for: reminder) == .none)
        #expect(reminder.recurrenceRules?.isEmpty != false)
    }

    @Test("Blank title is excluded without blocking other fields; no effective fields do not save")
    func blankTitleFiltering() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(title: "Original", calendar: inbox)
        events.fetchedReminders = [reminder]
        let store = RemindersStore(eventStore: events)
        await store.start()

        var draft = ReminderDraft(reminder: reminder)
        draft.title = "  "
        let titleOnlyResult = await store.update(reminder, with: draft, fields: [.title])
        #expect(titleOnlyResult.succeeded)
        #expect(titleOnlyResult.rejectedFields == [.title])
        #expect(events.savedReminders.isEmpty)

        draft.notes = "Still saved"
        let mixedResult = await store.update(
            reminder,
            with: draft,
            fields: [.title, .notes]
        )
        #expect(mixedResult.succeeded)
        #expect(mixedResult.rejectedFields == [.title])
        #expect(reminder.title == "Original")
        #expect(reminder.notes == "Still saved")
        #expect(events.savedReminders.count == 1)
    }

    @Test("Update failure restores every mutated EventKit field")
    func updateRollback() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let originalDue = dueComponents(2026, 8, 3, hour: 9, minute: 15)
        let originalRule = EKRecurrenceRule(
            recurrenceWith: .yearly,
            interval: 1,
            end: nil
        )
        let reminder = events.makeReminder(
            title: "Original",
            calendar: inbox,
            dueDateComponents: originalDue
        )
        reminder.notes = "Original notes"
        reminder.priority = 5
        reminder.recurrenceRules = [originalRule]
        let originalDueDate = reminder.notchDueDate
        events.fetchedReminders = [reminder]
        let store = RemindersStore(eventStore: events)
        await store.start()
        events.saveError = TestFailure.requested

        var draft = ReminderDraft(reminder: reminder)
        draft.title = "Changed"
        draft.notes = "Changed notes"
        draft.hasDueDate = false
        draft.hasDueTime = false
        draft.priority = .high
        draft.recurrence = .daily
        let result = await store.update(
            reminder,
            with: draft,
            fields: [.title, .notes, .dueDate, .priority, .recurrence]
        )

        #expect(!result.succeeded)
        #expect(result.rejectedFields.isEmpty)
        #expect(reminder.title == "Original")
        #expect(reminder.notes == "Original notes")
        #expect(reminder.notchDueDate == originalDueDate)
        #expect(reminder.priority == 5)
        #expect(reminder.recurrenceRules?.first === originalRule)
        guard case .failed = store.syncState else {
            Issue.record("An update save error should be surfaced")
            return
        }
    }

    @Test("Delete removes and reloads on success, but preserves data on failure")
    func delete() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(title: "Delete me", calendar: inbox)
        let recurrenceRule = EKRecurrenceRule(
            recurrenceWith: .daily,
            interval: 1,
            end: nil
        )
        reminder.recurrenceRules = [recurrenceRule]
        events.fetchedReminders = [reminder]
        let store = RemindersStore(eventStore: events)
        await store.start()

        events.removeError = TestFailure.requested
        await store.delete(reminder)
        #expect(store.reminders.contains { $0 === reminder })
        #expect(reminder.recurrenceRules?.first === recurrenceRule)
        #expect(events.removedReminders.isEmpty)
        guard case .failed = store.syncState else {
            Issue.record("A remove error should be surfaced")
            return
        }

        events.removeError = nil
        await store.delete(reminder)
        #expect(store.reminders.isEmpty)
        #expect(events.removedReminders.last === reminder)
    }

    @Test("Delete removes the reminder immediately and rolls back if EventKit fails")
    func optimisticDelete() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(title: "Delete me", calendar: inbox)
        events.fetchedReminders = [reminder]
        let store = RemindersStore(eventStore: events)
        await store.start()

        events.completesFetchImmediately = false
        events.removeError = TestFailure.requested
        await store.delete(reminder)
        #expect(store.reminders.contains { $0 === reminder })
        guard case .failed = store.syncState else {
            Issue.record("A failed delete should restore the reminder and surface the error")
            return
        }

        events.removeError = nil
        let deletion = Task { await store.delete(reminder) }
        for _ in 0..<20 where store.reminders.contains(where: { $0 === reminder }) {
            await Task.yield()
        }
        #expect(store.reminders.isEmpty)
        #expect(store.syncState == .syncing)
        let completion = try #require(events.pendingFetchCompletions.last)
        completion([])
        await deletion.value
        #expect(store.reminders.isEmpty)
        #expect(events.removedReminders.last === reminder)
    }

    @Test("Saving a timed reminder attaches a due-time alarm and clearing time removes it")
    func timedReminderAlarms() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        events.defaultCalendarStub = inbox
        let store = RemindersStore(eventStore: events)
        await store.start()
        let dueDate = fixedDate(2026, 8, 25, hour: 9, minute: 30)

        #expect(await store.addReminder(
            draft: ReminderDraft(title: "Standup", dueDate: dueDate),
            calendarIdentifier: inbox.calendarIdentifier
        ))
        let reminder = try #require(events.savedReminders.last)
        let alarm = try #require(reminder.alarms?.first)
        #expect(alarm.absoluteDate == reminder.notchDueDate)

        var draft = ReminderDraft(reminder: reminder)
        draft.hasDueTime = false
        await store.update(reminder, with: draft, fields: [.dueDate])
        #expect(reminder.dueDateComponents?.hour == nil)
        #expect(reminder.alarms?.isEmpty != false)
    }

    @Test("Completing a repeating reminder keeps the next occurrence and skips Undo")
    func recurringCompletionDoesNotOfferUndo() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let reminder = events.makeReminder(
            title: "Water plants",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 24)
        )
        reminder.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        ]
        events.fetchedReminders = [reminder]
        let store = RemindersStore(eventStore: events)
        await store.start()

        #expect(await store.setCompleted(reminder))
        #expect(reminder.isCompleted)
        #expect(store.recentlyCompletedReminder == nil)
        #expect(store.reminders.count == 1)
        let spawned = try #require(store.reminders.first)
        #expect(spawned !== reminder)
        #expect(spawned.title == "Water plants")
        #expect(!spawned.isCompleted)
        #expect(!(await store.undoRecentCompletion()))
        #expect(reminder.isCompleted)
        #expect(store.reminders.first === spawned)
        #expect(events.removedReminders.isEmpty)
    }

    @Test("Undo of a later reminder does not delete another repeating reminder with the same title")
    func undoDoesNotDeleteIndependentRepeatingReminder() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let repeating = events.makeReminder(
            title: "Water plants",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 24)
        )
        repeating.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        ]
        let independent = events.makeReminder(
            title: "Water plants",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 26)
        )
        independent.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
        ]
        let ordinary = events.makeReminder(title: "Buy soil", calendar: inbox)
        events.fetchedReminders = [repeating, independent, ordinary]
        let sleeper = CompletionUndoTestSleeper()
        defer { sleeper.resumeAll() }
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()

        #expect(await store.setCompleted(repeating))
        #expect(store.recentlyCompletedReminder == nil)
        #expect(store.reminders.contains { $0 === independent })

        #expect(await store.setCompleted(ordinary))
        #expect(store.recentlyCompletedReminder === ordinary)
        #expect(await store.undoRecentCompletion())
        #expect(!ordinary.isCompleted)
        #expect(repeating.isCompleted)
        #expect(store.reminders.contains { $0 === independent })
        #expect(store.reminders.contains { $0 === ordinary })
        #expect(events.removedReminders.isEmpty)
    }

    @Test("A stale repeating completion cannot attach spawned state to a newer Undo")
    func staleRepeatingCompletionDoesNotHijackUndo() async throws {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        events.calendarsStub = [inbox]
        let repeating = events.makeReminder(
            title: "Water plants",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 24)
        )
        repeating.recurrenceRules = [
            EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        ]
        let ordinary = events.makeReminder(title: "Buy soil", calendar: inbox)
        events.fetchedReminders = [repeating, ordinary]
        let sleeper = CompletionUndoTestSleeper()
        defer { sleeper.resumeAll() }
        let store = RemindersStore(
            eventStore: events,
            completionUndoSleep: sleeper.sleep
        )
        await store.start()
        events.completesFetchImmediately = false

        let repeatingCompletion = Task { await store.setCompleted(repeating) }
        for _ in 0..<20 where events.pendingFetchCompletions.isEmpty {
            await Task.yield()
        }
        let ordinaryCompletion = Task { await store.setCompleted(ordinary) }
        for _ in 0..<20 where events.pendingFetchCompletions.count < 2 {
            await Task.yield()
        }

        let ordinaryReload = try #require(events.pendingFetchCompletions.dropFirst().first)
        ordinaryReload(events.fetchedReminders)
        #expect(await ordinaryCompletion.value)
        #expect(store.recentlyCompletedReminder === ordinary)

        let repeatingReload = try #require(events.pendingFetchCompletions.first)
        repeatingReload(events.fetchedReminders)
        #expect(await repeatingCompletion.value)
        #expect(store.recentlyCompletedReminder === ordinary)

        events.completesFetchImmediately = true
        #expect(await store.undoRecentCompletion())
        #expect(!ordinary.isCompleted)
        #expect(repeating.isCompleted)
        #expect(events.removedReminders.isEmpty)
        #expect(
            events.fetchedReminders?.contains {
                $0.title == "Water plants" && !$0.isCompleted
            } == true
        )
        sleeper.resumeAll()
    }

    @Test("A calendar-day change reloads Today membership and refreshes date context")
    func calendarDayChangeReloadsSmartScopes() async {
        let events = FakeReminderEventStore()
        let inbox = events.makeCalendar(title: "Inbox")
        let today = events.makeReminder(
            title: "Due today",
            calendar: inbox,
            dueDateComponents: dueComponents(2026, 8, 24)
        )
        events.calendarsStub = [inbox]
        events.defaultCalendarStub = inbox
        events.fetchedReminders = [today]
        var current = fixedDate(2026, 8, 24, hour: 18)
        let dayChanges = NotificationCenter()
        let store = RemindersStore(
            eventStore: events,
            now: { current },
            calendar: fixedCalendar(),
            calendarDayNotificationCenter: dayChanges
        )
        await store.start()
        store.selectSmartScope(.today)
        for _ in 0..<20 where store.selectedSmartScope != .today || store.reminders.isEmpty {
            await Task.yield()
        }
        #expect(store.reminders.first === today)
        let revision = store.dateContextRevision

        current = fixedDate(2026, 8, 25, hour: 1)
        dayChanges.post(name: .NSCalendarDayChanged, object: nil)
        for _ in 0..<20 where store.reminders.contains(where: { $0 === today }) {
            await Task.yield()
        }

        #expect(store.reminders.isEmpty)
        #expect(store.dateContextRevision == revision + 1)
        #expect(
            today.notchDueMetadata(
                relativeTo: store.referenceDate,
                calendar: store.referenceCalendar
            )?.isOverdue == true
        )
    }
}
