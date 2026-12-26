import SwiftUI
import AppKit

/// Horizontal distance from the card's centre to the menu bar icon it dropped from.
/// Non-zero only when the panel had to be clamped against a screen edge — the beak
/// slides across so it keeps pointing at the icon.
@MainActor
@Observable
final class PanelAnchor {
    var beakOffsetX: CGFloat = 0

    /// Screen-derived ceiling for the popover's total height, set by `PanelManager` on every
    /// open. Content taller than this scrolls instead of running off the display.
    var maxCardHeight: CGFloat = 0

    /// Natural height of each tab's card. Kept here because the views are rebuilt on every open.
    var cardHeights: [MetricCategory: CGFloat] = [:]

    /// Height the popover is showing, or heading for, inside its taller transparent window.
    @ObservationIgnored var fittedHeight: CGFloat = 0
}

/// Holds the dashboard while it fades, and ignores clicks once it is closing.
///
/// Not `NSWindow.ignoresMouseEvents`: setting that, even to false, turns off the click-through
/// macOS gives a window's transparent parts, and the panel is mostly transparent below a short card.
private final class FadingContainer: NSView {
    var isInteractive = true
    override func hitTest(_ point: NSPoint) -> NSView? { isInteractive ? super.hitTest(point) : nil }
}

@MainActor
class PanelManager {
    private var panel: NSPanel?
    private let monitor: SystemMonitor
    private let anchor = PanelAnchor()
    private weak var statusItem: NSStatusItem?
    private var outsideClickMonitor: Any?
    private var escKeyMonitor: Any?

    private static let fadeKey = "fade"
    private static let fadeInDuration: TimeInterval = 0.16
    private static let fadeOutDuration: TimeInterval = 0.22

    /// What the user asked for. `panel.isVisible` stays true while the panel fades out, so it
    /// cannot tell an open panel from a closing one.
    private(set) var isOpen = false
    /// Tells a finished fade whether a newer open or close has replaced it.
    private var transitionID = 0

    init(monitor: SystemMonitor, statusItem: NSStatusItem?) {
        self.monitor = monitor
        self.statusItem = statusItem
    }

    func toggle() {
        if isOpen {
            close()
        } else {
            show()
        }
    }

    func close() {
        guard isOpen, let panel else { return }
        isOpen = false
        removeDismissMonitors()
        // Closed: only the menu bar's own category still needs live data. The other five
        // monitors and the full-system process scan have nothing left to feed, and a
        // sample landing during the fade would make it stutter.
        monitor.pauseBackground()
        (panel.contentView as? FadingContainer)?.isInteractive = false
        fade(panel, to: 0, duration: Self.fadeOutDuration, timing: .easeOut) { [weak self] in
            self?.finishClosing(panel)
        }
    }

    private func finishClosing(_ panel: NSPanel) {
        panel.orderOut(nil)
        // An ordered-out window's SwiftUI still observes the monitors and re-evaluates every
        // view on each tick, so a closed dashboard kept rendering (and re-ranking processes) in
        // the background. Dropping the view tree stops that and frees its memory; `show()`
        // rebuilds it.
        panel.contentView = nil
    }

