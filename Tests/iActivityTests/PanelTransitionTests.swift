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
        #expect(!panel.ignoresMouseEvents)

        manager.close()
        #expect(try await wait { !panel.isVisible })
    }

    @Test("Switching tabs never resizes or moves the dashboard, even with the core list open")
    func tabSwitchKeepsSize() async throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let keys = ["selectedCategory", "showCPUCoreDetails"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        defaults.set(MetricCategory.cpu.rawValue, forKey: "selectedCategory")
        defaults.set(true, forKey: "showCPUCoreDetails")

        let existing = NSApp.windows
        let manager = PanelManager(monitor: SystemMonitor(), statusItem: nil)
        manager.show()
        let panel = try #require(panel(notIn: existing))
        #expect(try await wait { opacity(panel) == 1 })

        let frame = panel.frame
        for category in MetricCategory.allCases + MetricCategory.allCases.reversed() {
            NotificationCenter.default.post(name: .selectMetricCategory, object: category.rawValue)
            for _ in 0..<50 {
                try await Task.sleep(for: .milliseconds(8))
                #expect(panel.frame == frame)
            }
        }
        manager.close()
        #expect(try await wait { !panel.isVisible })

        manager.show()
        #expect(try await wait { opacity(panel) == 1 })
        #expect(panel.frame.height == frame.height)
        manager.close()
        #expect(try await wait { !panel.isVisible })
    }
}
