import Foundation

/// Target paths and ordering mirrored from VBTool 2.3.0 (AFC + server payload cycle — not PC `virlife` / PerformBooksRestore).
enum VBStyleHideTargetCatalog {
    /// AFC-facing path (VBTool / idevice uses `/var/mobile/...`; hotd0g uses `/private/var/mobile/...`).
    static func afcRemotePath(forPrivateMobilePath path: String) -> String {
        let norm = Hotd0gBridge.normalizedGrantPath(path)
        if norm.hasPrefix("/private/var/") {
            return String(norm.dropFirst("/private".count))
        }
        return norm
    }

    /// Stable deploy order for Hide iCloud companions (FMIP off before account store changes).
    static func sortIndex(label: String, targetPath: String) -> Int {
        let lower = targetPath.lowercased()
        let name = label.lowercased()
        if name.contains("fmip") && name.contains("notbackup") { return 20 }
        if name.contains("fmip") || lower.contains("fmipaccounts") { return 10 }
        if name.contains("accountsd") { return 30 }
        if name.contains("screentime") { return 40 }
        if name.contains("purplebuddy") { return 50 }
        if lower.contains("verifiedbackup") && lower.hasSuffix(".sqlite") { return 70 }
        if lower.hasSuffix("accounts3.sqlite") { return 90 }
        return 60
    }

    static let liveAccounts3AfcPaths: [String] = [
        "/var/mobile/Library/Accounts/Accounts3.sqlite",
        "/var/mobile/Library/Accounts/Accounts3.sqlite-wal",
        "/var/mobile/Library/Accounts/Accounts3.sqlite-shm",
        "/var/mobile/Library/Accounts/Accounts3.sqlite-journal",
    ]

    static func liveAccounts3AfcPathCandidates() -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for base in liveAccounts3AfcPaths + [IOSDeployPaths.accountsDatabasePath] {
            for candidate in IOSDeployPaths.grantPathCandidates(forLogical: base) {
                let afc = afcRemotePath(forPrivateMobilePath: candidate)
                if seen.insert(afc).inserted { out.append(afc) }
            }
        }
        return out
    }
}