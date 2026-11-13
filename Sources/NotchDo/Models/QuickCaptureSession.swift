import Foundation
import Observation

@MainActor
@Observable
final class QuickCaptureSession {
    private(set) var state = QuickCaptureState()
    private(set) var isSaving = false
    private(set) var errorMessage: String?
    private(set) var presentationID = 0
    private let store: RemindersStore
    private let now: () -> Date
    private let calendar: Calendar
    private let updateSafety: UpdateSafetyStore?
    private let updateDraftID = UUID()
    private var isPresented = false
    private var preservesDraftOnNextPresentation = false

    init(
        store: RemindersStore,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .autoupdatingCurrent,
        updateSafety: UpdateSafetyStore? = nil
    ) {
        self.store = store
        self.now = now
        self.calendar = calendar
        self.updateSafety = updateSafety
    }

    var title: String {
        get { state.title }
        set { state.title = newValue; protectDraft() }
    }

    var notes: String {
        get { state.notes }
        set { state.notes = newValue; protectDraft() }
    }

    var includesDueDate: Bool {
        get { state.includesDueDate }
        set { state.includesDueDate = newValue; protectDraft() }
    }

    var dueDate: Date {
        get { state.dueDate }
        set { state.dueDate = newValue }
    }

    var calendarIdentifier: String? {
        get { state.calendarIdentifier }
        set { state.calendarIdentifier = newValue }
    }

    var canSubmit: Bool {
        state.canSubmit && !isSaving && store.writableCalendars.contains {
            $0.calendarIdentifier == state.calendarIdentifier
        }
    }

    func reconcileDestination() {
        let writable = store.writableCalendars
        guard !writable.contains(where: { $0.calendarIdentifier == state.calendarIdentifier }) else { return }
        state.calendarIdentifier = writable.first(where: {
            $0.calendarIdentifier == store.selectedCalendarIdentifier
        })?.calendarIdentifier ?? writable.first?.calendarIdentifier
    }

    func schedule(_ schedule: ReminderQuickSchedule) {
        var draft = state.reminderDraft
        schedule.apply(to: &draft, now: now(), calendar: calendar)
        state.includesDueDate = draft.hasDueDate
        state.dueDate = draft.dueDate
        protectDraft()
    }

    func isScheduled(_ schedule: ReminderQuickSchedule) -> Bool {
        guard state.includesDueDate, schedule != .clearDate else { return false }
        var draft = state.reminderDraft
        schedule.apply(to: &draft, now: now(), calendar: calendar)
        return calendar.isDate(draft.dueDate, inSameDayAs: state.dueDate)
    }

    func prepare() {
        isPresented = true
        if preservesDraftOnNextPresentation {
            preservesDraftOnNextPresentation = false
            reconcileDestination()
            protectDraft()
            return
        }
        presentationID &+= 1
        state.reset(
            now: now(),
            selectedCalendarIdentifier: store.selectedCalendarIdentifier
        )
        isSaving = false
        errorMessage = nil
        reconcileDestination()
        protectDraft()
    }

    func endPresentation(discardDraft: Bool = true) {
        isPresented = false
        preservesDraftOnNextPresentation = !discardDraft && hasInput
        protectDraft()
    }

    private var hasInput: Bool {
        !state.title.isEmpty || !state.notes.isEmpty || state.includesDueDate
    }

    private func protectDraft() {
        updateSafety?.setPending(
            (isPresented || preservesDraftOnNextPresentation) && hasInput,
            for: updateDraftID,
            reason: "Quick reminder"
        )
    }

    func submit() async -> Bool {
        guard state.canSubmit, !isSaving else { return false }
        guard canSubmit else {
            errorMessage = "Choose a writable Reminders list and try again."
            return false
        }
        let submittedPresentation = presentationID
        let operation = updateSafety?.beginOperation(reason: "Saving a quick reminder")
        defer { if let operation { updateSafety?.endOperation(operation) } }
        isSaving = true
        errorMessage = nil
        let didSave = await store.addReminder(
            draft: state.reminderDraft,
            calendarIdentifier: state.calendarIdentifier
        )
        guard presentationID == submittedPresentation else { return false }
        isSaving = false
        if didSave {
            preservesDraftOnNextPresentation = false
            // The saved draft remains visible until the panel dismisses, but it
            // is no longer unsaved work. A later presentation has its own input.
            updateSafety?.setPending(false, for: updateDraftID, reason: "Quick reminder")
        } else {
            errorMessage = store.syncErrorMessage
                ?? "Choose a writable Reminders list and try again."
        }
        return didSave
    }
}
