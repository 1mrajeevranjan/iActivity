import AppKit
import Observation
import OSLog
#if DIRECT_DOWNLOAD
import Sparkle
#endif

@MainActor
@Observable
final class AppUpdates: NSObject {
    static let shared = AppUpdates()
    private static let log = Logger(subsystem: "com.rajeevranjan.iActivity", category: "Updates")
    private(set) var isAvailable = false
    private(set) var canCheckForUpdates = false
    private(set) var automaticUpdatesEnabled = false
    private(set) var lastError: String?
    private(set) var releaseNotes = AppReleaseNotes.load()

    static func hasVisibleInterface(_ windows: [NSWindow]) -> Bool {
        windows.contains { $0.isVisible && ($0 is NSPanel || $0.styleMask.contains(.titled)) }
    }

    #if DIRECT_DOWNLOAD
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var installation: Task<Void, Never>?
    #endif

    func start() {
        #if DIRECT_DOWNLOAD
        guard controller == nil, !AppSetup.isSandboxed else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        do {
            try controller.updater.start()
            isAvailable = true
            observations = [
                controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.refreshSettings() }
                },
                controller.updater.observe(\.automaticallyChecksForUpdates, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.refreshSettings() }
                },
                controller.updater.observe(\.automaticallyDownloadsUpdates, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.refreshSettings() }
                },
            ]
            if controller.updater.automaticallyChecksForUpdates {
                controller.updater.checkForUpdatesInBackground()
            }
        } catch {
            lastError = "Updates are unavailable. Please try again later."
            Self.log.error("Could not start updater: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    func checkForUpdates() {
        #if DIRECT_DOWNLOAD
        guard canCheckForUpdates else { return }
        lastError = nil
        controller?.checkForUpdates(nil)
        #endif
    }

    func setAutomaticUpdates(_ enabled: Bool) {
        #if DIRECT_DOWNLOAD
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = enabled
        updater.automaticallyDownloadsUpdates = enabled
        #endif
    }

    #if DIRECT_DOWNLOAD
    private func refreshSettings() {
        guard let updater = controller?.updater else { return }
        canCheckForUpdates = updater.canCheckForUpdates
        automaticUpdatesEnabled = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }
    #endif
}

#if DIRECT_DOWNLOAD
extension AppUpdates: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let item = appcast.items.first(where: { $0.versionString == build && $0.displayVersionString == version }),
              let notes = AppReleaseNotes.websiteNotes(version: version, build: build, html: item.itemDescription ?? "") else { return }
        AppReleaseNotes.cache(notes)
        releaseNotes = notes
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        cachePendingNotes(item)
    }

    private func cachePendingNotes(_ item: SUAppcastItem) {
        if let notes = AppReleaseNotes.websiteNotes(version: item.displayVersionString, build: item.versionString,
                                                   html: item.itemDescription ?? "") {
            AppReleaseNotes.cache(notes)
        }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        installation?.cancel()
        installation = nil
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        cachePendingNotes(item)
        installation?.cancel()
        // ponytail: poll idle windows every 30 seconds only while an update is ready.
        // Sparkle owns verification, replacement and relaunch.
        installation = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(5))
                while let self {
                    if self.automaticUpdatesEnabled && !Self.hasVisibleInterface(NSApp.windows) {
                        install()
                        return
                    }
                    try await Task.sleep(for: .seconds(30))
                }
            } catch is CancellationError {
                // Sparkle aborted the update or a newer update replaced this one.
            } catch {
                Self.log.error("Could not schedule update: \(error.localizedDescription, privacy: .public)")
            }
        }
        return true
    }
}
#endif
