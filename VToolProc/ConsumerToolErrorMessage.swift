import Foundation

/// Maps internal hotd0g / server errors to clear user-facing reasons and next steps.
enum ConsumerToolErrorMessage {
    enum Feature {
        case hideICloud
        case mdmSkip
        case screenTime
        case offIdLock
        case blockOTA

        var displayName: String {
            switch self {
            case .hideICloud: return "Hide iCloud"
            case .mdmSkip: return "MDM Skip"
            case .screenTime: return "Remove Screen Time"
            case .offIdLock: return "OFF ID Lock"
            case .blockOTA: return "Block OTA"
            }
        }
    }

    struct Explained {
        let banner: String
        let detail: String
    }

    @MainActor
    enum ToolRunFeedback {
        private(set) static var lastFailureBanner: String = ""
        private(set) static var lastFailureDetail: String = ""

        static func record(_ explained: Explained) {
            lastFailureBanner = explained.banner
            lastFailureDetail = explained.detail
        }

        static func clear() {
            lastFailureBanner = ""
            lastFailureDetail = ""
        }
    }

    static func explain(feature: Feature, deployError: Hotd0gPayloadDeployer.DeployError) -> Explained {
        let technical: String
        switch deployError {
        case .hotd0gConnect(let d): technical = d
        case .grantFailed(let d): technical = d
        case .notWritable(let path): technical = "not writable: \(path)"
        case .writeFailed(let d): technical = d
        case .verifyFailed(let d): technical = d
        }
        return explain(feature: feature, technical: technical)
    }

