import Foundation

/// Product tiers: iOS 15–27.3 = hotd0g Hide iCloud; iOS 27.2+ = optional wireless restore (not used in consumer IPAs).
enum IOSVersionPolicy {
    /// Consumer Hide iCloud (hotd0g + Accounts3).
    static let hotd0gHideMinimum = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
    /// Above this major iOS, hotd0g may be patched — show “update app” instead of retry loops.
    static let hotd0gHideMaximumMajor = 27

    /// Gate for wireless Pair-with-host + loopback MB2 (production Hide).
    static let fullHideMinimum = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)

    static var current: OperatingSystemVersion {
        ProcessInfo.processInfo.operatingSystemVersion
    }

    static var versionLabel: String {
        let v = current
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static func isAtLeast(_ required: OperatingSystemVersion) -> Bool {
        let c = current
        if c.majorVersion != required.majorVersion {
            return c.majorVersion > required.majorVersion
        }
        if c.minorVersion != required.minorVersion {
            return c.minorVersion > required.minorVersion
        }
        return c.patchVersion >= required.patchVersion
    }

    /// On-device Hide iCloud / MDM / Screen Time (hotd0g) — all iPhone models on iOS 15 through 27.3 RC per [lostfnm/hotd0g](https://github.com/lostfnm/hotd0g).
    static var supportsHotd0gHide: Bool {
        isAtLeast(hotd0gHideMinimum) && current.majorVersion <= hotd0gHideMaximumMajor
    }

    enum HideICloudTrack: Equatable {
        /// iOS 15.0 – 26.x (including 18–26 CODECHUAN data & paths).
        case legacyCodechuan15To26
        /// iOS 27.0 – 27.3 (modern Accounts3 flow).
        case modern27To27_3
        case unsupported
    }

    /// Auto-detected Hide iCloud data pipeline based on device iOS version.
    static var hideICloudTrack: HideICloudTrack {
        let major = current.majorVersion
        if (15...26).contains(major) { return .legacyCodechuan15To26 }
        if major == 27 { return .modern27To27_3 }
        return .unsupported
    }

    /// iOS 27.3 beta 2+ dropped worse_query; consumer Hide uses hotd0g only (WQFiles 0.9.60+).
    static var usesHotd0gAsPrimaryEscape: Bool {
        if current.majorVersion > 27 { return false }
        if current.majorVersion < 27 { return supportsHotd0gHide }
        return true
    }

    /// FileProvider `fp:/` carrier bookmark — required on iOS 18+ and all iOS 27.x (27.2–27.3 included). Optional on 15–17.
    static var requiresFileProviderCarrier: Bool {
        current.majorVersion >= 18
    }

    /// Gestalt UDID is unreliable on iOS 27+; iPhone 12 / 18 on iOS 15–26 usually still expose UDID in-app.
    static var requiresManualUdidPaste: Bool {
        current.majorVersion >= 27
    }

    /// FileProvider carrier bookmark — required on iOS 18+ / 27.x; cheap no-op warm on older iOS too.
    static var shouldWarmFileProviderCarrier: Bool {
        current.majorVersion >= 15
    }

    /// Extra time after siriactionsd connect before fid inode walk (slow devices / 27.3 RC).
    static var hotd0gConnectSettleNanoseconds: UInt64 {
        if current.majorVersion >= 27, current.minorVersion >= 3 { return 750_000_000 }
        if current.majorVersion >= 27 { return 650_000_000 }
        if current.majorVersion >= 18 { return 350_000_000 }
        return 200_000_000
    }

    /// siriactionsd connect attempts (27.2 / 27.3 RC can be slow right after unlock).
    static var hotd0gConnectMaxAttempts: Int {
        current.majorVersion >= 27 ? 6 : (current.majorVersion >= 18 ? 5 : 4)
    }

    static var hotd0gDeployRetryCount: Int {
        current.majorVersion >= 27 ? 2 : 1
    }

    /// Supported Hide restore path (tested on 27.2 / 27.2.1 / 27.3+).
    static var supportsFullHide: Bool {
        isAtLeast(fullHideMinimum)
    }

    /// Spec alias (`MAC-FIX-27.2-HIDE-FLOW.md`).
    static var isFullRestoreSupported: Bool { supportsFullHide }

    /// Wireless **Settings → Pair with host** (same tier as full Hide).
    static var pairWithHostAvailable: Bool { supportsFullHide }

    /// Shown on legacy iOS — do not instruct Pair with host.
    static var pairWithHostUnavailableMessage: String {
        "Hide restore on this iOS version is install and VPN QA only. Production Hide requires iOS 27.2 or later. Use \(BuildInfo.windowsDesktopTool) on Windows to re-push USB pairing if needed — loopback may still fail on this OS."
    }

    /// Between hotd0g tier and 27.2 full Hide: USB re-push may load plist but loopback StartSession often fails.
    static var isLegacyBestEffortHide: Bool {
        BuildInfo.supportsOnDeviceHotd0gHide && current.majorVersion >= 26 && !supportsFullHide
    }

    /// Lockdown/minimuxer warm — Hide iCloud (hotd0g) only needs this on iOS 27.2+; customer 27.0–27.1 use serial/UDID without VPN.
    static var shouldWarmMinimuxerForRegistration: Bool {
        if BuildInfo.useAccounts3LibraryReplace {
            return supportsFullHide
        }
        return current.majorVersion >= 26
    }

    static var legacyBannerTitle: String {
        "Best-effort Hide on iOS \(versionLabel)"
    }

    static var legacyBannerBody: String {
        "VPN and pairing push work; loopback may reject PC certs (broken pipe). Production Hide: **iOS 27.2+**. Use this device for install and VPN QA."
    }

    /// Settings → Developer Mode → Wireless Debugging (not present on all builds; never on legacy tier).
    static var wirelessDebuggingHint: String {
        if supportsFullHide {
            return "Wireless Debugging is optional on iOS 27.2+ when VPN is on — use **Pair with host** if the toggle is missing."
        }
        return "Wireless Debugging usually does not appear below iOS 27.2 — use VPN + Windows USB pairing instead."
    }
}