import SwiftUI

struct VerticalScrollIndicatorMetrics: Equatable {
    let contentOffset: CGFloat
    let contentHeight: CGFloat
    let viewportHeight: CGFloat

    var isScrollable: Bool {
        contentHeight > viewportHeight + 1
    }

    func thumbHeight(in trackHeight: CGFloat) -> CGFloat {
        guard contentHeight > 0 else { return trackHeight }
        return min(trackHeight, max(28, trackHeight * viewportHeight / contentHeight))
    }

    func thumbOffset(in trackHeight: CGFloat) -> CGFloat {
        let thumbHeight = thumbHeight(in: trackHeight)
        let scrollRange = max(contentHeight - viewportHeight, 1)
        let progress = min(max(contentOffset / scrollRange, 0), 1)
        return progress * max(trackHeight - thumbHeight, 0)
    }
}

/// Changing this while visible flashes the indicator once, as a sign that the
/// list continues below the fold.
struct ScrollIndicatorHint: Equatable {
    let isVisible: Bool
    let contentID: String?
}

extension View {
    /// Pass a model when an AppKit bridge measures the scroll view, because
    /// SwiftUI doesn't report scroll geometry for `List` on macOS.
    @ViewBuilder
    func transientVerticalScrollIndicator(
        trigger: Int = 0,
        hint: ScrollIndicatorHint,
        model: ScrollIndicatorModel? = nil
    ) -> some View {
        if let model {
            modifier(TransientVerticalScrollIndicatorModifier(
                trigger: trigger, hint: hint, model: model
            ))
        } else if #available(macOS 15.0, *) {
            modifier(ScrollGeometryIndicatorModifier(hint: hint))
        } else {
            self
        }
    }
}

@available(macOS 15.0, *)
private struct ScrollGeometryIndicatorModifier: ViewModifier {
    let hint: ScrollIndicatorHint

    @State private var model = ScrollIndicatorModel()
    @State private var trigger = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: VerticalScrollIndicatorMetrics.self) { geometry in
                VerticalScrollIndicatorMetrics(
                    contentOffset: geometry.contentOffset.y + geometry.contentInsets.top,
                    contentHeight: geometry.contentSize.height,
                    viewportHeight: geometry.containerSize.height
                )
            } action: { _, newMetrics in
                model.metrics = newMetrics
            }
            .onScrollPhaseChange { _, newPhase in
                if newPhase.isScrolling {
                    trigger &+= 1
                }
            }
            .modifier(TransientVerticalScrollIndicatorModifier(
                trigger: trigger, hint: hint, model: model
            ))
    }
}

private struct TransientVerticalScrollIndicatorModifier: ViewModifier {
    let trigger: Int
    let hint: ScrollIndicatorHint
    let model: ScrollIndicatorModel

    @State private var isFlashing = false
    @State private var hideTask: Task<Void, Never>?
    @State private var hintTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            // `.hidden` still shows a permanent scroll bar when a mouse is
            // connected or the system is set to always show scroll bars.
            .scrollIndicators(.never)
            .onChange(of: trigger) { _, _ in
                flashIndicator()
            }
            .onChange(of: hint, initial: true) { _, newHint in
                scheduleHint(newHint)
            }
            .overlay(alignment: .topTrailing) {
                ScrollIndicatorThumb(model: model)
                    .opacity(isFlashing ? 1 : 0)
                    .padding(.vertical, 2)
                    .padding(.trailing, 3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onDisappear {
                hideTask?.cancel()
                hintTask?.cancel()
            }
    }

    private func scheduleHint(_ hint: ScrollIndicatorHint) {
        hintTask?.cancel()
        guard hint.isVisible else { return }
        hintTask = Task { @MainActor in
            // Let the panel finish opening and the new list lay out first.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            flashIndicator(for: .milliseconds(900))
        }
    }

    private func flashIndicator(for duration: Duration = .milliseconds(650)) {
        guard model.metrics.isScrollable else { return }
        hideTask?.cancel()
        withAnimation(.easeOut(duration: 0.08)) {
            isFlashing = true
        }

        hideTask = Task { @MainActor in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                isFlashing = false
            }
        }
    }
}

/// Reads the scroll position on its own so scrolling doesn't redraw the list.
private struct ScrollIndicatorThumb: View {
    let model: ScrollIndicatorModel

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(.white.opacity(0.22))
                .frame(width: 3, height: model.metrics.thumbHeight(in: geometry.size.height))
                .offset(y: model.metrics.thumbOffset(in: geometry.size.height))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