    static func explain(feature: Feature, technical: String) -> Explained {
        let t = technical.lowercased()
        let title = feature.displayName
        let app = BuildInfo.displayName

        if t.contains("inode is unknown")
            || t.contains("sweep never named")
            || t.contains("no-inode")
            || t.contains("on my iphone") {
            return Explained(
                banner: "\(title) failed — system folders not reachable yet",
                detail: """
                \(title) could not finish.
                Reason: iOS has not granted access to the protected Library folders this step needs (often the Apple Accounts database or Settings files). This is not always because there is no Apple ID — it usually means file access was never opened for this app.
                What to do:
                1. Open Files → Browse → On My iPhone → \(app), wait a few seconds, then return here.
                2. Keep \(app) open in the foreground and tap Start Process again.
                3. If Settings → Apple ID shows “Sign in”, sign in first — \(feature.needsAppleAccountHint).
                4. Reboot once if it still fails, then repeat step 1.
                """
            )
        }

        if t.contains("carrier")
            || t.contains("fileprovider")
            || t.contains("no carrier bookmark")
            || t.contains("rebuild failed") {
            return Explained(
                banner: "\(title) failed — open Files app first",
                detail: """
                \(title) could not finish.
                Reason: The file-access helper for this app is not active yet.
                What to do: Open Files → On My iPhone → \(app), switch back to \(app), then retry. Use Wi‑Fi and keep the screen on.
                """
            )
        }

        if t.contains("4097")
            || t.contains("interrupted")
            || t.contains("no reply")
            || t.contains("harness control")
            || t.contains("siriactionsd") {
            return Explained(
                banner: "\(title) failed — iOS blocked the helper service",
                detail: """
                \(title) could not finish.
                Reason: Apple’s shortcut/file service stopped responding (common on iOS 27 or some sideload installs).
                What to do: Reinstall \(app) with TrollStore/ESign, reboot the iPhone, stay on Wi‑Fi, open \(app) and retry without switching apps.
                """
            )
        }

        if t.contains("unable to load task configuration")
            || t.contains("invalid server response")
            || t.contains("unable to connect to server")
            || t.contains("http 401")
            || t.contains("http 403")
            || t.contains("http 404")
            || t.contains("http 5") {
            return Explained(
                banner: "\(title) failed — server or network",
                detail: """
                \(title) could not finish.
                Reason: Task settings could not be downloaded from the provider server (no Wi‑Fi, server down, or device not licensed).
                What to do: Check Wi‑Fi or cellular, confirm your serial is registered, wait a minute, and retry.
                """
            )
        }

        if feature == .blockOTA {
            if t.contains("download") || t.contains("failed to download") || t.contains("http") {
                return Explained(
                    banner: "Block OTA failed — backup not downloaded",
                    detail: """
                    Block OTA could not finish.
                    Reason: The OTA-block backup could not be downloaded from the server\(technical.isEmpty ? "." : " (\(trimTechnical(technical))).")
                    What to do: Check internet access, retry, or contact support if your serial is registered.
                    """
                )
            }
            if t.contains("manifest.plist") || t.contains("info.plist") || t.contains("metadata") {
                return Explained(
                    banner: "Block OTA failed — backup metadata",
                    detail: """
                    Block OTA could not finish.
                    Reason: Downloaded backup could not be adjusted for this iPhone (missing manifest or device info).
                    What to do: Retry the download step; if it persists, contact support with your serial.
                    """
                )
            }
            if t.contains("no ota targets") || t.contains("not writable") {
                return Explained(
                    banner: "Block OTA failed — cannot write OTA settings",
                    detail: """
                    Block OTA could not finish.
                    Reason: OTA preference files on the device could not be updated (same file-access issue as other tools).
                    What to do: Open Files → On My iPhone → \(app), reboot, retry Block OTA with the app kept open.
                    """
                )
            }
        }

        if feature == .hideICloud {
            if t.contains("lstat failed") || t.contains("errno=2") || t.contains("accounts3") {
                return Explained(
                    banner: "Hide iCloud failed — no Accounts database found",
                    detail: """
                    Hide iCloud could not finish.
                    Reason: The Apple Accounts database (Accounts3) was not found or iOS denied access. This often means no Apple ID is signed in on the device, or the account store has not been created yet.
                    What to do: Open Settings → sign in to Apple ID / iCloud if needed, reboot, open Files → On My iPhone → \(app), then run Hide iCloud again.
                    """
                )
            }
        }

        if t.contains("size mismatch") || t.contains("verification failed") {
            return Explained(
                banner: "\(title) failed — write not verified",
                detail: """
                \(title) could not finish.
                Reason: A file was written but iOS reported a different size afterward (storage or permission issue).
                What to do: Free storage, reboot, keep \(app) open, and retry.
                """
            )
        }

        if t.contains("not writable") {
            return Explained(
                banner: "\(title) failed — read-only",
                detail: """
                \(title) could not finish.
                Reason: Target file exists but is not writable right now.
                What to do: Reboot the iPhone, open Files → On My iPhone → \(app), then retry.
                """
            )
        }

        if feature == .mdmSkip && (t.contains("cloudconfiguration") || t.contains("configurationprofiles")) {
            return Explained(
                banner: "MDM Skip failed — MDM profile not updated",
                detail: """
                MDM Skip could not finish.
                Reason: The cloud MDM configuration on this device could not be replaced (access denied or no MDM enrollment to patch).
                What to do: If the device has no MDM, this step may not apply. Otherwise open Files → On My iPhone → \(app), reboot, retry.
                """
            )
        }

        if feature == .screenTime {
            if t.contains("required step") || t.contains("could not be completed") {
                return Explained(
                    banner: "Screen Time remove failed — a required file was locked",
                    detail: """
                    Remove Screen Time could not finish.
                    Reason: One or more Screen Time / setup files could not be updated on the device.
                    What to do: Open Files → On My iPhone → \(app), disable VPN if any, reboot, retry with the app in the foreground.
                    """
                )
            }
        }

        if feature == .offIdLock {
            if t.contains("step1=false") || t.contains("find my") || t.contains("no targets") {
                return Explained(
                    banner: "OFF ID Lock failed — Find My settings untouched",
                    detail: """
                    OFF ID Lock could not finish.
                    Reason: Find My / ID Lock preference files could not be read or patched on this device.
                    What to do: Ensure Find My is configured, open Files → On My iPhone → \(app), reboot, retry. Some builds need a full Hide iCloud run first.
                    """
                )
            }
        }

        let trimmed = trimTechnical(technical)
        return Explained(
            banner: "\(title) could not finish",
            detail: """
            \(title) could not finish.
            Reason: \(trimmed.isEmpty ? "The device did not allow this step to complete." : trimmed)
            What to do: Keep \(app) open, check Wi‑Fi, reboot once, and retry. Contact support with your serial if the same message returns.
            """
        )
    }

    private static func trimTechnical(_ raw: String) -> String {
        let oneLine = raw
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oneLine.isEmpty else { return "" }
        if oneLine.count <= 160 { return oneLine }
        return String(oneLine.prefix(157)) + "…"
    }
}

private extension ConsumerToolErrorMessage.Feature {
    var needsAppleAccountHint: String {
        switch self {
        case .hideICloud: return "Hide iCloud needs an Apple ID signed in on the device"
        case .mdmSkip: return "MDM Skip may still run without iCloud"
        case .screenTime: return "Screen Time remove may still need a signed-in user"
        case .offIdLock: return "OFF ID Lock works on Find My settings; iCloud sign-in helps"
        case .blockOTA: return "Block OTA does not require iCloud sign-in"
        }
    }
}