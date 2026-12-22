import Sparkle
import SwiftUI

/// Offers new versions from the feed named in the Info.plist. A new version never shows up by itself, because it could
/// land on a frozen screen or in a recording: the menu bar tells that there is one, and the rest waits for a click.
@Observable
final class Updater: NSObject {
    /// The version that waits to be installed.
    private(set) var newVersion: String?
    private(set) var canCheck = false
    var checksAutomatically: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = checksAutomatically }
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// Nil for a copy built without the public key that tells a real update from any other, like every debug build.
    init?(bundle: Bundle = .main) {
        guard let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else { return nil }
        checksAutomatically = false
        super.init()
    }

    func start() {
        guard controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
        observation = controller.updater.observe(\.canCheckForUpdates, options: .initial) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.follow() }
        }
    }

    private func follow() {
        guard let updater = controller?.updater else { return }
        canCheck = updater.canCheckForUpdates
        // On its second launch the app asks whether to look for updates by itself, and this is the answer.
        if checksAutomatically != updater.automaticallyChecksForUpdates { checksAutomatically = updater.automaticallyChecksForUpdates }
    }

    var title: LocalizedStringKey { newVersion.map { "Update to \($0)…" } ?? "Check for Updates…" }

    /// Looks for a new version, or shows the one that was found.
    func check() { controller?.checkForUpdates(nil) }
}

extension Updater: SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_: SUAppcastItem, andInImmediateFocus _: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ isShown: Bool, forUpdate update: SUAppcastItem, state _: SPUUserUpdateState) {
        if !isShown { newVersion = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() { newVersion = nil }
}
