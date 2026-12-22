import Foundation

@MainActor
final class TestDelaySleeper {
    private var continuations: [UUID: CheckedContinuation<Void, Never>] = [:]

    var pendingCount: Int {
        continuations.count
    }

    func sleep(for duration: Duration) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                continuations[id] = continuation
            }
        } onCancel: {
            Task { @MainActor in
                self.resume(id)
            }
        }
    }

    func resumeNext() {
        guard let id = continuations.keys.first else { return }
        resume(id)
    }

    func resumeAll() {
        let ids = Array(continuations.keys)
        ids.forEach(resume)
    }

    private func resume(_ id: UUID) {
        continuations.removeValue(forKey: id)?.resume()
    }
}
