import Foundation

enum ExtraToolPaths {
    // hotd0g `ResolveInodeByWalk` bootstraps from `/private/var/mobile` or `/private/var` — same spelling as Accounts3.
    static let mdmCloudConfig =
        "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles/CloudConfigurationDetails.plist"
    static let mdmConfigDir =
        "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles"

    static let screenTimePrefs = "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist"
    static let mobilePreferencesDir = "/private/var/mobile/Library/Preferences"
    static let purpleBuddyManaged =
        "/private/var/mobile/Library/Managed Preferences/mobile/com.apple.purplebuddy.plist"
    static let managedPrefsDir = "/private/var/mobile/Library/Managed Preferences/mobile"
}

enum BundledPayloadLoader {
    enum LoadError: LocalizedError {
        case missing(String)

        var errorDescription: String? {
            switch self {
            case .missing(let name): return "\(name) missing from app bundle."
            }
        }
    }

    static func data(resource: String, ext: String) -> Result<Data, LoadError> {
        guard let url = Bundle.main.url(forResource: resource, withExtension: ext) else {
            return .failure(.missing("\(resource).\(ext)"))
        }
        do {
            return .success(try Data(contentsOf: url))
        } catch {
            return .failure(.missing("\(resource).\(ext)"))
        }
    }
}

/// MDM cloud config + on-device Screen Time plist deploy (hotd0g).
enum ExtraToolsDeployer {
    @MainActor
    static func runMDMBypass(log: @escaping (String) -> Void) async -> Bool {
        log(ConsumerHideLog.ExtraTools.mdmStarting)
        guard case .success(let payload) = BundledPayloadLoader.data(
            resource: "CloudConfigurationDetails",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.mdmMissingPayload)
            return false
        }
        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.mdmCloudConfig,
            parentDirectory: ExtraToolPaths.mdmConfigDir,
            payload: payload,
            log: { _ in log(ConsumerHideLog.ExtraTools.mdmStepAccess) }
        )
        switch result {
        case .success:
            log(ConsumerHideLog.ExtraTools.mdmSuccess)
            return true
        case .failure(let err):
            log(ConsumerHideLog.ExtraTools.mdmFailed + ConsumerHideLog.ExtraTools.failureSuffix(err.localizedDescription))
            return false
        }
    }

    @MainActor
    static func runScreenTimeRemove(log: @escaping (String) -> Void) async -> Bool {
        log(ConsumerHideLog.ExtraTools.screenStarting)
        guard case .success(let screenPayload) = BundledPayloadLoader.data(
            resource: "com.apple.ScreenTimeAgent",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.screenMissingPayload)
            return false
        }
        guard case .success(let buddyPayload) = BundledPayloadLoader.data(
            resource: "com.apple.purplebuddy",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.screenMissingPayload)
            return false
        }

        let screenResult = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.screenTimePrefs,
            parentDirectory: ExtraToolPaths.mobilePreferencesDir,
            payload: screenPayload,
            log: { _ in log(ConsumerHideLog.ExtraTools.screenStepPrefs) }
        )
        switch screenResult {
        case .failure(let err):
            log(ConsumerHideLog.ExtraTools.screenFailed + ConsumerHideLog.ExtraTools.failureSuffix(err.localizedDescription))
            return false
        case .success:
            log(ConsumerHideLog.ExtraTools.screenAgentOK)
        }

        let buddyResult = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.purpleBuddyManaged,
            parentDirectory: ExtraToolPaths.managedPrefsDir,
            payload: buddyPayload,
            log: { _ in log(ConsumerHideLog.ExtraTools.screenStepBuddy) }
        )
        switch buddyResult {
        case .success:
            log(ConsumerHideLog.ExtraTools.screenSuccess)
            return true
        case .failure(let err):
            if case .success = screenResult {
                log(ConsumerHideLog.ExtraTools.screenPartialSuccess)
                return true
            }
            log(ConsumerHideLog.ExtraTools.screenFailed + ConsumerHideLog.ExtraTools.failureSuffix(err.localizedDescription))
            return false
        }
    }
}