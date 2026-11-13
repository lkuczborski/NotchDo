import Testing
@testable import NotchDo

@Suite("Quick capture update safety", .serialized)
@MainActor
struct QuickCaptureUpdateSafetyTests {
    @Test("Temporary focus loss preserves the draft until resumed or explicitly dismissed")
    func temporarilyHiddenDraft() async {
        let fake = FakeReminderEventStore()
        fake.calendarsStub = [fake.makeCalendar(title: "Inbox")]
        let reminders = RemindersStore(eventStore: fake)
        await reminders.start()
        let safety = UpdateSafetyStore()
        let session = QuickCaptureSession(store: reminders, updateSafety: safety)
        session.prepare()
        session.title = "Finish after checking updates"
        session.notes = "Keep these details"

        session.endPresentation(discardDraft: false)
        #expect(safety.hasPendingEdits)
        session.prepare()
        #expect(session.title == "Finish after checking updates")
        #expect(session.notes == "Keep these details")
        #expect(safety.hasPendingEdits)

        session.endPresentation()
        #expect(!safety.hasPendingEdits)
        session.prepare()
        #expect(session.title.isEmpty)
        #expect(session.notes.isEmpty)
    }

    @Test("A failed save keeps the active draft protected")
    func failedSave() async {
        let fake = FakeReminderEventStore()
        fake.calendarsStub = [fake.makeCalendar(title: "Inbox")]
        let reminders = RemindersStore(eventStore: fake)
        await reminders.start()
        let safety = UpdateSafetyStore()
        let session = QuickCaptureSession(store: reminders, updateSafety: safety)
        session.prepare()
        #expect(!safety.hasPendingEdits)
        session.notes = "Unsaved notes"
        #expect(safety.hasPendingEdits)
        session.title = "Keep this reminder"
        fake.saveError = TestFailure.requested
        #expect(await session.submit() == false)
        #expect(safety.hasPendingEdits)
        session.endPresentation()
        #expect(!safety.hasPendingEdits)
    }

    @Test("A save remains protected after its panel is dismissed")
    func dismissedSave() async {
        let fake = FakeReminderEventStore()
        fake.calendarsStub = [fake.makeCalendar(title: "Inbox")]
        let reminders = RemindersStore(eventStore: fake)
        await reminders.start()
        let safety = UpdateSafetyStore()
        let session = QuickCaptureSession(store: reminders, updateSafety: safety)
        session.prepare()
        session.title = "Save before updating"
        fake.completesFetchImmediately = false
        let submission = Task { await session.submit() }
        while fake.pendingFetchCompletions.isEmpty { await Task.yield() }

        session.endPresentation()
        #expect(safety.hasPendingEdits)
        fake.pendingFetchCompletions.removeFirst()(fake.fetchedReminders)
        #expect(await submission.value)
        #expect(!safety.hasPendingEdits)
    }

    @Test("Finishing an old presentation does not clear a new draft")
    func stalePresentationSave() async {
        let fake = FakeReminderEventStore()
        fake.calendarsStub = [fake.makeCalendar(title: "Inbox")]
        let reminders = RemindersStore(eventStore: fake)
        await reminders.start()
        let safety = UpdateSafetyStore()
        let session = QuickCaptureSession(store: reminders, updateSafety: safety)
        session.prepare()
        session.title = "First reminder"
        fake.completesFetchImmediately = false
        let submission = Task { await session.submit() }
        while fake.pendingFetchCompletions.isEmpty { await Task.yield() }
        session.prepare()
        session.title = "Second reminder"
        fake.pendingFetchCompletions.removeFirst()(fake.fetchedReminders)

        #expect(await submission.value == false)
        #expect(safety.hasPendingEdits)
        #expect(session.title == "Second reminder")
        session.title = ""
        #expect(!safety.hasPendingEdits)
    }
}
