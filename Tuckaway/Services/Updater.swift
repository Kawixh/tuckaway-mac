import AppKit
import Observation
import Sparkle

/// Checks GitHub for a new release once a day and restarts into it. Where and how often is set in Info.plist.
@MainActor @Observable
final class Updater: NSObject, SPUUpdaterDelegate {
    /// The version downloaded and waiting for a restart.
    private(set) var readyVersion: String?

    @ObservationIgnored private var restart: () -> Void = {}
    @ObservationIgnored private var controller: SPUStandardUpdaterController!

    var sparkle: SPUUpdater { controller.updater }

    override init() {
        super.init()
        #if DEBUG
        let starts = false // or a debug build would replace itself with the latest release
        #else
        let starts = true
        #endif
        controller = SPUStandardUpdaterController(startingUpdater: starts, updaterDelegate: self, userDriverDelegate: nil)
    }

    func restartNow() {
        Trace.call()
        restart()
    }

    /// Sparkle waits for the app to quit, but a menu bar app rarely does, so restart as soon as Settings isn't open.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool {
        Trace.call(item.displayVersionString)
        readyVersion = item.displayVersionString
        restart = immediateInstallationBlock
        Task {
            while NSApp.settingsWindow.map({ $0.isVisible || $0.isMiniaturized }) == true {
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(5))
            }
            restartNow()
        }
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        guard (error as NSError).code != Int(SUError.noUpdateError.rawValue) else { return }
        Trace.error("Update failed", error)
    }
}

extension NSApplication {
    var settingsWindow: NSWindow? {
        windows.first { $0.identifier?.rawValue.hasPrefix(SettingsView.windowID) == true }
    }
}
