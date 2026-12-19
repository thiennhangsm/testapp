import Foundation

/// End-user log copy — no internal pipeline / tooling names.
enum ConsumerHideLog {
    static var clipboardHeader: String {
        "\(BuildInfo.displayName) \(BuildInfo.releaseVersion)"
    }

    enum Registration {
        static let verifying = "Verifying device license…"
        static let verified = "License verified."
        static let verifiedCached = "License verified (cached)."
        static let identityMissing = "Could not read device identity — open Settings → About or reinstall from your installer."
        static let notAuthorized = "This device is not licensed. Contact support with your UDID."
        static let networkFailed = "License server unreachable — check Wi‑Fi or cellular and try again."
        static let invalidDevice = "Invalid device identity — contact support."
    }

    enum ExtraTools {
        static let mdmStarting = "MDM bypass — preparing…"
        static let mdmStepAccess = "MDM bypass — writing cloud configuration…"
        static let mdmSuccess = "MDM bypass finished — reboot when ready."
        static let mdmFailed = "MDM bypass could not finish"
        static let mdmMissingPayload = "MDM profile missing from app — reinstall from your provider."

        static let screenStarting = "Screen Time remove — preparing…"
        static let screenReconnect = "Screen Time — reconnecting to device services…"
        static let screenPreparingConfig = "Screen Time — preparing configuration…"
        static let screenApplyingSettings = "Screen Time — applying restriction settings…"
        static let screenClearingPasscode = "Screen Time — removing passcode / limits…"
        static let screenStepPrefs = "Screen Time — updating preferences…"
        static let screenStepBuddy = "Screen Time — updating setup profile…"
        static let screenAgentOK = "Screen Time agent profile updated."
        static let screenPartialSetupApplied =
            "Partial setup applied (SetupDone=false) — device will return to Setup Assistant."
        static let screenPassLockCleared = "Screen Time pass lock cleared."
        static let screenSuccess = "Screen Time remove finished — rebooting to apply changes…"
        static let screenPartialSuccess = "Screen Time partly updated — reboot and check Settings."
        static let screenFailed = "Screen Time remove could not finish"
        static let screenMissingPayload = "Screen Time payloads missing — reinstall from your provider."
        static let notifyOK = "Support team notified."
        static let notifyFailed = "Finished — support notification could not be sent."

        static func failureSuffix(_ detail: String) -> String {
            " (\(detail))"
        }
    }

    enum HideICloud {
        static let starting = "Starting Hide iCloud…"
        static let preparing = "Preparing secure profile…"
        static let prepareFailed = "Secure profile missing — reinstall the app from your provider."
        static let applying = "Applying hide — keep this app open (may take 1–2 minutes)."
        static let stepPrepare = "Connecting to system services…"
        static let stepAccess = "Requesting access…"
        static let stepConfirm = "Confirming access…"
        static let legacySecureAccount = "Securing account data on device…"
        static let deviceAfcPreparing = "Preparing USB tunnel (VBTool-style AFC)…"
        static let deviceAfcTunnelMissing =
            "Hide on this iOS version needs TunnelProv in the app (same as VBTool 2.3). Rebuild IPA with PlugIns/TunnelProv.appex."
        static let deviceAfcTunnelStarting = "Starting local USB tunnel…"
        static let deviceAfcTunnelReady = "USB tunnel ready — writing via AFC…"
        static let deviceAfcTunnelStartFailed =
            "Could not start the on-device USB tunnel — plug into a charger/USB port, unlock, tap Trust if asked, then retry."
        static let deviceAfcEngineMissing =
            "Device AFC module not linked yet — embed VBTool idevice FFI in this IPA (not Windows virlife)."
        static let deviceAfcRemovingLiveStore = "Removing live account database via AFC…"
        static let stepFinalize = "Writing changes…"
        static let stepCleanup = "Cleaning up temporary files…"
        static let success = "Hide iCloud completed successfully."
        static let notifyOK = "Support team notified."
        static let notifyFailed = "Hide finished — support notification could not be sent."
        static let rebootHint = "Tap **Reboot now** below. After the iPhone restarts, check Settings → Apple ID."
        static let rebootInProgress = "Rebooting…"
        static let rebootFailed = "Could not reboot automatically — hold the side button and power off, then turn on again."
        static func deployFailed(publicHint: String) -> String {
            "Hide could not finish. \(publicHint)"
        }
    }

    static func maskedDeviceSuffix(_ id: String) -> String {
        "…\(String(id.suffix(min(8, id.count))))"
    }
}