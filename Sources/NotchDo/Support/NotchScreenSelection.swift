import AppKit

enum NotchScreenSelection {
    static func preferredScreen(
        from screens: [NSScreen],
        main: NSScreen?,
        pointer: CGPoint
    ) -> NSScreen? {
        if let notchedScreen = screens.first(where: isNotched) {
            return notchedScreen
        }
        return screenContainingPointer(pointer, screens: screens, main: main)
    }

    static func activeScreen(
        from screens: [NSScreen],
        main: NSScreen?,
        pointer: CGPoint
    ) -> NSScreen? {
        screenContainingPointer(pointer, screens: screens, main: main)
    }

    static func preferredIndex(
        in geometries: [NotchScreenGeometry],
        pointer: CGPoint
    ) -> Int? {
        if let index = geometries.firstIndex(where: isNotched) {
            return index
        }
        return indexContainingPointer(pointer, geometries: geometries)
    }

    static func activeIndex(
        in geometries: [NotchScreenGeometry],
        pointer: CGPoint
    ) -> Int? {
        indexContainingPointer(pointer, geometries: geometries)
    }

    private static func screenContainingPointer(
        _ pointer: CGPoint,
        screens: [NSScreen],
        main: NSScreen?
    ) -> NSScreen? {
        screens.first(where: { $0.frame.contains(pointer) })
            ?? main
            ?? screens.first
    }

    private static func indexContainingPointer(
        _ pointer: CGPoint,
        geometries: [NotchScreenGeometry]
    ) -> Int? {
        geometries.firstIndex(where: { $0.frame.contains(pointer) })
            ?? (geometries.isEmpty ? nil : 0)
    }

    private static func isNotched(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0
            && screen.auxiliaryTopLeftArea != nil
            && screen.auxiliaryTopRightArea != nil
    }

    private static func isNotched(_ geometry: NotchScreenGeometry) -> Bool {
        geometry.safeAreaTopInset > 0
            && geometry.auxiliaryTopLeftArea != nil
            && geometry.auxiliaryTopRightArea != nil
    }
}
