import CoreGraphics
import Foundation

enum NotchPointerPollingPolicy {
    static let interval: TimeInterval = 1.0 / 60.0
    static let tolerance: TimeInterval = 1.0 / 120.0
    static let topEdgeProximity: CGFloat = 60
    /// `CGRect.contains` excludes its maximum edge, where the pointer rests when
    /// pushed against the top of the screen. Matches the notch trigger area.
    static let topEdgeOvershoot: CGFloat = 2

    static func shouldPoll(
        pointer: CGPoint,
        screenFrame: CGRect,
        isExpanded: Bool
    ) -> Bool {
        if isExpanded { return true }
        return topEdgeProximityBand(in: screenFrame).contains(pointer)
    }

    static func topEdgeProximityBand(in screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX,
            y: screenFrame.maxY - topEdgeProximity,
            width: screenFrame.width,
            height: topEdgeProximity + topEdgeOvershoot
        )
    }
}
