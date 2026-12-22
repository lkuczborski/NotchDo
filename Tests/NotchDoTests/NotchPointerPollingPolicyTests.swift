import CoreGraphics
import Testing
@testable import NotchDo

@Suite("Notch pointer polling policy")
struct NotchPointerPollingPolicyTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test("Idle polling stays off while the pointer is away from the top edge")
    func idlePointerDoesNotPoll() {
        #expect(
            !NotchPointerPollingPolicy.shouldPoll(
                pointer: CGPoint(x: 720, y: 400),
                screenFrame: screen,
                isExpanded: false
            )
        )
        #expect(
            !NotchPointerPollingPolicy.shouldPoll(
                pointer: CGPoint(x: 720, y: 839),
                screenFrame: screen,
                isExpanded: false
            )
        )
    }

    @Test("Polling runs in the top-edge band and while the panel is expanded")
    func proximityAndExpansionPoll() {
        #expect(
            NotchPointerPollingPolicy.shouldPoll(
                pointer: CGPoint(x: 720, y: 860),
                screenFrame: screen,
                isExpanded: false
            )
        )
        #expect(
            NotchPointerPollingPolicy.shouldPoll(
                pointer: CGPoint(x: 20, y: 100),
                screenFrame: screen,
                isExpanded: true
            )
        )
    }

    @Test("Polling runs while the pointer is pushed against the top of the screen")
    func topmostEdgePolls() {
        #expect(
            NotchPointerPollingPolicy.shouldPoll(
                pointer: CGPoint(x: 720, y: screen.maxY),
                screenFrame: screen,
                isExpanded: false
            )
        )
    }
}
