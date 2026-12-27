#if APP_UPDATES
import AppKit
import Sparkle

/// Kept for the life of the app. Sparkle owns the check, consent, signature
/// validation, download, installation and restart UI.
@MainActor
final class AppUpdates {
    private let controller: SPUStandardUpdaterController

    init(startingUpdater: Bool = true) {
        controller = SPUStandardUpdaterController(startingUpdater: startingUpdater, updaterDelegate: nil, userDriverDelegate: nil)
    }

    func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = controller
        return item
    }

    /// Run from the packaged executable without touching normal application data.
    static func verifyPackaging() {
        let updates = AppUpdates(startingUpdater: false)
        let item = updates.menuItem()
        let info = Bundle.main.infoDictionary ?? [:]
        guard item.target != nil, item.action == #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
              let feed = info["SUFeedURL"] as? String, URL(string: feed)?.scheme == "https",
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SURequireFeedBundleIdentifier"] as? Bool == true,
              info["SUAllowsAutomaticUpdates"] as? Bool == false else {
            print("Invalid updater configuration"); exit(1)
        }
        print("Packaged Sparkle updater and menu verified"); exit(0)
    }
}
#endif
