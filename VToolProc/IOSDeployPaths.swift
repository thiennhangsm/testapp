import Foundation

/// On-device write/grant paths per iOS tier — avoids mixing server or iOS 27 paths on iOS 18–26.
enum IOSDeployPaths {
    struct WriteTarget {
        let path: String
        let parentDirectory: String
        let tier: IOSVersionPolicy.HideOSTier
    }

    // MARK: - Accounts3 (Hide iCloud)

    static var accountsLeafName: String {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26, .ios27Plus:
            return ObfuscatedSecrets.accountsLeafName
        }
    }

    /// Live Accounts DB directory on this iOS version.
    static var accountsDatabaseDirectory: String {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return "/private/var/mobile/Library/Accounts"
        case .ios27Plus:
            return ObfuscatedSecrets.accountsDirPath
        }
    }

    static var accountsDatabasePath: String {
        join(accountsDatabaseDirectory, accountsLeafName)
    }

    /// CODECHUAN VerifiedBackup shell (iOS 15–26).
    static var accountsVerifiedBackupDirectory: String {
        join(accountsDatabaseDirectory, "VerifiedBackup")
    }

    static var accountsVerifiedBackupPath: String {
        join(accountsVerifiedBackupDirectory, accountsLeafName)
    }

    static func accounts3MainTarget() -> WriteTarget {
        WriteTarget(
            path: accountsDatabasePath,
            parentDirectory: accountsDatabaseDirectory,
            tier: IOSVersionPolicy.hideOSTier
        )
    }

    static func accounts3VerifiedBackupTarget() -> WriteTarget {
        WriteTarget(
            path: accountsVerifiedBackupPath,
            parentDirectory: accountsVerifiedBackupDirectory,
            tier: IOSVersionPolicy.hideOSTier
        )
    }

    /// Paths to warm before grant (tier-specific order).
    static var accountsGrantWarmPaths: [String] {
        let lib = "/private/var/mobile/Library"
        let main = accounts3MainTarget()
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return [lib, main.parentDirectory, main.path]
        case .ios27Plus:
            return [lib, ObfuscatedSecrets.accountsDirPath, main.path]
        }
    }

    // MARK: - Screen Time (CODECHUAN uses `/var/mobile/...` → same logical target)

    static var screenTimePreferencesPath: String {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist"
        case .ios27Plus:
            return ObfuscatedSecrets.screenTimePrefsPath
        }
    }

    static var screenTimePreferencesDirectory: String {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return "/private/var/mobile/Library/Preferences"
        case .ios27Plus:
            return ObfuscatedSecrets.mobilePreferencesDirPath
        }
    }

    static var purpleBuddyPreferencesPath: String {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return "/private/var/mobile/Library/Preferences/com.apple.purplebuddy.plist"
        case .ios27Plus:
            return ObfuscatedSecrets.purpleBuddyPrefsPath
        }
    }

    // MARK: - MDM Skip

    static var mdmCloudConfigurationPath: String {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25:
            return "/private/var/mobile/Library/ConfigurationProfiles/CloudConfigurationDetails.plist"
        case .ios26, .ios27Plus:
            return ObfuscatedSecrets.mdmCloudConfigPath
        }
    }

    static var mdmConfigurationDirectory: String {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25:
            return "/private/var/mobile/Library/ConfigurationProfiles"
        case .ios26, .ios27Plus:
            return ObfuscatedSecrets.mdmConfigDirPath
        }
    }

    static var mdmLockdownParametersPath: String {
        join(mdmConfigurationDirectory, "LockdownParameters.plist")
    }

    // MARK: - Server payload remap

    /// Forces Accounts / VerifiedBackup targets to this device tier before hotd0g write.
    static func remapServerTargetPath(label: String, targetPath: String) -> String {
        let lowerLabel = label.lowercased()
        let norm = Hotd0gBridge.normalizedGrantPath(targetPath)
        let lowerPath = norm.lowercased()

        if lowerLabel.contains("accounts3") || lowerPath.hasSuffix("accounts3.sqlite") {
            if lowerPath.contains("verifiedbackup") {
                return accountsVerifiedBackupPath
            }
            return accountsDatabasePath
        }
        if lowerPath.contains("verifiedbackup") && lowerPath.hasSuffix(".sqlite") {
            return accountsVerifiedBackupPath
        }
        if lowerLabel.contains("cloudconfiguration") || lowerPath.contains("cloudconfigurationdetails.plist") {
            return mdmCloudConfigurationPath
        }
        if lowerLabel.contains("lockdownparameters") {
            return mdmLockdownParametersPath
        }
        if lowerLabel.contains("screentimeagent") || lowerPath.hasSuffix("com.apple.screentimeagent.plist") {
            return screenTimePreferencesPath
        }
        return norm
    }

    /// `/private/var` and `/var` aliases for hotd0g grant (CODECHUAN uses `/var/mobile/...`).
    static func grantPathCandidates(forLogical path: String) -> [String] {
        let norm = Hotd0gBridge.normalizedGrantPath(path)
        var seen = Set<String>()
        var out: [String] = []
        func add(_ p: String) {
            let t = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !seen.contains(t) else { return }
            seen.insert(t)
            out.append(t)
        }
        let legacyMobile = usesLegacyMobilePathOrder
        let withoutPrivate: String? = norm.hasPrefix("/private/var/")
            ? String(norm.dropFirst("/private".count))
            : nil
        let withPrivate: String? = norm.hasPrefix("/var/") ? "/private" + norm : nil
        if legacyMobile, let alt = withoutPrivate {
            add(alt)
            add(norm)
        } else {
            add(norm)
            if let alt = withoutPrivate { add(alt) }
        }
        if let alt = withPrivate { add(alt) }
        return out
    }

    private static var usesLegacyMobilePathOrder: Bool {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return true
        case .ios27Plus:
            return false
        }
    }

    static func parentDirectory(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    private static func join(_ dir: String, _ leaf: String) -> String {
        (dir as NSString).appendingPathComponent(leaf)
    }
}