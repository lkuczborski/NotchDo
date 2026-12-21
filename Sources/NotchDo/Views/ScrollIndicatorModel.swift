import Observation

@MainActor
@Observable
final class ScrollIndicatorModel {
    var metrics = VerticalScrollIndicatorMetrics(
        contentOffset: 0,
        contentHeight: 0,
        viewportHeight: 0
    )
}
