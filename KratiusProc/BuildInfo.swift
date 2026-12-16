import Foundation

/// Shipped pipeline / IPA generation marker (must match `minimuxer_version()` suffix in Rust).
enum BuildInfo {
#if I3U_FLAVOR
    static let hideStatusBrand = "i3u"
    static let brandLogoAsset = "BrandLogoI3U"
    static let displayName = "i3U Tools Hidden"
    static let uiTagline = "HIDDEN"
    static let uiTaglineTracking: CGFloat = 5
    static let bonjourPairingName = "i3U Tools Hidden"
    static let windowsDesktopTool = "i3U Tools Hidden"
    static let clientBuildStamp = "2025-12-14-i3u-ios15-27-all-iphone-1.6.11"
#elseif IKEYPRO_FLAVOR
    static let hideStatusBrand = "ikeypro"
    static let brandLogoAsset = "BrandLogoIKeypro"
    static let displayName = "iKeypro Hidden"
    static let uiTagline = "HIDDEN"
    static let uiTaglineTracking: CGFloat = 5
    static let bonjourPairingName = "iKeypro Hidden"
    static let windowsDesktopTool = "iKeypro Hidden"
    static let clientBuildStamp = "2025-12-14-ikeypro-ios15-27-all-iphone-1.6.11"
#elseif IACTIVATOR_FLAVOR
    static let hideStatusBrand = "iactivator"
    static let brandLogoAsset = "BrandLogoIActivator"
    static let displayName = "i-Activator Hidden"
    static let uiTagline = "HIDDEN"
    static let uiTaglineTracking: CGFloat = 4
    static let bonjourPairingName = "i-Activator Hidden"
    static let windowsDesktopTool = "i-Activator Hidden"
    static let clientBuildStamp = "2025-12-14-iactivator-ios15-27-all-iphone-1.6.11"
#elseif EHIDDEN_FLAVOR
    static let hideStatusBrand = "ehidden"
    static let brandLogoAsset = "BrandLogoE"
    static let displayName = "E Hidden"
    static let uiTagline = "HIDDEN"
    static let uiTaglineTracking: CGFloat = 6
    static let bonjourPairingName = "E Hidden"
    static let windowsDesktopTool = "E Hidden"
    static let clientBuildStamp = "2025-12-14-ehidden-ios15-27-all-iphone-1.3.1"
#else
    static let hideStatusBrand = "kratius"
    static let brandLogoAsset = "BrandLogoKratius"
    static let displayName = "Kratius Hidden"
    static let uiTagline = "HIDDEN"
    static let uiTaglineTracking: CGFloat = 5
    static let bonjourPairingName = "Kratius Hidden"
    static let windowsDesktopTool = "Kratius Hidden"
    static let clientBuildStamp = "2025-12-14-kratius-ios15-27-all-iphone-1.6.11"
#endif

    /// File/trace crash UI — off for customer IPAs.
    static let showInternalDiagnostics = false

    /// On-screen log / copy log — off for Hide iCloud customer builds.
    static var showConsumerActivityLog: Bool { !useAccounts3LibraryReplace }

    static let releaseVersion = "1.0"
    /// hotd0g on-device Hide iCloud / MDM / Screen Time (see `Hotd0gShim` — iOS 15.0–27.3).
    static let minimumMajorOS = 15
    static let pipelineTag = "ios15-27-hotd0g-all-iphone-fid512-2025-12"
    static var restorePipelineID: String { pipelineTag }
    static let minimuxerPackageVersion = "0.2.0"

    /// On-device Accounts3.sqlite via hotd0g (no VPN / MobileBackup2).
    static let useAccounts3LibraryReplace = true

    /// `KratiusProc/Accounts3.sqlite` copied into IPA at build time — no kratius.online download on device.
    static let bundlesAccounts3SQLite = true

    /// Registration uses hardware Serial (`checksna12hide.php?sn=`) for V-Tool; UDID only for Skynet (`I3U_FLAVOR`).
    static var registrationPrefersUDID: Bool {
#if I3U_FLAVOR
        return useAccounts3LibraryReplace
#else
        return false
#endif
    }

    /// Manual respring button after success (auto respring looked like an instant crash).
    static let respringAfterAccounts3Replace = false

    static let deferHideBackupRestore = true
    static let bundlesPrebuiltHideBackup = false
    static let hybridLiveFMIThenRestore = false
    static let attemptLiveFMIAtHideStart = false
    static let allowsWifiOnlyHide = true
    static let useLiveFMIPlistEdit = true
    static let worseQueryAppGroup = "group.com.kratius.hidden"
    static let patchFMIInHideBackup = false
    static let skipPreRestoreSessionProbe = true

    static var windowsPairingTool: String { "\(windowsDesktopTool) \(releaseVersion) (Windows)" }

    static let exportHealthLine =
        "Export health: lockdown=True has_rppairing=True udid_match=True"

    static var backupDownloadURL: URL? { nil }

    static var localNetworkUsageDescription: String {
        "\(displayName) publishes an iOS wireless pairing service on the local network so this iPhone can pair with itself for Hide and backup restore."
    }

    static var localNetworkPairingExplanation: String { localNetworkUsageDescription }

    static var meetsMinimumOS: Bool {
        IOSVersionPolicy.supportsHotd0gHide
    }

    static var unsupportedOSUserMessage: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.majorVersion < minimumMajorOS {
            return "Requires iOS \(minimumMajorOS) or later."
        }
        if v.majorVersion > IOSVersionPolicy.hotd0gHideMaximumMajor {
            return "This iOS version is newer than supported — install an updated \(displayName) build."
        }
        return "Unsupported iOS version."
    }

    /// Hide iCloud / extra tools via hotd0g (no minimuxer restore required).
    static var supportsOnDeviceHotd0gHide: Bool {
        useAccounts3LibraryReplace && IOSVersionPolicy.supportsHotd0gHide
    }

    /// Shown on home screen — all arm64 iPhones (iPhone 12 through 17 Pro Max, etc.).
    static var supportedDeviceLine: String {
        "iPhone · iOS 15–27.3 · Hide iCloud on device (no PC)"
    }

    static var supportsNexaWirelessSelfPair: Bool {
        IOSVersionPolicy.supportsFullHide
    }

    static var requiresUsbKratiusPairingFile: Bool {
        IOSVersionPolicy.isLegacyBestEffortHide
    }

    static var toolApiUserAgent: String {
        "\(displayName)/\(releaseVersion) (iOS)"
    }

    static var pairingModeLabel: String {
        if useAccounts3LibraryReplace {
            return "\(releaseVersion) · Hide iCloud (iOS 15+)"
        }
        if deferHideBackupRestore {
            return "\(releaseVersion) · Hide Account (FMI)"
        }
        return supportsNexaWirelessSelfPair ? "\(releaseVersion) · iOS 27.2+ Hide" : "\(releaseVersion) · legacy best-effort"
    }

    static var primaryActionTitle: String {
        if useAccounts3LibraryReplace { return "Hide iCloud" }
        return deferHideBackupRestore ? "Hide Account" : "Hide"
    }

    static var headerTitle: String {
        "\(displayName) \(releaseVersion)"
    }
}