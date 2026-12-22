import AppKit
import SwiftUI

@MainActor
final class NotchPanelController: NSObject {
    private let store: RemindersStore
    private let updater: UpdaterStore
    private let updateSafety: UpdateSafetyStore
    private let layout: NotchLayoutModel
    private let interaction = NotchInteractionModel()
    private var anchorScreen: NSScreen?
    private var panel: NotchPanel?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var pointerPollingTimer: Timer?

    init(store: RemindersStore, updater: UpdaterStore, updateSafety: UpdateSafetyStore) {
        self.store = store
        self.updater = updater
        self.updateSafety = updateSafety
        if let screen = Self.preferredScreen() {
            self.layout = NotchLayoutModel(screen: screen)
            self.anchorScreen = screen
        } else {
            self.layout = NotchLayoutModel(
                geometry: NotchScreenGeometry(
                    frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                    safeAreaTopInset: 0,
                    auxiliaryTopLeftArea: nil,
                    auxiliaryTopRightArea: nil
                )
            )
            self.anchorScreen = nil
        }
        super.init()
        interaction.onExpansionChange = { [weak self] expanded in
            self?.setExpanded(expanded)
        }
        interaction.onInteraction = { [weak self] in
            self?.refreshAuthorizationForPanelInteraction()
        }
        if anchorScreen != nil {
            configurePanel()
            installPointerMonitoring()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillTerminate),
            name: NSApplication.willTerminateNotification,
            object: nil
        )
    }

    func show() {
        panel?.orderFrontRegardless()
        updatePointerLocation()
    }

    private func configurePanel() {
        // Keep the WindowServer surface fixed. Only the SwiftUI mask animates,
        // so Core Animation can pace the transition for the active display.
        let frame = frame(for: layout.metrics.expandedSize)
        let panel = NotchPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        let rootView = NotchRootView(store: store, layout: layout, interaction: interaction)
            .environment(updater)
            .environment(\.updateSafety, updateSafety)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.wantsLayer = true
        hostingView.layerContentsRedrawPolicy = .onSetNeedsDisplay
        panel.contentView = hostingView

        self.panel = panel
    }

    private func installPointerMonitoring() {
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDown,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged
        ]

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            // AppKit delivers global mouse monitors on the main thread.
            MainActor.assumeIsolated {
                self?.updatePointerLocation()
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.updatePointerLocation()
            if event.type == .leftMouseDown, event.window === self?.panel {
                self?.interaction.registerInteraction()
            }
            return event
        }

        updatePointerLocation()
    }

    private func updatePointerLocation() {
        guard let panel else { return }
        let pointer = NSEvent.mouseLocation
        let activeRect = interaction.isExpanded
            ? panel.frame.insetBy(dx: -3, dy: -3)
            : layout.metrics.notchTriggerRect
        interaction.updatePointerInside(activeRect.contains(pointer))
        updatePointerPolling(pointer: pointer)
    }

    private func updatePointerPolling(pointer: CGPoint) {
        let screenFrame = anchorScreen?.frame ?? panel?.screen?.frame
        guard let screenFrame else {
            stopPointerPolling()
            return
        }
        if NotchPointerPollingPolicy.shouldPoll(
            pointer: pointer,
            screenFrame: screenFrame,
            isExpanded: interaction.isExpanded
        ) {
            startPointerPollingIfNeeded()
        } else {
            stopPointerPolling()
        }
    }

    private func startPointerPollingIfNeeded() {
        guard pointerPollingTimer == nil else { return }
        // Mouse monitors normally trigger expansion immediately. This fallback
        // only samples while the pointer is near the top edge or the panel is
        // expanded, covering the hardware cutout where macOS can omit an event.
        let timer = Timer(
            timeInterval: NotchPointerPollingPolicy.interval,
            target: self,
            selector: #selector(pointerPollingTick),
            userInfo: nil,
            repeats: true
        )
        timer.tolerance = NotchPointerPollingPolicy.tolerance
        RunLoop.main.add(timer, forMode: .common)
        pointerPollingTimer = timer
    }

    private func stopPointerPolling() {
        pointerPollingTimer?.invalidate()
        pointerPollingTimer = nil
    }

    @objc
    private func pointerPollingTick() {
        updatePointerLocation()
    }

    private func setExpanded(_ expanded: Bool) {
        guard let panel else { return }
        if expanded {
            panel.ignoresMouseEvents = false
            panel.makeKey()
        } else {
            panel.ignoresMouseEvents = true
            panel.resignKey()
        }
        updatePointerPolling(pointer: NSEvent.mouseLocation)
    }

    private func refreshAuthorizationForPanelInteraction() {
        Task {
            await store.refreshAuthorization()
        }
    }

    private func frame(for size: CGSize) -> CGRect {
        let metrics = layout.metrics
        return CGRect(
            x: metrics.anchorX - size.width / 2,
            y: metrics.screenTop - size.height,
            width: size.width,
            height: size.height
        )
    }

    private static func preferredScreen() -> NSScreen? {
        NotchScreenSelection.preferredScreen(
            from: NSScreen.screens,
            main: NSScreen.main,
            pointer: NSEvent.mouseLocation
        )
    }

    @objc
    private func screenParametersDidChange() {
        guard let screen = Self.preferredScreen() else { return }
        anchorScreen = screen
        layout.update(for: screen)
        if panel == nil {
            configurePanel()
            installPointerMonitoring()
            panel?.orderFrontRegardless()
        }
        guard let panel else { return }
        panel.setFrame(frame(for: layout.metrics.expandedSize), display: true)
        updatePointerLocation()
    }

    @objc
    private func applicationWillTerminate() {
        stopPointerPolling()
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }
}
