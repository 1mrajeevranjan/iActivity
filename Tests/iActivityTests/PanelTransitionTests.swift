import AppKit
import Testing
@testable import iActivity

@MainActor
@Suite(.serialized)
struct PanelTransitionTests {
    private func panel(notIn existing: [NSWindow]) -> NSPanel? {
        NSApp.windows.lazy.compactMap { $0 as? NSPanel }.first { window in !existing.contains { $0 === window } }
    }

    private func opacity(_ panel: NSPanel) -> Float {
        guard let view = panel.contentView else { return 0 }
        guard let layer = view.layer, layer.animation(forKey: "fade") != nil else { return Float(view.alphaValue) }
        return layer.presentation()?.opacity ?? Float(view.alphaValue)
    }

    private func wait(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test("The dashboard fades in at its final size, fades out, then frees its views")
    func fades() async throws {
        _ = NSApplication.shared
        let existing = NSApp.windows
        let manager = PanelManager(monitor: SystemMonitor(), statusItem: nil)

        manager.show()
        let panel = try #require(panel(notIn: existing))
        #expect(opacity(panel) == 0)
        var heights: Set<CGFloat> = []
        #expect(try await wait {
            if opacity(panel) > 0 { heights.insert(panel.frame.height) }
            return opacity(panel) == 1
        })
        #expect(heights.count == 1)

        manager.close()
        #expect(!manager.isOpen)
        #expect(panel.isVisible)
        #expect(try await wait { !panel.isVisible })
        #expect(panel.contentView == nil)
    }

    @Test("Reopening during the fade-out keeps the dashboard open")
    func reopenWhileClosing() async throws {
        _ = NSApplication.shared
        let existing = NSApp.windows
        let manager = PanelManager(monitor: SystemMonitor(), statusItem: nil)
        manager.show()
        let panel = try #require(panel(notIn: existing))
        #expect(try await wait { opacity(panel) == 1 })

        manager.toggle()
        try await Task.sleep(for: .milliseconds(60))
        manager.toggle()
        #expect(try await wait { opacity(panel) == 1 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(manager.isOpen && panel.isVisible && panel.contentView != nil)
        #expect(panel.contentView?.hitTest(NSPoint(x: 190, y: panel.frame.height - 40)) != nil)

        manager.close()
        #expect(try await wait { !panel.isVisible })
    }

    /// Distance from the window's top to the card's bottom edge, as composited on screen. Asking
    /// the view to draw itself skips animations and always shows the final height.
    private func cardBottom(_ panel: NSPanel) throws -> CGFloat {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        // Hidden from Swift since macOS 15, but needs no permission for the app's own windows.
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        let symbol = try #require(dlsym(defaultHandle, "CGWindowListCreateImage"))
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // A thin strip through a footer button. The shadow is far fainter than the card.
        let top = try #require(NSScreen.screens.first).frame.height - panel.frame.maxY
        let strip = CGRect(x: panel.frame.minX + 100, y: top, width: 2, height: panel.frame.height)
        let image = try #require(capture(strip, CGWindowListOption.optionIncludingWindow.rawValue,
                                         UInt32(panel.windowNumber), CGWindowImageOption.boundsIgnoreFraming.rawValue))
        let bitmap = NSBitmapImageRep(cgImage: image.takeRetainedValue())
        let y = (0..<bitmap.pixelsHigh).last { (bitmap.colorAt(x: 0, y: $0)?.alphaComponent ?? 0) > 0.6 }
        return CGFloat(try #require(y)) * strip.height / CGFloat(bitmap.pixelsHigh)
    }

    @Test("Each tab's card fits its content and glides there while the window stays put")
    func tabSwitchFitsContent() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let keys = ["selectedCategory", "showCPUCoreDetails"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        defaults.set(MetricCategory.cpu.rawValue, forKey: "selectedCategory")
        defaults.set(true, forKey: "showCPUCoreDetails")

        let existing = NSApp.windows
        let monitor = SystemMonitor()
        monitor.cpu.coreUsages = Array(repeating: 0.25, count: ProcessInfo.processInfo.processorCount)
        let manager = PanelManager(monitor: monitor, statusItem: nil)
        manager.show()
        let panel = try #require(panel(notIn: existing))
        #expect(try await wait { opacity(panel) == 1 })

        let frame = panel.frame
        var settled: [MetricCategory: CGFloat] = [.cpu: try cardBottom(panel)]
        var previous = try cardBottom(panel)
        var moves = 0, glides = 0
        for category in MetricCategory.allCases.dropFirst() + MetricCategory.allCases.reversed() {
            NotificationCenter.default.post(name: .selectMetricCategory, object: category.rawValue)
            var path = [previous]
            let start = ContinuousClock.now
            while ContinuousClock.now - start < .milliseconds(700) {
                try await Task.sleep(for: .milliseconds(4))
                path.append(try cardBottom(panel))
                #expect(panel.frame == frame)
            }
            // One direction only: a step back is the flicker.
            let steps = zip(path, path.dropFirst()).map { $1 - $0 }
            #expect(steps.allSatisfy { $0 >= -0.5 } || steps.allSatisfy { $0 <= 0.5 }, "\(category): \(path)")
            let end = try #require(path.last)
            if abs(end - previous) > 20 {
                moves += 1
                if path.contains(where: { abs($0 - previous) > 3 && abs($0 - end) > 3 }) { glides += 1 }
            }
            previous = end
            if let known = settled[category] { #expect(abs(known - previous) <= 1) }
            settled[category] = previous
        }
        // In steps, not one jump. Other suites share the main thread and can stall a few samplings.
        #expect(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || glides * 2 > moves)
        #expect(Set(settled.values).count >= 4)
        #expect(try #require(settled[.gpu]) < #require(settled[.network]) - 50)

        // Clicks on the clear area under a short card belong to whatever is behind it.
        NotificationCenter.default.post(name: .selectMetricCategory, object: MetricCategory.gpu.rawValue)
        try await Task.sleep(for: .milliseconds(600))
        let below = NSPoint(x: frame.midX, y: frame.maxY - (try cardBottom(panel)) - 40)
        #expect(NSWindow.windowNumber(at: below, belowWindowWithWindowNumber: 0) != panel.windowNumber)

        manager.close()
        #expect(try await wait { !panel.isVisible })
    }
}
