import AppKit
import SwiftUI
import Testing
@testable import iActivity

@MainActor
struct UpdateTests {
    @Test("Automatic relaunch waits for dashboard and settings, but not a status item window")
    func relaunchWaitsForVisibleInterface() {
        _ = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 300, height: 200)
        let dashboard = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        let settings = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        let status = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        let windows: [NSWindow] = [dashboard, settings, status]
        windows.forEach { $0.isReleasedWhenClosed = false }
        defer { windows.forEach { $0.close() } }
        #expect(!AppUpdates.hasVisibleInterface(windows))
        status.orderFront(nil)
        #expect(!AppUpdates.hasVisibleInterface(windows))
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        if let statusWindow = item.button?.window {
            #expect(!AppUpdates.hasVisibleInterface([statusWindow]))
        }
        dashboard.orderFront(nil)
        #expect(AppUpdates.hasVisibleInterface(windows))
        dashboard.orderOut(nil)
        settings.orderFront(nil)
        #expect(AppUpdates.hasVisibleInterface(windows))
        settings.orderOut(nil)
        #expect(!AppUpdates.hasVisibleInterface(windows))
    }

    @Test("Bundled release notes persist dismissal per build and fit a screen-limited dashboard")
    func releaseNotes() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        func bundle(build: String, text: String?) throws -> Bundle {
            let url = directory.appendingPathComponent(UUID().uuidString + ".bundle")
            let resources = url.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "iActivity.tests.\(UUID().uuidString)",
                        "CFBundleShortVersionString": "1.3.0", "CFBundleVersion": build]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: url.appendingPathComponent("Contents/Info.plist"))
            if let text { try text.write(to: resources.appendingPathComponent("ReleaseNotes.md"), atomically: true, encoding: .utf8) }
            return try #require(Bundle(url: url))
        }

        #expect(AppReleaseNotes.load(from: try bundle(build: "4", text: nil)) == nil)
        #expect(AppReleaseNotes.load(from: try bundle(build: "4", text: " \n")) == nil)
        let first = try #require(AppReleaseNotes.load(from: try bundle(build: "4", text: "  First release\n")))
        #expect(first.text == "First release")
        let next = try #require(AppReleaseNotes.load(from: try bundle(build: "5", text:
            Array(repeating: "• Background updates and offline release notes.", count: 30).joined(separator: "\n"))))
        #expect(first.id != next.id)

        let domain = "iActivity.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let web = try #require(AppReleaseNotes.websiteNotes(version: "1.3.0", build: "4", html:
            "<h3>What's new in iActivity</h3><ul><li><b>CPU</b> — faster &amp; smoother</li><li>Fixed &lt;1% readings</li></ul>"))
        #expect(web.text == "• CPU — faster & smoother\n• Fixed <1% readings")
        AppReleaseNotes.cache(web, in: defaults)
        AppReleaseNotes.cache(next, in: defaults)
        #expect(AppReleaseNotes.load(from: try bundle(build: "4", text: "Bundle fallback"), defaults: defaults) == web)
        #expect(AppReleaseNotes.load(from: try bundle(build: "5", text: nil), defaults: defaults) == next)
        #expect(AppReleaseNotes.load(from: try bundle(build: "6", text: nil), defaults: defaults) == nil)
        defaults.set(first.id, forKey: "dismissedReleaseNotesBuild")
        #expect(UserDefaults(suiteName: domain)?.string(forKey: "dismissedReleaseNotesBuild") == first.id)
        let monitor = SystemMonitor()
        defer { monitor.stop() }

        for ceiling: CGFloat in [400, 900] {
            let anchor = PanelAnchor()
            anchor.maxCardHeight = ceiling
            let hosting = NSHostingView(rootView: MainDashboardView(releaseNotes: next)
                .environment(monitor).environment(anchor).defaultAppStorage(defaults))
            hosting.sizingOptions = []
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: AppTheme.Panel.windowWidth, height: ceiling + 22),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            anchor.onContentHeightChange = { height in
                window.setContentSize(CGSize(width: AppTheme.Panel.windowWidth, height: height + 22))
            }
            defer { window.contentView = nil; window.close() }
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
            #expect(hosting.bounds.height <= ceiling + 22.5)
            if ceiling == 900, let path = ProcessInfo.processInfo.environment["IACTIVITY_UPDATE_SNAPSHOT"] {
                let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            if ceiling == 900 {
                let withNotes = hosting.bounds.height
                defaults.set(next.id, forKey: "dismissedReleaseNotesBuild")
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
                hosting.layoutSubtreeIfNeeded()
                #expect(hosting.bounds.height < withNotes)
            }
        }
        defaults.set(next.id, forKey: "dismissedReleaseNotesBuild")
        #expect(UserDefaults(suiteName: domain)?.string(forKey: "dismissedReleaseNotesBuild") == next.id)
    }
}