    func show() {
        guard !isOpen else { return }
        isOpen = true
        let panel = self.panel ?? createPanel()
        // Reopened during its fade-out, the panel still has its content and fades back in from
        // whatever opacity it had reached.
        if panel.contentView == nil { panel.contentView = makeContentView() }
        // Every tab (and its process list) is reachable once the panel is open.
        monitor.resumeAll()
        // Re-anchor on every open: the icon moves as neighbouring menu extras come and go.
        positionUnderStatusItem(panel)
        (panel.contentView as? FadingContainer)?.isInteractive = true
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installDismissMonitors()

        // Building and measuring the dashboard takes long enough to swallow a fade. Do it while
        // the panel is still transparent, and start the fade once the main thread is free.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        transitionID += 1
        let id = transitionID
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen, self.transitionID == id else { return }
            self.fade(panel, to: 1, duration: Self.fadeInDuration, timing: .easeOut) {}
        }
    }

    /// Fades the content's layer, not the window: the system compositor runs a layer animation,
    /// so it keeps every frame while the app is busy. `alphaValue` is stepped on the main thread,
    /// where one slow view update made the panel jump straight to the end.
    /// `completion` runs only if no newer open or close has started in the meantime.
    private func fade(_ panel: NSPanel, to opacity: Float, duration: TimeInterval,
                      timing: CAMediaTimingFunctionName, completion: @escaping @MainActor () -> Void) {
        transitionID += 1
        let id = transitionID
        guard let view = panel.contentView, let layer = view.layer else { return completion() }

        let animation = CABasicAnimation(keyPath: "opacity")
        // Mid-fade, carry on from what is on screen.
        animation.fromValue = layer.animation(forKey: Self.fadeKey) == nil
            ? Float(view.alphaValue) : layer.presentation()?.opacity ?? Float(view.alphaValue)
        animation.toValue = opacity
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.transitionID == id else { return }
                completion()
            }
        }
        view.alphaValue = CGFloat(opacity)
        layer.add(animation, forKey: Self.fadeKey)
        CATransaction.commit()
    }

    /// Matches native menu extras (Calendar, Control Center): the panel closes on Esc or on
    /// any click outside it. Neither comes for free on a borderless NSPanel — only genuine
    /// NSPopovers get that automatically — so both are wired up manually here, and torn down
    /// on close since a leaked global monitor would keep firing (and leak) after the panel
    /// stops existing.
    private func installDismissMonitors() {
        removeDismissMonitors()

        escKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOpen else { return event }

            if event.keyCode == 53 {  // Esc
                self.close()
                return nil
            }

            let currentRaw = UserDefaults.standard.string(forKey: "selectedCategory") ?? MetricCategory.cpu.rawValue
            if let category = Self.category(for: event, current: MetricCategory(rawValue: currentRaw) ?? .cpu) {
                NotificationCenter.default.post(name: .selectMetricCategory, object: category.rawValue)
                return nil
            }

            return event
        }

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isOpen else { return }
            // A click on the status item button itself is already handled by its own
            // action — closing here first would make that click immediately reopen the
            // panel instead of just toggling it shut.
            if let buttonWindow = self.statusItem?.button?.window, buttonWindow.frame.contains(NSEvent.mouseLocation) {
                return
            }
            self.close()
        }
    }

    /// ← / → step through the categories, ⌘1–⌘6 jump straight to one. Up/Down are deliberately
    /// left alone so they still scroll the pane (HIG § 5.7). This has to be decoded by hand:
    /// SwiftUI's `.keyboardShortcut` needs the key window's command chain, which a borderless
    /// panel hosting an `NSHostingView` never gets.
    static func category(for event: NSEvent, current: MetricCategory) -> MetricCategory? {
        // Only the keys a person holds down. `deviceIndependentFlagsMask` also keeps `.function`
        // and `.numericPad`, which macOS sets on every arrow press — so arrows never matched.
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if flags == .command {
            guard let digit = Int(event.charactersIgnoringModifiers ?? "") else { return nil }
            return MetricCategory.at(oneBasedIndex: digit)
        }

        guard flags.isEmpty else { return nil }
        switch event.keyCode {
        case 123: return .stepping(from: current, by: -1)  // left arrow
        case 124: return .stepping(from: current, by: 1)   // right arrow
        default: return nil
        }
    }

    private func removeDismissMonitors() {
        if let escKeyMonitor { NSEvent.removeMonitor(escKeyMonitor) }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        escKeyMonitor = nil
        outsideClickMonitor = nil
    }

    private func createPanel() -> NSPanel {
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: AppTheme.Panel.windowWidth, height: AppTheme.Panel.windowHeight),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: false
        )

        newPanel.level = .floating
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        // The card draws its own shadow inside the window; the system shadow would trace the
        // full rectangular frame instead of the rounded card.
        newPanel.hasShadow = false
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Anchored to the menu bar icon like a native menu extra — dragging it away would
        // leave the beak pointing at nothing.
        newPanel.isMovableByWindowBackground = false
        // `fade` does this; AppKit's own zoom would start before the content is ready.
        newPanel.animationBehavior = .none
        newPanel.contentView = makeContentView()

        self.panel = newPanel

        return newPanel
    }

    private func makeContentView() -> NSView {
        let hosting = NSHostingView(rootView: MainDashboardView().environment(monitor).environment(anchor))
        // The card reports its height through PanelAnchor. AppKit's additional min/max/ideal
        // size probes re-layout the entire dashboard on every animation frame for no benefit.
        hosting.sizingOptions = []

        // A plain view to fade; SwiftUI manages the hosting view's own layer. Starts invisible.
        let container = FadingContainer(frame: hosting.frame)
        container.wantsLayer = true
        container.alphaValue = 0
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        return container
    }

    /// Centres the card under the menu bar icon, clamped to the screen, and reports how far
    /// the beak must slide to stay aimed at the icon.
    ///
    /// The window takes the full height the screen allows and never resizes while open. The card
    /// grows and shrinks inside it, drawn in the same frames as its content; resizing the window
    /// to follow the card ran on its own clock and made the popover flicker.
    private func positionUnderStatusItem(_ panel: NSPanel) {
        if let screen = statusItem?.button?.window?.screen ?? NSScreen.main {
            anchor.maxCardHeight = screen.visibleFrame.height - AppTheme.Panel.topGutter - AppTheme.Panel.screenEdgeMargin
            panel.setContentSize(NSSize(width: AppTheme.Panel.windowWidth,
                                        height: anchor.maxCardHeight + AppTheme.Panel.topGutter + AppTheme.Panel.shadowMargin))
        }
        guard let iconFrame = statusItem?.button?.window?.frame,
              let screen = statusItem?.button?.window?.screen ?? NSScreen.main else {
            panel.center()
            anchor.beakOffsetX = 0
            return
        }

        let size = panel.frame.size
        let origin = PanelPlacement.origin(
            iconFrame: iconFrame,
            panelSize: size,
            visibleScreenFrame: screen.visibleFrame,
            edgeMargin: AppTheme.Panel.screenEdgeMargin
        )
        panel.setFrameOrigin(origin)

        anchor.beakOffsetX = PanelPlacement.beakOffset(
            iconFrame: iconFrame,
            panelOriginX: origin.x,
            panelWidth: size.width,
            maxOffset: AppTheme.Panel.maxBeakOffset
        )
    }
}
