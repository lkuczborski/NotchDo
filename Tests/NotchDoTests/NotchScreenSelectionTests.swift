import CoreGraphics
import Testing
@testable import NotchDo

@Suite("Notch screen selection")
struct NotchScreenSelectionTests {
    @Test("Empty screen lists resolve to no display")
    func emptyScreens() {
        #expect(
            NotchScreenSelection.preferredIndex(in: [], pointer: .zero) == nil
        )
        #expect(
            NotchScreenSelection.activeIndex(in: [], pointer: .zero) == nil
        )
    }

    @Test("A notched display wins over the pointer display")
    func prefersNotchedDisplay() {
        let external = NotchScreenGeometry(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            safeAreaTopInset: 0,
            auxiliaryTopLeftArea: nil,
            auxiliaryTopRightArea: nil
        )
        let notched = NotchScreenGeometry(
            frame: CGRect(x: 1440, y: 0, width: 1512, height: 982),
            safeAreaTopInset: 38,
            auxiliaryTopLeftArea: CGRect(x: 1440, y: 944, width: 640, height: 38),
            auxiliaryTopRightArea: CGRect(x: 2312, y: 944, width: 640, height: 38)
        )

        #expect(
            NotchScreenSelection.preferredIndex(
                in: [external, notched],
                pointer: CGPoint(x: 20, y: 20)
            ) == 1
        )
        #expect(
            NotchScreenSelection.activeIndex(
                in: [external, notched],
                pointer: CGPoint(x: 20, y: 20)
            ) == 0
        )
    }
}
